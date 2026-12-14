-- 054 · Cuentas por pagar: el detalle de cada comprobante recibido y su detracción (R-77).
-- Las líneas y la detracción son datos legales impresos en el documento: se guardan tal como vienen.

-- ---------------------------------------------------------------- detracción impresa y forma de las líneas
alter table documento_recibido
  add column detraccion numeric(16, 4) not null default 0 check (detraccion >= 0),   -- R-77: monto impreso
  add column precios_con_igv boolean not null default false,                          -- R-77: líneas impresas con IGV
  add constraint documento_recibido_detraccion check (detraccion <= base + igv);

-- R-77: el pago de la detracción va a la cuenta del Banco de la Nación del proveedor; se marca para saber cuánto falta.
alter table pago_recibido add column es_detraccion boolean not null default false;

-- R-77: cada línea del comprobante, como está impresa. Se registran con el comprobante; aprobado, no cambian.
create table documento_recibido_linea (
  id            uuid primary key default gen_random_uuid(),
  documento_id  uuid not null references documento_recibido,
  orden         smallint not null,
  descripcion   text not null check (trim(descripcion) <> ''),
  cantidad      numeric(14, 4) not null default 1 check (cantidad > 0),
  importe       numeric(16, 2) not null check (importe >= 0),   -- sin IGV, o con IGV si el documento las imprime así
  unique (documento_id, orden)
);

create function chk_linea_recibido() returns trigger language plpgsql as $$
begin
  if exists (select 1 from documento_recibido d where d.id = coalesce(new.documento_id, old.documento_id)
             and d.aprobado_en is not null and d.anulado_en is null) then
    raise exception 'R-77: el comprobante ya está aprobado; su detalle no cambia (anúlalo y regístralo de nuevo)';
  end if;
  return coalesce(new, old);
end $$;
create trigger documento_recibido_linea_r77 before insert or update or delete on documento_recibido_linea
  for each row execute function chk_linea_recibido();

-- R-77: lo aprobado no cambia (ahora también la detracción y la forma de las líneas).
create or replace function chk_documento_aprobado() returns trigger language plpgsql as $$
begin
  if old.aprobado_en is not null and new.anulado_en is null and (
       new.empresa_id, new.proveedor_id, new.tipo, new.serie_numero, new.fecha_emision, new.moneda,
       new.base, new.igv, new.retencion, new.cuenta, new.detraccion, new.precios_con_igv)
     is distinct from (old.empresa_id, old.proveedor_id, old.tipo, old.serie_numero, old.fecha_emision, old.moneda,
       old.base, old.igv, old.retencion, old.cuenta, old.detraccion, old.precios_con_igv) then
    raise exception 'R-77: el comprobante ya está aprobado; para corregirlo, anúlalo y regístralo de nuevo';
  end if;
  if (new.aprobado_en is distinct from old.aprobado_en) and coalesce(current_setting('manya.aprobando', true), '') <> 'si' then
    raise exception 'R-77: la aprobación se hace con aprobar_documento_recibido';
  end if;
  if new.anulado_en is not null and old.anulado_en is null
     and exists (select 1 from pago_recibido p where p.documento_id = new.id and p.anulado_en is null) then
    raise exception 'R-14: el comprobante tiene pagos; anula primero los pagos';
  end if;
  return new;
end $$;

-- R-77: para aprobar hace falta el archivo y, si tiene detalle, que sus líneas sumen el importe impreso.
create or replace function aprobar_documento_recibido(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare d documento_recibido; suma numeric; esperado numeric;
begin
  if app_rol() is distinct from 'admin' then raise exception 'R-77: solo el Administrador aprueba un comprobante'; end if;
  select * into d from documento_recibido where id = p_id;
  if d.id is null or d.archivo is null or d.anulado_en is not null then
    raise exception 'R-77: falta el archivo del comprobante (o está anulado)';
  end if;
  select sum(importe) into suma from documento_recibido_linea where documento_id = p_id;
  esperado := d.base + case when d.precios_con_igv then d.igv else 0 end;
  if suma is not null and abs(suma - esperado) > 0.01 then
    raise exception 'R-77: las líneas suman % y el comprobante dice %', round(suma, 2), round(esperado, 2);
  end if;
  perform set_config('manya.aprobando', 'si', true);
  update documento_recibido set aprobado_en = now(), aprobado_por = auth.uid() where id = p_id and aprobado_en is null;
end $$;

-- ---------------------------------------------------------------- estado: lo que falta al proveedor y a la detracción
create or replace view v_documento_recibido with (security_invoker = true) as
with p as (
  select pg.documento_id,
         sum(case when cb.moneda = d.moneda then pg.monto
                  when d.moneda = 'USD' then pg.monto / pg.tc else pg.monto * pg.tc end) as pagado,
         sum(case when not pg.es_detraccion then 0 when cb.moneda = d.moneda then pg.monto
                  when d.moneda = 'USD' then pg.monto / pg.tc else pg.monto * pg.tc end) as pagado_detraccion,
         max(pg.fecha) as ultimo_pago
  from pago_recibido pg join documento_recibido d on d.id = pg.documento_id join cuenta_bancaria cb on cb.id = pg.cuenta_id
  where pg.anulado_en is null group by 1),
l as (select documento_id, count(*) as lineas from documento_recibido_linea group by 1)
select d.id, d.empresa_id, em.nombre as empresa, coalesce(em.prefijo_sheet, '') || d.serie_numero as numero,
       d.proveedor_id, pr.nombre as proveedor, pr.ruc, d.tipo, d.serie_numero, d.fecha_emision, d.fecha_vencimiento,
       d.moneda, d.base, d.igv, d.retencion, d.base + d.igv - d.retencion as total,
       coalesce(p.pagado, 0) as pagado, d.base + d.igv - d.retencion - coalesce(p.pagado, 0) as saldo, p.ultimo_pago,
       d.descripcion, d.cuenta, xc.nombre as cuenta_nombre, d.cuenta_sugerida,
       d.cuenta_sugerida is not null and d.cuenta is distinct from d.cuenta_sugerida as cambio_cuenta,
       d.archivo, d.aprobado_en, d.creado_en, d.anulado_motivo,
       case when d.anulado_en is not null then 'anulado'
            when d.aprobado_en is null then 'por_aprobar'
            when d.base + d.igv - d.retencion - coalesce(p.pagado, 0) <= 0.01 then 'pagado'
            when coalesce(d.fecha_vencimiento, d.fecha_emision) < current_date then 'vencido'
            when coalesce(p.pagado, 0) > 0 then 'pago_parcial'
            else 'por_pagar' end as estado,
       -- R-77: la detracción impresa, lo que va al proveedor y lo que falta de cada parte
       d.detraccion, d.precios_con_igv, coalesce(l.lineas, 0) as lineas,
       d.base + d.igv - d.retencion - d.detraccion as neto_proveedor,
       coalesce(p.pagado, 0) - coalesce(p.pagado_detraccion, 0) as pagado_proveedor,
       coalesce(p.pagado_detraccion, 0) as pagado_detraccion,
       greatest(d.base + d.igv - d.retencion - d.detraccion - (coalesce(p.pagado, 0) - coalesce(p.pagado_detraccion, 0)), 0)
         as falta_proveedor,
       greatest(d.detraccion - coalesce(p.pagado_detraccion, 0), 0) as falta_detraccion
from documento_recibido d
join proveedor pr on pr.id = d.proveedor_id
left join empresa em on em.id = d.empresa_id
left join xero_cuenta xc on xc.codigo = d.cuenta
left join p on p.documento_id = d.id
left join l on l.documento_id = d.id;

create or replace view v_pago_recibido with (security_invoker = true) as
select pg.id, pg.documento_id, pg.fecha, pg.cuenta_id, cb.nombre as cuenta, cb.moneda as moneda_cuenta, pg.monto, pg.tc,
       pg.numero_operacion, pg.constancia, pg.anulado_en is not null as anulado, pg.es_detraccion
from pago_recibido pg join cuenta_bancaria cb on cb.id = pg.cuenta_id;

alter table documento_recibido_linea enable row level security;
create policy opera on documento_recibido_linea for all to authenticated
  using ((select app_rol()) in ('admin', 'tesoreria')) with check ((select app_rol()) in ('admin', 'tesoreria'));
grant select, insert, update on documento_recibido_linea to authenticated;
revoke all on documento_recibido_linea from anon;

-- ---------------------------------------------------------------- bill en Xero con su detalle (R-77)
-- Una línea por cada línea del comprobante (la cantidad va en la descripción para que el importe sea el impreso),
-- el IGV impreso repartido entre las líneas en proporción a su importe (la diferencia de redondeo va a la línea mayor)
-- y la retención como línea negativa. Sin detalle registrado, una sola línea con su importe, como antes.
create or replace function xero_bills_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  with docs as (
    select x.id as xid, d.*, pr.ruc, pr.nombre as proveedor, em.prefijo_sheet
    from xero_documento x join documento_recibido d on d.id = x.documento_recibido_id
    join proveedor pr on pr.id = d.proveedor_id
    left join empresa em on em.id = d.empresa_id
    where x.estado in ('pendiente', 'error') and x.intentos < 5 and d.anulado_en is null
    order by x.id limit p_limite
  ), l1 as (
    select l.documento_id, l.orden, l.descripcion, l.cantidad, l.importe,
           coalesce(round(d.igv * l.importe / nullif(sum(l.importe) over (partition by l.documento_id), 0), 2), 0) as igv_parte,
           row_number() over (partition by l.documento_id order by l.importe desc, l.orden) as rk
    from documento_recibido_linea l join docs d on d.id = l.documento_id
  ), l2 as (
    select l1.*, l1.igv_parte + case when l1.rk = 1 then d.igv - sum(l1.igv_parte) over (partition by l1.documento_id)
                                     else 0 end as igv_linea
    from l1 join docs d on d.id = l1.documento_id
  )
  select coalesce(jsonb_agg(f order by (f ->> 'documento')::bigint), '[]'::jsonb) from (
    select jsonb_build_object(
      'documento', d.xid,
      'ruc', d.ruc,
      'contacto', d.proveedor,
      'factura', jsonb_build_object(
        'Type', 'ACCPAY',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'InvoiceNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || coalesce(d.prefijo_sheet, '') || d.serie_numero,
        'Reference', case when cfg.xero_modo_prueba then 'PRUEBA ERP · ' else 'ERP · ' end || d.tipo::text,
        'Date', d.fecha_emision,
        'DueDate', coalesce(d.fecha_vencimiento, d.fecha_emision),
        'CurrencyCode', d.moneda,
        'LineAmountTypes', case when d.precios_con_igv and exists (select 1 from l2 where l2.documento_id = d.id)
                                then 'Inclusive' else 'Exclusive' end,
        'LineItems', coalesce(
            (select jsonb_agg(jsonb_build_object(
                'Description', case when l.cantidad <> 1 then trim_scale(l.cantidad)::text || ' × ' else '' end || l.descripcion,
                'Quantity', 1, 'UnitAmount', l.importe, 'AccountCode', d.cuenta,
                'TaxType', case when d.igv > 0 then cfg.xero_impuesto_compra else cfg.xero_impuesto_sin_igv end,
                'TaxAmount', l.igv_linea) order by l.orden)
             from l2 l where l.documento_id = d.id),
            jsonb_build_array(jsonb_build_object(
              'Description', d.descripcion, 'Quantity', 1, 'UnitAmount', d.base, 'AccountCode', d.cuenta,
              'TaxType', case when d.igv > 0 then cfg.xero_impuesto_compra else cfg.xero_impuesto_sin_igv end)))
          || case when d.retencion > 0 then jsonb_build_array(jsonb_build_object(
            'Description', 'Retención de 4ta categoría', 'Quantity', 1, 'UnitAmount', -d.retencion,
            'AccountCode', cfg.xero_cuenta_retencion, 'TaxType', cfg.xero_impuesto_sin_igv)) else '[]'::jsonb end)
    ) f
    from docs d cross join config cfg
  ) y(f);
$$;
