-- 039 · Tablero de gerencia (R-66, D-30): de lo macro a lo micro. Equipo del mes (R-65), etapa de
-- cobranza (R-47), rentabilidad por cliente y mes (R-63) y alertas con metas configurables.
-- Todo se calcula aquí; la app solo muestra. La CEO lee por funciones de solo lectura (R-80).

-- ---------------------------------------------------------------- metas y días (config)
alter table config
  add column meta_margen         porcentaje not null default 0.30,   -- R-66
  add column meta_planilla_pct   porcentaje not null default 0.60,
  add column meta_caida_ventas   porcentaje not null default 0.15,
  add column meta_cobrado_pct    porcentaje not null default 0.85,
  add column cobranza_recordatorio_dias int not null default 30  check (cobranza_recordatorio_dias > 0),   -- R-47
  add column cobranza_carta_dias        int not null default 90  check (cobranza_carta_dias > 0),
  add column cobranza_demanda_dias      int not null default 180 check (cobranza_demanda_dias > 0),
  add column cobranza_castigo_dias      int not null default 365 check (cobranza_castigo_dias > 0);

-- ---------------------------------------------------------------- R-66: agencia mes a mes
create view v_gerencia_mes with (security_invoker = true) as
with v as (select periodo, sum(ventas_usd) as ventas_usd from v_ventas_mes group by 1),
     c as (select periodo, sum(ingreso_usd) as cobrado_usd from v_cobrado_mes group by 1)
select g.periodo,
       coalesce(v.ventas_usd, 0) as ventas_usd,
       g.ingresos_usd,
       coalesce(c.cobrado_usd, 0) as cobrado_usd,
       g.costos_directos_usd, g.planilla_usd, g.herramientas_usd, g.comisiones_usd,
       g.costos_directos_usd + g.planilla_usd + g.herramientas_usd + g.comisiones_usd as costos_usd,
       g.gp_usd,
       g.gp_usd / nullif(g.ingresos_usd, 0) as margen,
       g.planilla_usd / nullif(g.ingresos_usd, 0) as planilla_pct
from v_gp_agencia_mes g
left join v on v.periodo = g.periodo
left join c on c.periodo = g.periodo;

-- ---------------------------------------------------------------- R-65: equipo del mes
-- Una fila por modalidad y una fila total (modalidad nula). Cada persona cuenta una vez, en la
-- modalidad (tipo de recibo) por la que más cobra en el mes.
create view v_equipo_mes with (security_invoker = true) as
with p as (
  select periodo, persona_id, coalesce(tipo_recibo, 'Sin dato') as tipo_recibo, sum(costo_usd) as costo
  from v_planilla_usd group by 1, 2, 3
), pp as (
  select periodo, persona_id, sum(costo) as costo_usd,
         (array_agg(tipo_recibo order by costo desc, tipo_recibo))[1] as modalidad
  from p group by 1, 2
), agg as (
  select periodo, modalidad, count(*) as personas, sum(costo_usd) as costo_usd
  from pp group by grouping sets ((periodo, modalidad), (periodo))
)
select a.periodo, a.modalidad, a.personas, a.costo_usd,
       a.costo_usd / a.personas as costo_promedio_usd,
       case when a.modalidad is null then g.ingresos_usd / a.personas end as ingreso_por_persona_usd
from agg a
left join v_gp_agencia_mes g on g.periodo = a.periodo;

-- ---------------------------------------------------------------- R-63: rentabilidad por venta y mes
-- El costo indirecto de cada línea se reparte entre sus ventas según su ingreso del mes. Es la única
-- definición del reparto: v_gp_venta (vida de la venta) la suma.
create view v_gp_venta_mes with (security_invoker = true) as
with lm as (
  select periodo, linea_id, ingreso_usd, planilla_usd + direccion_usd + compartidos_usd as indirecto_usd
  from v_gp_linea_mes where linea_id is not null
), a as (
  select iv.periodo, iv.venta_id, sum(iv.ingreso_usd) as ingreso_usd,
         sum(lm.indirecto_usd * iv.ingreso_usd / nullif(lm.ingreso_usd, 0)) as indirecto_usd
  from v_ingreso_venta_mes iv
  join lm on lm.periodo = iv.periodo and lm.linea_id = iv.linea_id
  group by 1, 2
), d as (
  select date_trunc('month', cd.fecha)::date as periodo, cd.venta_id, sum(a_usd(cd.monto, cd.moneda, cd.fecha)) as directos_usd
  from costo_directo cd
  where cd.anulado_en is null and cd.tipo = 'proveedor'
  group by 1, 2
)
select coalesce(a.periodo, d.periodo) as periodo, coalesce(a.venta_id, d.venta_id) as venta_id,
       coalesce(a.ingreso_usd, 0) as ingreso_usd,
       coalesce(d.directos_usd, 0) as costos_directos_usd,
       coalesce(a.indirecto_usd, 0) as costo_asignado_usd,
       coalesce(a.ingreso_usd, 0) - coalesce(d.directos_usd, 0) - coalesce(a.indirecto_usd, 0) as gp_usd
from a full join d on d.periodo = a.periodo and d.venta_id = a.venta_id;

create or replace view v_gp_venta with (security_invoker = true) as
with asignado as (
  select venta_id, sum(ingreso_usd) as ingreso_usd, sum(costo_asignado_usd) as indirecto_usd
  from v_gp_venta_mes group by venta_id
)
select vb.id as venta_id, vb.codigo, vb.cliente_id, vb.cliente, vb.marca, vb.servicio, vb.categoria,
       vb.linea, vb.fecha_contrato,
       coalesce(a.ingreso_usd, 0) as ingreso_usd,
       coalesce(d.proveedor_usd, 0) as costos_directos_usd,
       coalesce(a.indirecto_usd, 0) as costo_asignado_usd,
       coalesce(a.ingreso_usd, 0) - coalesce(d.proveedor_usd, 0) - coalesce(a.indirecto_usd, 0) as gp_usd
from v_venta_base vb
left join asignado a on a.venta_id = vb.id
left join v_costo_proveedor_venta d on d.venta_id = vb.id
where vb.naturaleza = 'propio';

create view v_gp_cliente_mes with (security_invoker = true) as
select m.periodo, vb.cliente_id, vb.cliente, vb.linea,
       sum(m.ingreso_usd) as ingreso_usd,
       sum(m.costos_directos_usd + m.costo_asignado_usd) as costo_usd,
       sum(m.gp_usd) as gp_usd
from v_gp_venta_mes m
join v_venta_base vb on vb.id = m.venta_id
where vb.naturaleza = 'propio'
group by 1, 2, 3, 4;

-- ---------------------------------------------------------------- R-47: etapa de cobranza
create table etapa_cobranza (
  codigo  text primary key,
  orden   smallint not null unique,
  nombre  text not null,
  accion  text not null
);
insert into etapa_cobranza values
  ('recordatorio',   1, 'Recordatorio',               'Recordar por correo o WhatsApp la fecha de pago'),
  ('gestion',        2, 'Gestión',                    'Llamar y acordar fecha de pago (registrar la gestión)'),
  ('moroso',         3, 'Moroso',                     'Escalar: gerencia contacta al cliente; evaluar pausar el servicio'),
  ('carta_notarial', 4, 'Carta notarial',             'Enviar carta notarial de requerimiento de pago'),
  ('demanda',        5, 'Cobranza judicial',          'Evaluar demanda o cobranza judicial con el abogado'),
  ('castigo',        6, 'Evaluar provisión o castigo','Con el contador: provisionar o castigar la deuda');
alter table etapa_cobranza enable row level security;
create policy lectura on etapa_cobranza for select to authenticated using ((select app_rol()) is not null);
grant select on etapa_cobranza to authenticated;
revoke all on etapa_cobranza from anon;

create function etapa_cobranza(p_dias int) returns text language sql stable as $$
  select case
    when p_dias is null or p_dias <= 0 then null
    when p_dias > c.cobranza_castigo_dias then 'castigo'
    when p_dias > c.cobranza_demanda_dias then 'demanda'
    when p_dias > c.cobranza_carta_dias then 'carta_notarial'
    when p_dias > c.morosidad_dias then 'moroso'
    when p_dias > c.cobranza_recordatorio_dias then 'gestion'
    else 'recordatorio' end
  from cfg() c
$$;

create view v_cobranza_etapa with (security_invoker = true) as
select cc.cliente_id, cc.cliente, cc.comprobantes, cc.por_cobrar_usd, cc.vencido_usd, cc.dias_atraso,
       e.codigo as etapa, e.orden as etapa_orden, e.nombre as etapa_nombre, e.accion,
       cc.estado_gestion, cc.ultima_gestion, cc.proximo_paso, cc.proxima_fecha
from v_cobranza_cliente cc
join etapa_cobranza e on e.codigo = etapa_cobranza(cc.dias_atraso)
where cc.vencido_usd > 0;

-- ---------------------------------------------------------------- R-66: alertas del mes
-- De lo macro a lo micro (orden) y con su dato, su meta y lo necesario para decir qué hacer.
create function alertas_gerencia(p_periodo date)
returns table (orden int, nivel text, ambito text, codigo text, valor numeric, meta numeric, datos jsonb)
language sql stable as $$
with c as (select * from cfg()),
g as (select * from v_gerencia_mes where periodo = p_periodo),
g12 as (select * from v_gerencia_mes where periodo = (p_periodo - interval '12 months')::date),
prev6 as (select avg(ventas_usd) as prom, count(*) as n from v_gerencia_mes
          where periodo >= (p_periodo - interval '6 months')::date and periodo < p_periodo),
cob as (select etapa, count(*) as n, sum(vencido_usd) as usd from v_cobranza_etapa
        where etapa in ('carta_notarial', 'demanda') group by 1),
caidos as (select count(*) as n, coalesce(sum(ingreso_mensual_usd), 0) as usd from v_cliente_caido
           where caido_desde = p_periodo and tipo = 'recurrente')
select * from (
  select 10, 'critico', 'agencia', 'resultado_negativo', g.gp_usd, 0::numeric,
         jsonb_build_object('ingresos', g.ingresos_usd, 'costos', g.costos_usd)
  from g where g.gp_usd < 0
  union all
  select 20, case when g.planilla_pct > c.meta_planilla_pct + 0.2 then 'critico' else 'atencion' end, 'agencia', 'planilla_alta',
         g.planilla_pct, c.meta_planilla_pct,
         jsonb_build_object('planilla', g.planilla_usd, 'ingresos', g.ingresos_usd, 'antes', (select planilla_pct from g12),
                            'ingreso_faltante', g.planilla_usd / c.meta_planilla_pct - g.ingresos_usd,
                            'planilla_sobrante', g.planilla_usd - c.meta_planilla_pct * g.ingresos_usd)
  from g, c where g.planilla_pct > c.meta_planilla_pct
  union all
  select 30, 'atencion', 'agencia', 'margen_bajo', g.margen, c.meta_margen,
         jsonb_build_object('ingresos', g.ingresos_usd, 'ingreso_meta', g.costos_usd / (1 - c.meta_margen),
                            'costo_meta', g.ingresos_usd * (1 - c.meta_margen))
  from g, c where g.gp_usd >= 0 and g.margen < c.meta_margen
  union all
  select 40, 'atencion', 'agencia', 'planilla_crece', g.planilla_usd / g12.planilla_usd - 1, g.ingresos_usd / g12.ingresos_usd - 1,
         jsonb_build_object('planilla_antes', g12.planilla_usd, 'planilla', g.planilla_usd,
                            'ingresos_antes', g12.ingresos_usd, 'ingresos', g.ingresos_usd)
  from g join g12 on g12.planilla_usd > 0 and g12.ingresos_usd > 0
  where g.planilla_usd / g12.planilla_usd > g.ingresos_usd / g12.ingresos_usd
  union all
  select 50, 'atencion', 'linea', 'linea_negativa', l.gp_usd, 0::numeric,
         jsonb_build_object('linea', l.linea, 'ingresos', l.ingreso_usd, 'costos', l.costo_usd)
  from v_gp_linea_mes l where l.periodo = p_periodo and l.linea_id is not null and l.gp_usd < 0
  union all
  select 60, 'revisar', 'ventas', 'ventas_caen', g.ventas_usd / p.prom - 1, -c.meta_caida_ventas,
         jsonb_build_object('ventas', g.ventas_usd, 'promedio', p.prom)
  from g, prev6 p, c where p.n > 0 and p.prom > 0 and g.ventas_usd < p.prom * (1 - c.meta_caida_ventas)
  union all
  select 70, 'revisar', 'cobranza', 'cobrado_bajo', g.cobrado_usd / g.ingresos_usd, c.meta_cobrado_pct,
         jsonb_build_object('cobrado', g.cobrado_usd, 'ingresos', g.ingresos_usd)
  from g, c where g.ingresos_usd > 0 and g.cobrado_usd < c.meta_cobrado_pct * g.ingresos_usd
  union all
  select case k.etapa when 'demanda' then 80 else 81 end, case k.etapa when 'demanda' then 'critico' else 'atencion' end,
         'cobranza', 'cobranza_' || k.etapa, k.usd, null::numeric, jsonb_build_object('clientes', k.n)
  from cob k
  union all
  select 90, 'atencion', 'clientes', 'clientes_perdidos', r.perdidos, null::numeric,
         jsonb_build_object('activos_antes', r.activos_mes_anterior, 'nuevos', r.nuevos, 'caidos', k.n, 'ingreso_mensual', k.usd)
  from v_retencion_mes r, caidos k where r.periodo = p_periodo and r.perdidos > 0
) x (orden, nivel, ambito, codigo, valor, meta, datos)
order by orden
$$;

-- ---------------------------------------------------------------- lectura para los tres roles (R-80)
create function kpi_gerencia_mes() returns setof v_gerencia_mes language sql stable security definer
set search_path = public as $$ select * from v_gerencia_mes where (select app_rol()) is not null $$;
create view v_kpi_gerencia_mes as select * from kpi_gerencia_mes();

create function kpi_equipo_mes() returns setof v_equipo_mes language sql stable security definer
set search_path = public as $$ select * from v_equipo_mes where (select app_rol()) is not null $$;
create view v_kpi_equipo_mes as select * from kpi_equipo_mes();

create function kpi_cobranza_etapa() returns setof v_cobranza_etapa language sql stable security definer
set search_path = public as $$ select * from v_cobranza_etapa where (select app_rol()) is not null $$;
create view v_kpi_cobranza_etapa as select * from kpi_cobranza_etapa();

-- Rentabilidad por cliente en un rango de meses.
create function kpi_gp_cliente(p_desde date, p_hasta date)
returns table (cliente_id uuid, cliente text, linea text, ingreso_usd numeric, costo_usd numeric, gp_usd numeric, margen numeric)
language sql stable security definer set search_path = public as $$
  select cliente_id, cliente, string_agg(distinct linea, ', '), sum(ingreso_usd), sum(costo_usd), sum(gp_usd),
         sum(gp_usd) / nullif(sum(ingreso_usd), 0)
  from v_gp_cliente_mes
  where periodo between p_desde and p_hasta and (select app_rol()) is not null
  group by cliente_id, cliente
$$;

create function kpi_alertas_gerencia(p_periodo date)
returns table (orden int, nivel text, ambito text, codigo text, valor numeric, meta numeric, datos jsonb)
language sql stable security definer set search_path = public as $$
  select * from alertas_gerencia(p_periodo) where (select app_rol()) is not null
$$;

-- Metas y días visibles para explicar cada alerta.
create function kpi_metas_gerencia()
returns table (meta_margen numeric, meta_planilla_pct numeric, meta_caida_ventas numeric, meta_cobrado_pct numeric,
               morosidad_dias int, cobranza_recordatorio_dias int, cobranza_carta_dias int, cobranza_demanda_dias int, cobranza_castigo_dias int)
language sql stable security definer set search_path = public as $$
  select meta_margen, meta_planilla_pct, meta_caida_ventas, meta_cobrado_pct, morosidad_dias,
         cobranza_recordatorio_dias, cobranza_carta_dias, cobranza_demanda_dias, cobranza_castigo_dias
  from cfg() where (select app_rol()) is not null
$$;

revoke execute on function kpi_gerencia_mes(), kpi_equipo_mes(), kpi_cobranza_etapa(), kpi_gp_cliente(date, date),
  kpi_alertas_gerencia(date), kpi_metas_gerencia() from public, anon;
grant execute on function kpi_gerencia_mes(), kpi_equipo_mes(), kpi_cobranza_etapa(), kpi_gp_cliente(date, date),
  kpi_alertas_gerencia(date), kpi_metas_gerencia() to authenticated;
grant select on v_gerencia_mes, v_equipo_mes, v_gp_venta_mes, v_gp_cliente_mes, v_cobranza_etapa,
  v_kpi_gerencia_mes, v_kpi_equipo_mes, v_kpi_cobranza_etapa to authenticated;
revoke all on v_gerencia_mes, v_equipo_mes, v_gp_venta_mes, v_gp_cliente_mes, v_cobranza_etapa,
  v_kpi_gerencia_mes, v_kpi_equipo_mes, v_kpi_cobranza_etapa from anon;
