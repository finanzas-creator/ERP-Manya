-- 064 · Por pagar: si se le pagó al proveedor el 100% (incluida la detracción), la detracción ya no "falta":
-- la deposita el proveedor (autodetracción) y se le pide la constancia (R-77). Misma vista, una columna más al final.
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
       -- R-77: si al proveedor se le pagó más que su parte, el exceso cubre la detracción y la deposita él (autodetracción)
       greatest(d.detraccion - coalesce(p.pagado_detraccion, 0), 0) - least(greatest((coalesce(p.pagado, 0) - coalesce(p.pagado_detraccion, 0)) - (d.base + d.igv - d.retencion - d.detraccion), 0), greatest(d.detraccion - coalesce(p.pagado_detraccion, 0), 0)) as falta_detraccion,
       least(greatest((coalesce(p.pagado, 0) - coalesce(p.pagado_detraccion, 0)) - (d.base + d.igv - d.retencion - d.detraccion), 0), greatest(d.detraccion - coalesce(p.pagado_detraccion, 0), 0)) as detraccion_por_proveedor
from documento_recibido d
join proveedor pr on pr.id = d.proveedor_id
left join empresa em on em.id = d.empresa_id
left join xero_cuenta xc on xc.codigo = d.cuenta
left join p on p.documento_id = d.id
left join l on l.documento_id = d.id;

notify pgrst, 'reload schema';
