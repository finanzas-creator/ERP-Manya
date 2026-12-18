-- 104 · Cobranza (R-34, R-31): de lo que falta cobrar de cada servicio, cuánto es detracción pendiente (se deposita en
-- el Banco de la Nación) y cuánto le falta pagar al cliente al banco. Columna nueva al final.
create or replace view v_cobranza with (security_invoker = true) as
select q.id, q.venta_id, q.orden, q.concepto, q.fecha_limite_contrato, q.comprobante_id, q.fecha_limite_cliente, q.moneda,
       q.fecha_contrato, q.cliente_id, q.cliente, q.marca, q.servicio, q.monto_neto, q.igv, q.total, q.pagado_banco,
       q.pagado_detraccion, q.ultimo_pago, q.pagado, q.saldo, q.saldo_usd, q.monto_neto_usd, q.vencimiento, q.pagada, q.estado,
       co.serie_numero, co.empresa_id,
       greatest(current_date - q.vencimiento, 0) as dias_atraso,
       case when q.vencimiento is null or q.vencimiento >= current_date then 'al_dia'
            when current_date - q.vencimiento <= 30 then '1-30'
            when current_date - q.vencimiento <= 60 then '31-60'
            when current_date - q.vencimiento <= 90 then '61-90'
            else '>90' end as tramo,
       least(greatest(q.saldo, 0), greatest(0, q.total * coalesce(co.pct_detraccion, 0) - q.pagado_detraccion)) as detraccion_pendiente
from v_cuota q
join comprobante co on co.id = q.comprobante_id
where not q.pagada;
