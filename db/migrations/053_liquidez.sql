-- 053 · Plan de liquidez: el mes actual y los dos siguientes, por quincena (R-79).
-- Parte del disponible de hoy (bancos operativos y caja según Xero, R-76) y suma lo que se espera cobrar y pagar en
-- cada quincena. Lo vencido o atrasado se pone en la quincena de hoy. Todo en USD con el TC de hoy; la app lo
-- muestra en la moneda elegida (R-08).

-- Qué parte de la planilla se paga a la quincena (el resto, a fin de mes). Supuesto a confirmar por el negocio.
alter table config add column liquidez_planilla_quincena numeric(4, 3) not null default 0.5
  check (liquidez_planilla_quincena between 0 and 1);

-- Quincenas del horizonte: del 1 al 15 y del 16 a fin de mes, del mes actual y los dos siguientes.
create view v_liquidez_tramo_base with (security_invoker = true) as
select row_number() over (order by d)::int as tramo, d as desde,
       case when extract(day from d) = 1 then d + 14 else (date_trunc('month', d) + interval '1 month - 1 day')::date end as hasta
from (select (date_trunc('month', current_date) + make_interval(months => g))::date + o as d
      from generate_series(0, 2) g, (values (0), (15)) v(o)) x;

-- Cada movimiento esperado: fecha (si ya pasó, hoy), concepto, monto en USD (+ entra, − sale) y si es estimado.
create view v_liquidez_movimiento with (security_invoker = true) as
with fin as (select max(hasta) as hasta from v_liquidez_tramo_base),
cfg as (select * from config),
mov as (
  -- Cobros facturados: lo que entra al banco (la detracción va al Banco de la Nación, no al disponible).
  select greatest(f.vencimiento, current_date) as fecha,
         case when f.estado = 'vencida' then 'Cobranza vencida (si se cobra)' else 'Cobros facturados' end as concepto,
         a_usd(greatest(f.total - f.detraccion - f.pagado_banco, 0), f.moneda, current_date) as monto_usd,
         f.estado = 'vencida' as estimado, f.cliente as detalle
  from v_facturacion f where f.estado in ('por_cobrar', 'vencida')
  union all
  -- Cuotas por facturar con fecha prevista en el horizonte (o atrasadas): estimado, sin la detracción.
  select greatest(coalesce(q.fecha_limite_contrato, current_date), current_date), 'Por facturar (fecha prevista)',
         q.saldo_usd * case when q.igv > 0 and q.saldo_usd * tc_de(current_date) > cfg.detraccion_umbral_pen
                            then 1 - cfg.detraccion_pct else 1 end,
         true, q.cliente
  from v_cuota q, cfg where q.estado = 'por_facturar'
  union all
  -- Mensualidades de los próximos meses (aún sin venta registrada): el ingreso recurrente promedio de los 3 meses
  -- anteriores, con IGV y sin la detracción, cobrado en la segunda quincena. Estimado.
  select (date_trunc('month', current_date) + make_interval(months => g))::date + 19, 'Mensualidades (estimado)',
         r.promedio * (1 + cfg.igv_pct) * (1 - cfg.detraccion_pct), true, null
  from cfg, generate_series(1, 2) g,
       (select sum(ingreso_usd) / 3 as promedio from v_ingreso_venta_mes
        where modalidad = 'mensual' and periodo >= date_trunc('month', current_date) - interval '3 months'
          and periodo < date_trunc('month', current_date)) r
  union all
  -- Comprobantes recibidos por pagar (R-77).
  select greatest(coalesce(d.fecha_vencimiento, d.fecha_emision), current_date), 'Proveedores por pagar',
         -a_usd(d.saldo, d.moneda, current_date), d.estado = 'por_aprobar', d.proveedor
  from v_documento_recibido d where d.estado in ('por_aprobar', 'por_pagar', 'pago_parcial', 'vencido')
  union all
  -- Planilla: la del último mes registrado, cada mes (parte a la quincena, el resto a fin de mes).
  select t.d, 'Planilla', -p.total * case when extract(day from t.d) = 15 then cfg.liquidez_planilla_quincena
                                          else 1 - cfg.liquidez_planilla_quincena end, true, null
  from cfg,
       (select sum(costo_usd) as total from v_planilla_usd
        where periodo = (select max(periodo) from v_planilla_usd where periodo < date_trunc('month', current_date))) p,
       (select (date_trunc('month', current_date) + make_interval(months => g))::date + 14 as d from generate_series(0, 2) g
        union all
        select (date_trunc('month', current_date) + make_interval(months => g + 1) - interval '1 day')::date
        from generate_series(0, 2) g) t
  where t.d >= current_date
  union all
  -- Herramientas y comisiones: el promedio mensual de los 3 meses anteriores, a fin de mes.
  select t.d, c.concepto, -c.promedio, true, null
  from (select 'Herramientas' as concepto, sum(monto_usd) / 3 as promedio from v_herramienta_usd
        where periodo >= date_trunc('month', current_date) - interval '3 months' and periodo < date_trunc('month', current_date)
        union all
        select 'Comisiones', sum(monto_usd) / 3 from v_comision_pago_usd
        where periodo >= date_trunc('month', current_date) - interval '3 months' and periodo < date_trunc('month', current_date)) c,
       (select (date_trunc('month', current_date) + make_interval(months => g + 1) - interval '1 day')::date as d
        from generate_series(0, 2) g) t
  where t.d >= current_date
)
select t.tramo, m.fecha, m.concepto, m.monto_usd, m.estimado, m.detalle
from mov m, fin join v_liquidez_tramo_base t on true
where m.fecha <= fin.hasta and m.fecha between t.desde and t.hasta and coalesce(m.monto_usd, 0) <> 0;

-- Cada quincena: lo que entra, lo que sale y el saldo disponible al final (parte del disponible de hoy).
create view v_liquidez with (security_invoker = true) as
with inicio as (select coalesce(sum(saldo_usd) filter (where disponible), 0) as saldo from v_banco_saldo),
t as (
  select b.tramo, b.desde, b.hasta,
         coalesce(sum(m.monto_usd) filter (where m.monto_usd > 0), 0) as entradas,
         coalesce(-sum(m.monto_usd) filter (where m.monto_usd < 0), 0) as salidas,
         coalesce(sum(m.monto_usd) filter (where m.monto_usd > 0 and m.estimado), 0) as entradas_estimadas
  from v_liquidez_tramo_base b left join v_liquidez_movimiento m on m.tramo = b.tramo
  group by 1, 2, 3)
-- Dos saldos: el firme (solo cobros facturados en plazo; todos los pagos) y el que cuenta también lo estimado
-- (cobranza vencida, por facturar y mensualidades futuras).
select t.*, i.saldo as saldo_inicial_hoy,
       i.saldo + sum(t.entradas - t.entradas_estimadas - t.salidas) over (order by t.tramo) as saldo_final_firme,
       i.saldo + sum(t.entradas - t.salidas) over (order by t.tramo) as saldo_final
from t, inicio i
where t.hasta >= current_date;

grant select on v_liquidez_tramo_base, v_liquidez_movimiento, v_liquidez to authenticated;
