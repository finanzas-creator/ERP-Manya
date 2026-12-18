-- 092 · La pauta de clientes (ventas de naturaleza terceros) nunca comisiona (R-41), aunque la venta tenga un % de
-- partner cargado: había contratos de Pauta con 4%–5% (p. ej. Ramle, Colegio Trener) que sumaban comisión.
create or replace view v_comision_cuota with (security_invoker = true) as
with costo as (
  select cd.venta_id, sum(a_usd(cd.monto, cd.moneda, cd.fecha)) as costo_usd
  from costo_directo cd where cd.tipo = 'proveedor' and cd.anulado_en is null group by 1
)
select q.id as cuota_id, q.venta_id, vb.partner_id, vb.partner, vb.pct_comision,
       base.base_usd * vb.pct_comision as comision_usd,
       co.fecha_pago_completo,
       date_trunc('month', co.fecha_pago_completo)::date as periodo_ganada,
       base.base_usd
from v_cuota q
join v_venta_base vb on vb.id = q.venta_id
left join v_comprobante co on co.id = q.comprobante_id
left join costo c on c.venta_id = q.venta_id
cross join lateral (select greatest(0, q.monto_neto_usd * case when coalesce(vb.monto_neto_usd, 0) > 0
                                     then 1 - coalesce(c.costo_usd, 0) / vb.monto_neto_usd else 1 end) as base_usd) base
where vb.pct_comision > 0 and vb.partner_id is not null
  and vb.naturaleza = 'propio';   -- R-41: la pauta de terceros no comisiona
