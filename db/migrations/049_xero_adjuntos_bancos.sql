-- 049 · Xero: PDF del comprobante como adjunto (R-74), venta de herramientas (D-36) y saldos de bancos (R-76, D-38).
-- Sin claves foráneas a empresa, servicio ni comprobante: la carga desde el sheet (R-71) vacía esas tablas.

-- ---------------------------------------------------------------- adjunto de la factura emitida (R-74)
-- Cuando el comprobante ya está en Xero y tiene su PDF, el PDF se adjunta a la factura de Xero. Si se cambia el
-- PDF, se adjunta el nuevo (Xero guarda los dos).
alter table xero_documento
  add column adjunto_ruta     text,                    -- ruta del PDF ya adjuntado
  add column adjunto_intentos smallint not null default 0,
  add column adjunto_error    text;

create function xero_adjuntos_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'documento', d.id, 'xero_id', d.xero_id, 'ruta', d.archivo_pdf,
           'nombre', regexp_replace(coalesce(d.xero_numero, d.serie_numero, 'comprobante'), '[^A-Za-z0-9._-]+', '_', 'g') || '.pdf')), '[]')
  from (select d.*, c.archivo_pdf, c.serie_numero from xero_documento d join comprobante c on c.id = d.comprobante_id
        where d.estado = 'enviado' and d.xero_id is not null and d.adjunto_intentos < 5
          and c.archivo_pdf is not null and c.archivo_pdf is distinct from d.adjunto_ruta
        order by d.id limit p_limite) d
$$;

create function xero_adjunto_resultado(p_documento bigint, p_ruta text, p_ok boolean, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_documento set
    adjunto_ruta = case when p_ok then p_ruta else adjunto_ruta end,
    adjunto_intentos = case when p_ok then 0 else adjunto_intentos + 1 end,
    adjunto_error = case when p_ok then null else left(p_error, 500) end
  where id = p_documento
$$;

-- ---------------------------------------------------------------- venta de herramientas (D-36)
-- Los servicios Kommo que se venden van a "Ingreso por venta de herramientas"; soporte y mantenimiento siguen
-- en Soporte (704131, por su categoría).
insert into xero_cuenta_venta (servicio_id, cuenta)
select s.id, '704122' from servicio s where s.nombre in ('Herramienta Kommo', 'Kommo')
on conflict (servicio_id) do update set cuenta = excluded.cuenta;

-- ---------------------------------------------------------------- bancos de Xero (R-76)
-- Cada cuenta bancaria de Xero: a qué empresa pertenece, para qué se usa y si se muestra en el sistema.
-- El saldo lo trae la función xero-sync del informe de bancos de Xero (cada hora y al pedirlo).
create table xero_banco (
  account_id      text primary key,          -- AccountID de Xero
  nombre          text not null,
  codigo          text,
  moneda          text,                      -- moneda de la cuenta en Xero (PEN, USD)
  empresa_id      smallint,                  -- empresa.id
  uso             text check (uso in ('operativo', 'caja', 'detracciones', 'pauta')),
  mostrar         boolean not null default false,
  saldo           numeric(16, 2),
  saldo_al        date,
  actualizado_en  timestamptz,
  check (not mostrar or (empresa_id is not null and uso is not null))
);
alter table xero_banco enable row level security;
-- El saldo lo ven los tres roles (la CEO en el panel de gerencia); la selección la cambia el Administrador.
create policy lectura on xero_banco for select to authenticated using ((select app_rol()) is not null);
create policy edicion on xero_banco for update to authenticated
  using ((select app_rol()) = 'admin') with check ((select app_rol()) = 'admin');
grant select, update (empresa_id, uso, mostrar) on xero_banco to authenticated;

-- Selección del dueño de producto (9/12, D-38). Las demás cuentas de Xero quedan sin mostrar.
insert into xero_banco (account_id, nombre, empresa_id, uso, mostrar)
select v.id, v.nombre, e.id, v.uso, true
from (values
  ('1b7b6362-375d-4ddd-b450-f3d6b3f12f46', 'BCP - Soles', '20524981042', 'operativo'),
  ('ad191ebc-6ced-4fd3-81b4-65a29b1de6c8', 'BCP - USD', '20524981042', 'operativo'),
  ('a87c782d-de6b-4a04-8304-07f548d7f26e', 'Caja Chica', '20524981042', 'caja'),
  ('29b093b8-abb8-4247-8638-dc2e4390fa9e', 'BN', '20524981042', 'detracciones'),
  ('462d2de4-5549-447a-afb0-0c9d780ba75f', 'Pauta - Cuenta Exclusiva', '20524981042', 'pauta'),
  ('a34d2433-34f4-476c-a1bc-b774e93d5c62', 'Media BCP soles', '20606381132', 'operativo'),
  ('5807fbd9-158e-4acc-bc99-53266a58b864', 'Media BCP USD', '20606381132', 'operativo'),
  ('2c294c2a-c651-4852-a9ee-998f173c6f51', 'Media B nación', '20606381132', 'detracciones')
) v(id, nombre, ruc, uso)
join empresa e on e.ruc = v.ruc;

-- Lo que la función trae de Xero: nombre, código, moneda y saldo de cada cuenta bancaria (no toca la selección).
create function xero_bancos_guardar(p_bancos jsonb, p_al date) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into xero_banco (account_id, nombre, codigo, moneda, saldo, saldo_al, actualizado_en)
  select b ->> 'account_id', b ->> 'nombre', nullif(b ->> 'codigo', ''), b ->> 'moneda', (b ->> 'saldo')::numeric, p_al, now()
  from jsonb_array_elements(p_bancos) b
  on conflict (account_id) do update set nombre = excluded.nombre, codigo = excluded.codigo, moneda = excluded.moneda,
    saldo = excluded.saldo, saldo_al = excluded.saldo_al, actualizado_en = excluded.actualizado_en;
  get diagnostics n = row_count;
  return n;
end $$;

-- Saldos que se ven en el sistema (R-76): solo las cuentas elegidas, en su moneda y en USD con el TC del mes.
-- Disponible para operar = cuentas operativas y caja; detracciones y pauta se muestran aparte.
create view v_banco_saldo with (security_invoker = true) as
select b.account_id, b.nombre, b.empresa_id, e.nombre as empresa, b.uso, b.moneda, b.saldo,
       a_usd(b.saldo, b.moneda::moneda, coalesce(b.saldo_al, current_date)) as saldo_usd,
       b.uso in ('operativo', 'caja') as disponible, b.saldo_al, b.actualizado_en
from xero_banco b join empresa e on e.id = b.empresa_id
where b.mostrar and b.moneda in ('PEN', 'USD');
grant select on v_banco_saldo to authenticated;

do $$
declare f text;
begin
  foreach f in array array['xero_adjuntos_pendientes(int)', 'xero_adjunto_resultado(bigint,text,boolean,text)',
                           'xero_bancos_guardar(jsonb,date)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- disparo
-- xero-sync cada minuto también si hay un PDF por adjuntar; los saldos de bancos, cada hora.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and to_regnamespace('net') is not null then
    perform cron.schedule('xero-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)
      where (exists (select 1 from public.xero_documento where estado in ('pendiente', 'error') and intentos < 5)
             or jsonb_array_length(public.xero_adjuntos_pendientes(1)) > 0)
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
    perform cron.schedule('xero-bancos', '23 * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{"accion": "bancos"}'::jsonb, timeout_milliseconds := 60000)
      where exists (select 1 from public.xero_conexion where id = 1)
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
