-- R-74: facturas emitidas → Xero. La base arma lo que se envía (cuentas, impuestos, líneas) y guarda el
-- resultado de cada envío; la función del servidor "xero-sync" solo lo lleva a Xero. Lo dispara la base
-- cada minuto cuando hay pendientes (pg_cron + pg_net, D-34).
-- Sin claves foráneas a empresa, categoría, servicio ni comprobante: la carga desde el sheet (R-71) vacía y
-- recarga esas tablas. Xero solo funciona con el sistema como fuente (R-72), cuando ya no hay cargas.

-- Modo prueba (D-33): borrador "PRUEBA-…" en Xero. En el original, al corte, se pasa a no.
alter table config add column xero_modo_prueba boolean not null default true;
alter table config add column xero_impuesto_igv text not null default 'OUTPUT';      -- IGV 18% en Xero
alter table config add column xero_impuesto_sin_igv text not null default 'NONE';    -- venta sin IGV

-- La empresa a la que corresponde la organización conectada (la elige el Administrador, R-73).
alter table xero_conexion add column empresa_id smallint;   -- empresa.id
create or replace view v_xero_conexion with (security_invoker = false) as
select c.organizacion, c.conectado_en, u.email as conectado_por, c.renovado_en, c.scopes,
       case when c.caida_en is not null and c.caida_en > coalesce(c.renovado_en, c.conectado_en)
            then 'caida' else 'activa' end as estado,
       c.caida_en, c.caida_error, c.empresa_id, e.nombre as empresa
from xero_conexion c left join usuario u on u.id = c.conectado_por left join empresa e on e.id = c.empresa_id
where (select app_rol()) = 'admin';

create function xero_asignar_empresa(p_empresa smallint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select app_rol()) is distinct from 'admin' then raise exception 'R-80: solo el Administrador'; end if;
  update xero_conexion set empresa_id = p_empresa where id = 1;
end $$;
revoke all on function xero_asignar_empresa(smallint) from public, anon;
grant execute on function xero_asignar_empresa(smallint) to authenticated;

-- Cuenta de ingreso de Xero por categoría, con excepción por servicio (D-34). Catálogo, no texto en el código.
create table xero_cuenta_venta (
  id            smallint generated always as identity primary key,
  categoria_id  smallint unique,        -- categoria.id
  servicio_id   int unique,             -- servicio.id
  cuenta        text not null,
  check ((categoria_id is null) <> (servicio_id is null))
);
alter table xero_cuenta_venta enable row level security;
create policy lectura on xero_cuenta_venta for select to authenticated using ((select app_rol()) = 'admin');
create policy edicion on xero_cuenta_venta for all to authenticated
  using ((select app_rol()) = 'admin') with check ((select app_rol()) = 'admin');
grant select, insert, update, delete on xero_cuenta_venta to authenticated;

-- Propuesta inicial D-34 (a confirmar con el contador).
insert into xero_cuenta_venta (categoria_id, cuenta)
select c.id, m.cuenta from categoria c join (values
  ('Performance', '704114'), ('Inbound', '704114'), ('Equipo exclusivo', '704114'), ('Gestión de medios', '70321'),
  ('Producción audiovisual', '704120'), ('Soporte', '704131'), ('UX/UI', '704121'), ('Branding', '704113'),
  ('Hosting y dominio', '704111')) m(categoria, cuenta) on m.categoria = c.nombre;
insert into xero_cuenta_venta (servicio_id, cuenta)
select s.id, '704115' from servicio s where s.naturaleza = 'terceros'                     -- R-03: pauta, influencers
union all
select s.id, '704119' from servicio s join categoria c on c.id = s.categoria_id
where c.nombre = 'Hosting y dominio' and s.nombre = 'Dominio';

-- Cada envío: pendiente → enviado (con su ID en Xero) o error (se reintenta hasta 5 veces).
create table xero_documento (
  id             bigint generated always as identity primary key,
  comprobante_id uuid not null unique,   -- comprobante.id
  estado         text not null default 'pendiente' check (estado in ('pendiente', 'enviado', 'error')),
  intentos       smallint not null default 0,
  xero_id        text,
  xero_numero    text,
  xero_estado    text,
  ultimo_error   text,
  creado_en      timestamptz not null default now(),
  enviado_en     timestamptz
);
alter table xero_documento enable row level security;
create policy lectura on xero_documento for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on xero_documento to authenticated;

-- Se encola al emitir (con el sistema como fuente): solo facturas y boletas de la empresa de la organización conectada (R-74).
create function xero_encolar_comprobante() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not (cfg()).datos_desde_sheet                                    -- R-72: solo con el sistema como fuente
     and new.tipo in ('factura', 'boleta')
     and new.empresa_id = (select empresa_id from xero_conexion where id = 1) then
    insert into xero_documento (comprobante_id) values (new.id) on conflict do nothing;
  end if;
  return null;
end $$;
create trigger comprobante_xero after insert on comprobante for each row execute function xero_encolar_comprobante();

-- Lo que se envía: una factura de venta por comprobante, una línea por cuota (R-74).
create function xero_facturas_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(f order by f->>'documento'), '[]'::jsonb) from (
    select jsonb_build_object(
      'documento', d.id,
      'ruc', rs.numero,
      'contacto', coalesce(rs.nombre, cl.razon_social),
      'factura', jsonb_build_object(
        'Type', 'ACCREC',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'InvoiceNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || c.serie_numero,
        'Reference', case when cfg.xero_modo_prueba then 'PRUEBA ERP · ' else 'ERP · ' end || coalesce(v1.codigo_legacy, v1.codigo),
        'Date', c.fecha_emision,
        'DueDate', coalesce(c.fecha_limite, c.fecha_emision),
        'CurrencyCode', v1.moneda,
        'LineAmountTypes', 'Exclusive',
        'LineItems', (select jsonb_agg(jsonb_build_object(
            'Description', s.nombre || coalesce(' · ' || q.concepto, '') || ' · ' || coalesce(v.codigo_legacy, v.codigo),
            'Quantity', 1,
            'UnitAmount', round(q.monto_neto, 2),
            'AccountCode', coalesce(xs.cuenta, xc.cuenta),
            'TaxType', case when v.pct_igv > 0 then cfg.xero_impuesto_igv else cfg.xero_impuesto_sin_igv end)
            order by v.fecha_contrato, q.orden)
          from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          left join xero_cuenta_venta xs on xs.servicio_id = s.id
          left join xero_cuenta_venta xc on xc.categoria_id = s.categoria_id
          where q.comprobante_id = c.id and q.anulado_en is null)),
      'sin_cuenta', (select string_agg(distinct s.nombre, ', ') from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          where q.comprobante_id = c.id and q.anulado_en is null
            and not exists (select 1 from xero_cuenta_venta x where x.servicio_id = s.id or x.categoria_id = s.categoria_id))
    ) f
    from xero_documento d join comprobante c on c.id = d.comprobante_id
    cross join config cfg
    left join razon_social rs on rs.id = c.razon_social_id
    cross join lateral (select v.* from cuota q join venta v on v.id = q.venta_id
                        where q.comprobante_id = c.id order by q.orden limit 1) v1
    join servicio_contratado sc1 on sc1.id = v1.servicio_contratado_id join cliente cl on cl.id = sc1.cliente_id
    where d.estado in ('pendiente', 'error') and d.intentos < 5 and c.anulado_en is null
    order by d.id limit p_limite
  ) x(f);
$$;

create function xero_documento_resultado(p_documento bigint, p_ok boolean, p_xero_id text, p_numero text,
                                         p_estado text, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_documento set intentos = intentos + 1,
    estado = case when p_ok then 'enviado' else 'error' end,
    xero_id = coalesce(p_xero_id, xero_id), xero_numero = coalesce(p_numero, xero_numero),
    xero_estado = coalesce(p_estado, xero_estado),
    ultimo_error = case when p_ok then null else left(p_error, 500) end,
    enviado_en = case when p_ok then now() else enviado_en end
  where id = p_documento;
$$;

-- Contactos de Xero ya resueltos (por RUC o por nombre), para no buscarlos cada vez.
create table xero_contacto (
  clave       text primary key,          -- 'ruc:<número>' o 'nombre:<nombre en minúsculas>'
  contact_id  text not null,
  creado_en   timestamptz not null default now()
);
alter table xero_contacto enable row level security;

create function xero_contacto_guardar(p_clave text, p_contact text) returns void
language sql security definer set search_path = public as $$
  insert into xero_contacto (clave, contact_id) values (p_clave, p_contact)
  on conflict (clave) do update set contact_id = excluded.contact_id;
$$;
create function xero_contacto_buscar(p_clave text) returns text
language sql security definer set search_path = public as $$ select contact_id from xero_contacto where clave = p_clave $$;

-- Quién puede disparar el envío: la llamada de la base trae el token guardado en Vault.
create function xero_sync_autorizado(p_token text) returns boolean
language sql security definer set search_path = public as $$
  select exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token' and decrypted_secret = p_token)
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_facturas_pendientes(int)', 'xero_documento_resultado(bigint,boolean,text,text,text,text)',
    'xero_contacto_guardar(text,text)', 'xero_contacto_buscar(text)', 'xero_sync_autorizado(text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- Disparo cada minuto si hay pendientes (D-34). Solo donde existen pg_cron y pg_net (Supabase).
-- Necesita en Vault: 'proyecto_url' (https://<ref>.supabase.co) y 'xero_sync_token' (se crean al configurar).
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net')
     and exists (select 1 from pg_extension where extname = 'pg_cron') then
    create extension if not exists pg_net;
    perform cron.schedule('xero-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb)
      where exists (select 1 from public.xero_documento where estado in ('pendiente', 'error') and intentos < 5)
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
