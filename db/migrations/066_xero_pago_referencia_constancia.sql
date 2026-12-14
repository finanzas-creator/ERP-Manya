-- 066 · Pagos en Xero: el N° de operación del banco va en la referencia del pago, y la constancia del pago a un
-- proveedor se adjunta a su bill (Xero no admite adjuntos en el pago mismo). R-78.
alter table xero_pago
  add column adjunto_ruta text,                              -- la constancia que ya se adjuntó
  add column adjunto_intentos int not null default 0,
  add column adjunto_error text;

create or replace function xero_pagos_pendientes(p_limite int default 20) returns jsonb
language sql security definer set search_path = public as $$
  with cola as (
    select * from xero_pago where intentos < 5 and estado in ('pendiente', 'error', 'por_eliminar') order by id limit p_limite
  ), cobro as (
    select xp.id, max(p.fecha) as fecha, min(p.cuenta_id) as cuenta_id, min(cb.moneda::text) as moneda_cuenta,
           min(v.moneda::text) as moneda_doc, sum(p.monto_moneda_venta) as monto_doc, max(p.tc) as tc,
           bool_or(p.es_devolucion) as es_devolucion, max(p.numero_operacion) as numero_operacion
    from cola xp
    join v_pago p on p.operacion = xp.operacion
    join cuota q on q.id = p.cuota_id and q.comprobante_id is not distinct from xp.comprobante_id
    join venta v on v.id = q.venta_id
    join cuenta_bancaria cb on cb.id = p.cuenta_id
    group by xp.id
  ), pagado as (
    select xp.id, pr.fecha, pr.cuenta_id, cbr.moneda::text as moneda_cuenta, d.moneda::text as moneda_doc,
           case when cbr.moneda = d.moneda then pr.monto when d.moneda = 'USD' then pr.monto / pr.tc else pr.monto * pr.tc end as monto_doc,
           pr.tc, false as es_devolucion, pr.documento_id, pr.numero_operacion
    from cola xp
    join pago_recibido pr on pr.id = xp.pago_recibido_id
    join documento_recibido d on d.id = pr.documento_id
    join cuenta_bancaria cbr on cbr.id = pr.cuenta_id
  ), base as (
    select xp.id, xp.estado, xp.xero_id, xd.xero_id as documento_xero, xd.xero_estado, xd.id as documento,
           coalesce(c.fecha, r.fecha) as fecha, coalesce(c.cuenta_id, r.cuenta_id) as cuenta_id,
           coalesce(c.moneda_cuenta, r.moneda_cuenta) as moneda_cuenta, coalesce(c.moneda_doc, r.moneda_doc) as moneda_doc,
           coalesce(c.monto_doc, r.monto_doc) as monto_doc, coalesce(c.tc, r.tc) as tc,
           coalesce(c.es_devolucion, r.es_devolucion, false) as es_devolucion,
           coalesce(xp.operacion, xp.pago_recibido_id) as ref,
           nullif(trim(coalesce(c.numero_operacion, r.numero_operacion)), '') as numero_operacion
    from cola xp
    left join cobro c on c.id = xp.id
    left join pagado r on r.id = xp.id
    left join xero_documento xd on (xp.comprobante_id is not null and xd.comprobante_id = xp.comprobante_id)
                                 or (r.documento_id is not null and xd.documento_recibido_id = r.documento_id)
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
      -- R-78: el N° de operación del banco primero (se ve en Xero como Payment Ref); 'ERP <id>' lo hace único
      'Reference', coalesce('Op. ' || b.numero_operacion || ' · ', '') || 'ERP ' || b.ref)))
    order by b.id), '[]')
  from base b
  left join xero_banco xb on xb.cuenta_id = b.cuenta_id
$$;

-- R-78: constancias de pagos a proveedores ya enviados que aún no están adjuntas a su bill en Xero
-- (también si se reemplazó la constancia).
create or replace function xero_pago_adjuntos_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'pago', a.id, 'xero_id', a.documento_xero, 'ruta', a.ruta, 'carpeta', 'constancias',
           'nombre', regexp_replace('Constancia ' || coalesce('Op ' || a.numero_operacion, to_char(a.fecha, 'YYYY-MM-DD')) || ' ' || coalesce(a.xero_numero, ''),
                                    '[^A-Za-z0-9._-]+', '_', 'g')
                     || coalesce(substring(a.ruta from '(\.[A-Za-z0-9]{2,4})$'), '.pdf'))), '[]')
  from (select x.id, d.xero_id as documento_xero, d.xero_numero, pr.constancia as ruta,
               nullif(trim(pr.numero_operacion), '') as numero_operacion, pr.fecha
        from xero_pago x
        join pago_recibido pr on pr.id = x.pago_recibido_id
        join xero_documento d on d.documento_recibido_id = pr.documento_id and d.estado = 'enviado' and d.xero_id is not null
        where x.estado = 'enviado' and x.adjunto_intentos < 5 and pr.anulado_en is null
          and pr.constancia is not null and pr.constancia is distinct from x.adjunto_ruta
        order by x.id limit p_limite) a
$$;

create or replace function xero_pago_adjunto_resultado(p_pago bigint, p_ruta text, p_ok boolean, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_pago set adjunto_ruta = case when p_ok then p_ruta else adjunto_ruta end,
                       adjunto_intentos = case when p_ok then 0 else adjunto_intentos + 1 end,
                       adjunto_error = case when p_ok then null else left(p_error, 500) end
  where id = p_pago
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_pagos_pendientes(int)', 'xero_pago_adjuntos_pendientes(int)', 'xero_pago_adjunto_resultado(bigint, text, boolean, text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- xero-sync también si hay constancias por adjuntar.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and to_regnamespace('net') is not null then
    perform cron.schedule('xero-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)
      where (exists (select 1 from public.xero_documento where estado in ('pendiente', 'error', 'por_anular') and intentos < 5)
             or jsonb_array_length(public.xero_adjuntos_pendientes(1)) > 0
             or jsonb_array_length(public.xero_pago_adjuntos_pendientes(1)) > 0   -- R-78: constancias al bill
             or exists (select 1 from public.xero_pago x join public.xero_documento d
                          on d.comprobante_id = x.comprobante_id
                          or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED')))
             -- R-78: cada 5 minutos, si un cobro o pago espera a que aprueben su documento en Xero, se pregunta si ya se aprobó
             or (extract(minute from now())::int % 5 = 0
                 and exists (select 1 from public.xero_pago x join public.xero_documento d
                               on d.comprobante_id = x.comprobante_id
                               or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                             where x.intentos < 5 and x.estado in ('pendiente', 'error') and d.estado = 'enviado'
                               and d.xero_estado in ('DRAFT', 'SUBMITTED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
