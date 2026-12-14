-- 057 · Un cobro es una operación bancaria (R-43): a Xero va un solo pago por operación y factura (R-78).
-- El sistema reparte el depósito entre las cuotas (servicios) de la factura en proporción a su saldo (R-32) y guarda un
-- pago por cuota; Xero, en cambio, recibe el depósito tal como entró al banco: un pago de la factura por el total de
-- la operación. Si un depósito cubre varias facturas, va un pago por factura.

alter table xero_pago
  add column operacion uuid,          -- pago.operacion (el depósito del cliente)
  add column comprobante_id uuid,     -- comprobante.id (la factura de Xero que paga)
  drop constraint xero_pago_check;

-- Los cobros que esperaban en la cola (uno por cuota) pasan a uno por operación y factura. Ninguno se envió todavía:
-- si hubiera alguno ya en Xero, se detiene la migración para revisarlo a mano.
do $$
begin
  if exists (select 1 from xero_pago where pago_id is not null and estado in ('enviado', 'por_eliminar')) then
    raise exception 'R-78: hay cobros ya registrados en Xero uno por cuota; revisarlos antes de agrupar por operación';
  end if;
  insert into xero_pago (operacion, comprobante_id, creado_en)
  select p.operacion, q.comprobante_id, min(xp.creado_en)
  from xero_pago xp join pago p on p.id = xp.pago_id join cuota q on q.id = p.cuota_id
  where xp.estado in ('pendiente', 'error') and p.anulado_en is null
  group by 1, 2;
  delete from xero_pago where pago_id is not null;          -- entradas de cola reemplazadas (nunca llegaron a Xero)
end $$;
alter table xero_pago drop column pago_id,
  add constraint xero_pago_origen check ((operacion is null) <> (pago_recibido_id is null));
-- Una sola entrada por operación y factura (los pagos a proveedor ya son únicos por pago_recibido_id).
create unique index xero_pago_operacion on xero_pago (operacion, comprobante_id) nulls not distinct where operacion is not null;

-- Se encola al registrar un cobro (una vez por operación y factura) o un pago a proveedor; al anular, se marca.
create or replace function xero_encolar_pago() returns trigger language plpgsql security definer set search_path = public as $$
declare comp uuid; queda boolean;
begin
  if tg_table_name = 'pago' then
    if (cfg()).datos_desde_sheet then return null; end if;
    comp := (select comprobante_id from cuota where id = new.cuota_id);
    if tg_op = 'INSERT' and new.anulado_en is null then
      insert into xero_pago (operacion, comprobante_id) values (new.operacion, comp)
      on conflict (operacion, comprobante_id) where operacion is not null do nothing;
    elsif tg_op = 'UPDATE' and new.anulado_en is not null and old.anulado_en is null then
      queda := exists (select 1 from pago p join cuota q on q.id = p.cuota_id
                       where p.operacion = new.operacion and q.comprobante_id is not distinct from comp and p.anulado_en is null);
      -- enviado: se elimina en Xero (y, si queda parte de la operación, se vuelve a registrar por lo que queda);
      -- no enviado: si no queda nada se descarta; si queda, se enviará por lo que queda
      update xero_pago set estado = case when estado = 'enviado' then 'por_eliminar'
                                         when estado = 'por_eliminar' or queda then estado else 'eliminado' end,
                           intentos = 0
      where operacion = new.operacion and comprobante_id is not distinct from comp and estado <> 'eliminado';
    end if;
  else
    if tg_op = 'INSERT' and new.anulado_en is null then
      insert into xero_pago (pago_recibido_id) values (new.id) on conflict do nothing;
    elsif tg_op = 'UPDATE' and new.anulado_en is not null and old.anulado_en is null then
      update xero_pago set estado = case when estado = 'enviado' then 'por_eliminar' else 'eliminado' end, intentos = 0
      where pago_recibido_id = new.id and estado <> 'eliminado';
    end if;
  end if;
  return null;
end $$;

-- Lo que se envía: un pago por operación y factura (la suma de sus cuotas, en la moneda del documento) o un pago a
-- proveedor, en el banco de Xero de su cuenta. Las devoluciones y los documentos en soles pagados desde una cuenta en
-- dólares quedan con su motivo para registrarlos a mano.
create or replace function xero_pagos_pendientes(p_limite int default 20) returns jsonb
language sql security definer set search_path = public as $$
  with cola as (
    select * from xero_pago where intentos < 5 and estado in ('pendiente', 'error', 'por_eliminar') order by id limit p_limite
  ), cobro as (
    select xp.id, max(p.fecha) as fecha, min(p.cuenta_id) as cuenta_id, min(cb.moneda::text) as moneda_cuenta,
           min(v.moneda::text) as moneda_doc, sum(p.monto_moneda_venta) as monto_doc, max(p.tc) as tc,
           bool_or(p.es_devolucion) as es_devolucion
    from cola xp
    join v_pago p on p.operacion = xp.operacion
    join cuota q on q.id = p.cuota_id and q.comprobante_id is not distinct from xp.comprobante_id
    join venta v on v.id = q.venta_id
    join cuenta_bancaria cb on cb.id = p.cuenta_id
    group by xp.id
  ), pagado as (
    select xp.id, pr.fecha, pr.cuenta_id, cbr.moneda::text as moneda_cuenta, d.moneda::text as moneda_doc,
           case when cbr.moneda = d.moneda then pr.monto when d.moneda = 'USD' then pr.monto / pr.tc else pr.monto * pr.tc end as monto_doc,
           pr.tc, false as es_devolucion, pr.documento_id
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
           coalesce(xp.operacion, xp.pago_recibido_id) as ref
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
      'Reference', 'ERP ' || b.ref)))
    order by b.id), '[]')
  from base b
  left join xero_banco xb on xb.cuenta_id = b.cuenta_id
$$;

-- Resultado de cada envío. Si se eliminó en Xero un cobro del que aún queda parte vigente (se anuló solo una parte
-- de la operación), vuelve a la cola para registrarse por lo que queda.
create or replace function xero_pago_resultado(p_pago bigint, p_estado text, p_xero_id text, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_pago x set
    estado = case when p_estado = 'eliminado' and x.operacion is not null and exists (
                    select 1 from pago p join cuota q on q.id = p.cuota_id
                    where p.operacion = x.operacion and q.comprobante_id is not distinct from x.comprobante_id and p.anulado_en is null)
                  then 'pendiente' else p_estado end,
    xero_id = coalesce(p_xero_id, x.xero_id),
    intentos = case when p_estado = 'error' then x.intentos + 1 else 0 end,
    ultimo_error = case when p_estado in ('error', 'pendiente') then left(p_error, 500) end,
    enviado_en = case when p_estado = 'enviado' then now() else x.enviado_en end
  where x.id = p_pago
$$;

-- xero-sync cada minuto si hay algo que enviar (la consulta de la cola ahora va por operación y factura).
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
                          on d.comprobante_id = x.comprobante_id
                          or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
