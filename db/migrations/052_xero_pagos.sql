-- 052 · Cobros y pagos a proveedores → Xero, contra su banco (R-78).
-- Cada cobro de una factura emitida y cada pago de un comprobante recibido se registra en Xero como pago de esa
-- factura o bill, en la cuenta bancaria de Xero que corresponde a la cuenta del sistema. Xero solo acepta pagos sobre
-- documentos aprobados: mientras el documento esté en borrador, el pago espera. Un pago anulado en el sistema se
-- elimina en Xero. Sin claves foráneas a pago ni cuenta_bancaria (la carga desde el sheet las recarga).

-- Cuenta del sistema que corresponde a cada banco de Xero (decisión del Administrador en Integraciones).
alter table xero_banco add column cuenta_id smallint unique;      -- cuenta_bancaria.id
grant update (cuenta_id) on xero_banco to authenticated;

-- Correspondencia confirmada el 9/12 (misma organización de Xero para copia y original).
update xero_banco b set cuenta_id = cb.id
from (values ('1b7b6362-375d-4ddd-b450-f3d6b3f12f46', 'BCP: SOLES'), ('ad191ebc-6ced-4fd3-81b4-65a29b1de6c8', 'BCP: USD'),
             ('29b093b8-abb8-4247-8638-dc2e4390fa9e', 'BN'), ('a34d2433-34f4-476c-a1bc-b774e93d5c62', 'MM BCP: Soles'),
             ('5807fbd9-158e-4acc-bc99-53266a58b864', 'MM BCP: USD'), ('2c294c2a-c651-4852-a9ee-998f173c6f51', 'MM BN')) v(id, nombre)
join cuenta_bancaria cb on cb.nombre = v.nombre
where b.account_id = v.id;

create table xero_pago (
  id                bigint generated always as identity primary key,
  pago_id           uuid unique,          -- pago.id (cobro de una factura emitida)
  pago_recibido_id  uuid unique,          -- pago_recibido.id (pago a un proveedor)
  estado            text not null default 'pendiente'
                    check (estado in ('pendiente', 'enviado', 'error', 'por_eliminar', 'eliminado')),
  intentos          smallint not null default 0,
  xero_id           text,                 -- PaymentID
  ultimo_error      text,
  creado_en         timestamptz not null default now(),
  enviado_en        timestamptz,
  check ((pago_id is null) <> (pago_recibido_id is null))
);
alter table xero_pago enable row level security;
create policy lectura on xero_pago for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on xero_pago to authenticated;

-- Se encola al registrar un cobro o un pago (con el sistema como fuente) y se marca para eliminar al anularlo.
create function xero_encolar_pago() returns trigger language plpgsql security definer set search_path = public as $$
declare col text := case tg_table_name when 'pago' then 'pago_id' else 'pago_recibido_id' end;
begin
  if tg_table_name = 'pago' and (cfg()).datos_desde_sheet then return null; end if;
  if tg_op = 'INSERT' and new.anulado_en is null then
    execute format('insert into xero_pago (%I) values ($1) on conflict (%I) do nothing', col, col) using new.id;
  elsif tg_op = 'UPDATE' and new.anulado_en is not null and old.anulado_en is null then
    execute format('update xero_pago set estado = case when estado = ''enviado'' then ''por_eliminar'' else ''eliminado'' end,
                    intentos = 0 where %I = $1 and estado <> ''eliminado''', col) using new.id;
  end if;
  return null;
end $$;
create trigger pago_xero after insert or update of anulado_en on pago for each row execute function xero_encolar_pago();
create trigger pago_recibido_xero after insert or update of anulado_en on pago_recibido
  for each row execute function xero_encolar_pago();

-- Lo que se envía: el pago de la factura (o bill) ya aprobada en Xero, en la cuenta de Xero de su banco, por el monto
-- en la moneda del documento. Si la cuenta es en soles y el documento en dólares (p. ej. la detracción al BN), va el
-- tipo de cambio del pago (Xero lo pide como moneda del documento por sol). Un documento en soles pagado desde una
-- cuenta en dólares no se puede registrar así: queda con su motivo para hacerlo a mano en Xero.
create function xero_pagos_pendientes(p_limite int default 20) returns jsonb
language sql security definer set search_path = public as $$
  with base as (
    select xp.id, xp.estado, xp.xero_id, xd.xero_id as documento_xero, xd.xero_estado, xd.id as documento,
           coalesce(p.fecha, pr.fecha) as fecha,
           coalesce(p.cuenta_id, pr.cuenta_id) as cuenta_id,
           coalesce(cb.moneda, cbr.moneda) as moneda_cuenta,
           coalesce(v.moneda, d.moneda) as moneda_doc,
           coalesce(p.monto_moneda_venta,
                    case when cbr.moneda = d.moneda then pr.monto when d.moneda = 'USD' then pr.monto / pr.tc else pr.monto * pr.tc end) as monto_doc,
           coalesce(p.tc, pr.tc) as tc,
           coalesce(p.es_devolucion, false) as es_devolucion,
           coalesce(xp.pago_id, xp.pago_recibido_id) as ref
    from xero_pago xp
    left join v_pago p on p.id = xp.pago_id
    left join cuota q on q.id = p.cuota_id
    left join venta v on v.id = q.venta_id
    left join cuenta_bancaria cb on cb.id = p.cuenta_id
    left join pago_recibido pr on pr.id = xp.pago_recibido_id
    left join documento_recibido d on d.id = pr.documento_id
    left join cuenta_bancaria cbr on cbr.id = pr.cuenta_id
    left join xero_documento xd on xd.comprobante_id = q.comprobante_id or xd.documento_recibido_id = pr.documento_id
    where xp.intentos < 5 and xp.estado in ('pendiente', 'error', 'por_eliminar')
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'pago', b.id, 'eliminar', b.estado = 'por_eliminar', 'xero_id', b.xero_id,
    'documento', b.documento, 'documento_xero', b.documento_xero, 'documento_estado', b.xero_estado,
    'motivo', case when b.estado = 'por_eliminar' then null
                   when b.documento_xero is null then 'su documento aún no está en Xero'
                   when xb.account_id is null then 'su cuenta bancaria no tiene banco de Xero (Integraciones → Bancos de Xero)'
                   when b.es_devolucion then 'las devoluciones se registran a mano en Xero'
                   when b.moneda_doc = 'PEN' and b.moneda_cuenta = 'USD' then 'documento en soles pagado desde una cuenta en dólares: registrarlo a mano en Xero'
              end,
    'payment', jsonb_strip_nulls(jsonb_build_object(
      'Invoice', jsonb_build_object('InvoiceID', b.documento_xero),
      'Account', jsonb_build_object('AccountID', xb.account_id),
      'Date', b.fecha, 'Amount', round(b.monto_doc, 2),
      'CurrencyRate', case when b.moneda_doc = 'USD' and b.moneda_cuenta = 'PEN' then round(1 / b.tc, 10) end,
      'Reference', 'ERP ' || b.ref)))
    order by b.id), '[]')
  from (select * from base order by id limit p_limite) b
  left join xero_banco xb on xb.cuenta_id = b.cuenta_id
$$;

create function xero_pago_resultado(p_pago bigint, p_estado text, p_xero_id text, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_pago set estado = p_estado, xero_id = coalesce(p_xero_id, xero_id),
    intentos = case when p_estado = 'error' then intentos + 1 else 0 end,
    ultimo_error = case when p_estado in ('error', 'pendiente') then left(p_error, 500) end,
    enviado_en = case when p_estado = 'enviado' then now() else enviado_en end
  where id = p_pago
$$;

-- Estado del documento en Xero (p. ej. un borrador que alguien aprobó en Xero): habilita sus pagos.
create function xero_documento_estado(p_documento bigint, p_estado text) returns void
language sql security definer set search_path = public as $$
  update xero_documento set xero_estado = p_estado where id = p_documento
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_pagos_pendientes(int)', 'xero_pago_resultado(bigint,text,text,text)',
                           'xero_documento_estado(bigint,text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- xero-sync cada minuto también si hay pagos por enviar (los que esperan un documento aprobado se revisan cada hora
-- con los saldos, para no gastar llamadas).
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
             or jsonb_array_length(public.xero_adjuntos_pendientes(1)) > 0
             or exists (select 1 from public.xero_pago x join public.xero_documento d
                          on d.comprobante_id = (select q.comprobante_id from public.pago p join public.cuota q on q.id = p.cuota_id where p.id = x.pago_id)
                          or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
