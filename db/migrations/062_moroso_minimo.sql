-- 062 · Morosos: una deuda atrasada de hasta config.moroso_minimo_usd se tolera (R-37).
-- Decisión del dueño (14-dic-2026): se toleran hasta US$ 13 (así Charla y Chela, US$ 12.07, no es moroso).
alter table config add column moroso_minimo_usd numeric(12,2) not null default 13 check (moroso_minimo_usd >= 0);

-- R-37: moroso = deuda con más de config.morosidad_dias de atraso que suma más de
-- config.moroso_minimo_usd. Mismas columnas que en 022.
create or replace view v_morosidad with (security_invoker = true) as
with deuda as (
  select cliente_id, min(cliente) as cliente,
         sum(saldo_usd) filter (where dias_atraso > 0) as vencido_usd,
         sum(saldo_usd) filter (where dias_atraso > (cfg()).morosidad_dias) as moroso_usd,
         max(dias_atraso) as dias_atraso,
         count(distinct comprobante_id) filter (where dias_atraso > 0) as comprobantes_vencidos
  from v_cobranza group by cliente_id
), ultima as (
  select distinct on (cliente_id) * from v_gestion_cobranza order by cliente_id, fecha desc, registrado_en desc
)
select d.cliente_id, d.cliente, d.vencido_usd, coalesce(d.moroso_usd, 0) as moroso_usd, d.dias_atraso,
       d.comprobantes_vencidos,
       d.dias_atraso > (cfg()).morosidad_dias and coalesce(d.moroso_usd, 0) > (cfg()).moroso_minimo_usd as moroso,  -- R-37
       u.fecha as ultima_gestion, u.tipo as ultima_tipo, u.detalle as ultima_detalle,
       u.compromiso_fecha, u.compromiso_monto, u.proximo_paso, u.proxima_fecha,
       case
         when u.fecha is null then 'sin_gestion'
         when u.compromiso_fecha < current_date then 'compromiso_incumplido'
         when u.proxima_fecha < current_date then 'seguimiento_atrasado'
         else 'en_gestion'
       end as estado_gestion
from deuda d
left join ultima u on u.cliente_id = d.cliente_id
where d.vencido_usd > 0;

notify pgrst, 'reload schema';
