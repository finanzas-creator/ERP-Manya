-- 096 · Cierre mensual de comisiones (R-91): el día 5 el sistema cierra lo generado el mes anterior (R-41) por
-- persona, más los ajustes de meses ya cerrados; queda por aprobar (se recalcula solo) hasta que Gerencia lo aprueba.
-- El cierre es la comisión de venta del mes (comision_pago): el costo del mes (R-60) y la pestaña "Comision de venta".

-- ---------------------------------------------------------------- corte (decisión de Gerencia)
-- Hasta qué mes lo generado ya se liquidó fuera del sistema. Sin FK a persona: la carga desde el sheet la recarga.
alter table config add column comision_liquidado_hasta date;   -- para quien no tiene corte propio
create table comision_corte (
  persona_id       int primary key,
  liquidado_hasta  mes not null,
  nota             text
);
alter table comision_corte enable row level security;
create policy lectura on comision_corte for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on comision_corte to authenticated;

-- ---------------------------------------------------------------- cierres y sus líneas
-- comision_pago: las filas que vinieron del sheet (cerrado_en null) y los cierres del sistema (R-91).
alter table comision_pago add column cerrado_en timestamptz,
                          add column aprobado_en timestamptz,
                          add column aprobado_por uuid;
create unique index comision_cierre_unico on comision_pago (periodo, persona_id)
  where cerrado_en is not null and anulado_en is null;

-- Lo aprobado, línea por línea (un hecho: lo que se aprobó pagar). Sin FK: la carga desde el sheet vacía comision_pago.
create table comision_linea (
  comision_pago_id  uuid not null,
  cuota_id          uuid not null,
  periodo_ganada    mes not null,
  monto_usd         numeric(18, 6) not null,
  primary key (comision_pago_id, cuota_id)
);
alter table comision_linea enable row level security;
create policy lectura on comision_linea for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on comision_linea to authenticated;

-- Por cerrar: la comisión de hoy de cada cuota menos lo ya aprobado, después del corte de la persona (R-91).
-- Un cobro anulado, un costo nuevo o un cambio de partner dejan la diferencia (positiva o negativa).
create view v_comision_por_cerrar with (security_invoker = true) as
with aprobado as (
  select l.cuota_id, cp.persona_id, sum(l.monto_usd) as monto, max(l.periodo_ganada) as periodo_ganada
  from comision_linea l join comision_pago cp on cp.id = l.comision_pago_id
  where cp.anulado_en is null and cp.aprobado_en is not null
  group by 1, 2
), hoy as (
  select cuota_id, partner_id as persona_id, comision_usd, periodo_ganada
  from v_comision_cuota where periodo_ganada is not null
)
select x.persona_id, x.cuota_id, x.periodo_ganada, x.monto_usd
from (select coalesce(h.persona_id, a.persona_id) as persona_id, coalesce(h.cuota_id, a.cuota_id) as cuota_id,
             coalesce(h.periodo_ganada, a.periodo_ganada) as periodo_ganada,
             coalesce(h.comision_usd, 0) - coalesce(a.monto, 0) as monto_usd
      from hoy h full join aprobado a on a.cuota_id = h.cuota_id and a.persona_id = h.persona_id) x
where abs(x.monto_usd) >= 0.005
  and x.periodo_ganada > coalesce((select k.liquidado_hasta from comision_corte k where k.persona_id = x.persona_id),
                                  (select comision_liquidado_hasta from config), '-infinity'::date);

-- Líneas de cada cierre: las aprobadas tal cual; las por aprobar van al cierre abierto más antiguo de su persona que
-- cubre su mes. Lo generado después del último cierre abierto aún no tiene cierre (el mes en curso).
create view v_comision_linea with (security_invoker = true) as
select l.comision_pago_id, cp.periodo, cp.persona_id, l.cuota_id, l.periodo_ganada, l.monto_usd, true as aprobada
from comision_linea l join comision_pago cp on cp.id = l.comision_pago_id
where cp.anulado_en is null and cp.aprobado_en is not null
union all
select b.id, b.periodo, p.persona_id, p.cuota_id, p.periodo_ganada, p.monto_usd, false
from v_comision_por_cerrar p
cross join lateral (select cp.id, cp.periodo from comision_pago cp
                    where cp.persona_id = p.persona_id and cp.cerrado_en is not null and cp.aprobado_en is null
                      and cp.anulado_en is null and cp.periodo >= p.periodo_ganada
                    order by cp.periodo limit 1) b;

-- Detalle legible de cada línea (cliente, servicio, factura, base, %), también para lo aún sin cierre.
create view v_comision_linea_detalle with (security_invoker = true) as
select l.comision_pago_id, l.periodo, l.persona_id, l.cuota_id, l.periodo_ganada, l.monto_usd, l.aprobada,
       vb.codigo as venta, vb.cliente, vb.marca, vb.servicio, co.serie_numero as factura, co.fecha_pago_completo,
       c.base_usd, c.pct_comision, pe.nombre as persona
from (select comision_pago_id, periodo, persona_id, cuota_id, periodo_ganada, monto_usd, aprobada from v_comision_linea
      union all
      select null, null, p.persona_id, p.cuota_id, p.periodo_ganada, p.monto_usd, false from v_comision_por_cerrar p
      where not exists (select 1 from v_comision_linea l where l.cuota_id = p.cuota_id and l.persona_id = p.persona_id
                        and not l.aprobada)) l
join cuota q on q.id = l.cuota_id
join v_venta_base vb on vb.id = q.venta_id
left join v_comprobante co on co.id = q.comprobante_id
left join v_comision_cuota c on c.cuota_id = l.cuota_id
join persona pe on pe.id = l.persona_id;

-- Por generar: comisión de cuotas aún no pagadas al 100% (se generará el mes en que se paguen, R-41).
create view v_comision_por_generar with (security_invoker = true) as
select c.partner_id as persona_id, c.partner as persona, c.cuota_id, vb.codigo as venta, vb.cliente, vb.marca, vb.servicio,
       co.serie_numero as factura, co.fecha_emision, co.fecha_limite, c.base_usd, c.pct_comision, c.comision_usd
from v_comision_cuota c
join v_venta_base vb on vb.id = c.venta_id
join cuota q on q.id = c.cuota_id
left join comprobante co on co.id = q.comprobante_id and co.anulado_en is null
where c.periodo_ganada is null and c.comision_usd > 0;

-- La comisión de venta del mes en dólares y en soles: un cierre por aprobar suma sus líneas de hoy (R-91).
create or replace view v_comision_pago_usd with (security_invoker = true) as
select c.id, c.periodo, c.persona_id, pe.nombre as persona, c.moneda, c.monto,
       u.monto_usd,
       case when c.moneda = 'PEN' then c.monto else u.monto_usd * tc_de(c.periodo) end as monto_pen,
       case when c.cerrado_en is null then 'sheet' when c.aprobado_en is null then 'por_aprobar' else 'aprobado' end as estado,
       c.cerrado_en, c.aprobado_en
from comision_pago c
join persona pe on pe.id = c.persona_id
cross join lateral (select case when c.cerrado_en is not null and c.aprobado_en is null
                                then coalesce((select sum(l.monto_usd) from v_comision_linea l where l.comision_pago_id = c.id), 0)
                                else a_usd(c.monto, c.moneda, c.periodo) end as monto_usd) u
where c.anulado_en is null;

-- ---------------------------------------------------------------- cerrar y aprobar
-- Cierra un mes ya terminado: un cierre por persona que tenga comisiones (o ajustes) sin cierre hasta ese mes.
create function comision_cerrar(p_periodo date default null) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := coalesce(date_trunc('month', p_periodo)::date,
                         (date_trunc('month', (now() at time zone 'America/Lima')::date) - interval '1 month')::date);
  n int;
begin
  -- la app entra como 'authenticator' (solo Gerencia); el cron del día 5 corre como el sistema
  if session_user = 'authenticator' and (select app_rol()) is distinct from 'admin' then
    raise exception 'R-91: solo Gerencia cierra las comisiones';
  end if;
  if v_mes >= date_trunc('month', (now() at time zone 'America/Lima')::date) then
    raise exception 'R-91: solo se cierra un mes terminado';
  end if;
  insert into comision_pago (periodo, persona_id, moneda, monto, cerrado_en)
  select v_mes, p.persona_id, 'USD', 0, now()
  from v_comision_por_cerrar p
  where p.periodo_ganada <= v_mes
    and not exists (select 1 from comision_pago cp where cp.persona_id = p.persona_id and cp.cerrado_en is not null
                      and cp.aprobado_en is null and cp.anulado_en is null and cp.periodo >= p.periodo_ganada)
    and not exists (select 1 from comision_pago cp where cp.persona_id = p.persona_id and cp.periodo = v_mes
                      and cp.cerrado_en is not null and cp.anulado_en is null)
  group by p.persona_id;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function comision_cerrar(date) from public, anon;
grant execute on function comision_cerrar(date) to authenticated;

-- Gerencia aprueba un cierre: sus líneas de hoy quedan fijas y el monto también.
create function comision_aprobar(p_id uuid) returns numeric
language plpgsql security definer set search_path = public as $$
declare v_total numeric;
begin
  if (select app_rol()) is distinct from 'admin' then
    raise exception 'R-91: solo Gerencia aprueba las comisiones';
  end if;
  if not exists (select 1 from comision_pago where id = p_id and cerrado_en is not null and aprobado_en is null and anulado_en is null) then
    raise exception 'R-91: ese cierre no está por aprobar';
  end if;
  insert into comision_linea (comision_pago_id, cuota_id, periodo_ganada, monto_usd)
  select comision_pago_id, cuota_id, periodo_ganada, monto_usd from v_comision_linea
  where comision_pago_id = p_id and not aprobada;
  select coalesce(sum(monto_usd), 0) into v_total from comision_linea where comision_pago_id = p_id;
  perform set_config('manya.comision', 'aprobar', true);
  update comision_pago set monto = v_total, moneda = 'USD', aprobado_en = now(), aprobado_por = auth.uid() where id = p_id;
  return v_total;
end $$;
revoke all on function comision_aprobar(uuid) from public, anon;
grant execute on function comision_aprobar(uuid) to authenticated;

-- R-91: un cierre aprobado no se anula ni se edita (lo que cambie va como ajuste al siguiente); desde el corte general
-- la comisión de venta del mes solo la calcula el sistema.
create function r91_comision_pago() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    -- a mano (usuario de la app); la carga desde el sheet y el cierre corren como funciones del sistema
    if new.cerrado_en is null and current_user = 'authenticated'
       and new.periodo > coalesce((select comision_liquidado_hasta from config), 'infinity'::date) then
      raise exception 'R-91: desde % la comisión de venta del mes la calcula el sistema (cierre del día 5)',
        to_char((select comision_liquidado_hasta from config) + interval '1 month', 'MM/YYYY');
    end if;
    return new;
  end if;
  if old.aprobado_en is not null and coalesce(current_setting('manya.comision', true), '') <> 'aprobar' then
    raise exception 'R-91: una comisión aprobada no se cambia ni se anula; la diferencia va al cierre siguiente';
  end if;
  if old.cerrado_en is not null and (new.periodo, new.persona_id) is distinct from (old.periodo, old.persona_id) then
    raise exception 'R-91: un cierre no cambia de mes ni de persona';
  end if;
  return new;
end $$;
create trigger comision_pago_r91 before insert or update on comision_pago for each row execute function r91_comision_pago();

-- ---------------------------------------------------------------- avisos (R-89, R-91)
create function mes_nombre(d date) returns text language sql immutable as $$
  select (array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre',
                'noviembre', 'diciembre'])[extract(month from d)::int] || ' ' || extract(year from d)::int
$$;

create or replace function alertas_sistema() returns table (tipo text, titulo text, detalle text, enlace text)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'xero_documento', 'No llegó a Xero: ' || coalesce(case when d.documento_recibido_id is not null then 'bill ' end, 'factura ')
             || coalesce(c.serie_numero, r.serie_numero, ''),
           case when d.ultimo_error ilike '%must be unique%' then 'Xero ya tiene una factura con ese número.'
                when d.ultimo_error ilike '%cuenta de ingreso%' then 'Falta asignar la cuenta contable del servicio en Xero.'
                else coalesce(d.ultimo_error, '') end,
           '/configuracion/integraciones'
    from xero_documento d left join comprobante c on c.id = d.comprobante_id left join documento_recibido r on r.id = d.documento_recibido_id
    where d.estado = 'error' and d.intentos >= 2
    union all
    select 'xero_adjunto', 'El PDF no se adjuntó en Xero: ' || coalesce(c.serie_numero, ''), coalesce(d.adjunto_error, ''), '/facturacion'
    from xero_documento d join comprobante c on c.id = d.comprobante_id
    where d.adjunto_intentos >= 5 and d.adjunto_error is not null
    union all
    select 'xero_pago', 'Un cobro o pago no llegó a Xero', coalesce(x.ultimo_error, ''), '/configuracion/integraciones'
    from xero_pago x where x.estado = 'error' and x.intentos >= 2
    union all
    select 'xero_nota', 'La nota de crédito ' || n.serie_numero || ' no llegó a Xero', coalesce(xn.ultimo_error, ''), '/facturacion'
    from xero_nota xn join nota_credito n on n.id = xn.nota_credito_id where xn.estado = 'error' and xn.intentos >= 2
    union all
    select 'xero_nota_aplicar', 'Aplica en Xero la nota de crédito ' || n.serie_numero,
           'Su factura ya no tenía saldo en Xero: aplícala allá como reembolso o a otra factura.', '/facturacion'
    from xero_nota xn join nota_credito n on n.id = xn.nota_credito_id
    where xn.estado = 'enviado' and not xn.aplicada and xn.aplicacion_error is not null
    union all
    select 'sheet', 'El sheet no se actualizó', coalesce(e.detalle ->> 'error', e.detalle::text), '/configuracion/integraciones'
    from (select distinct on (accion) * from sheet_escritura where en > now() - interval '1 day' order by accion, en desc) e
    where e.resultado <> 'ok'
    union all
    select 'nubefact', 'Nubefact no respondió: ' || c.serie_numero, 'Ábrelo en Facturación y usa "Verificar en Nubefact" (no lo emitas de nuevo).', '/facturacion'
    from comprobante c where c.nubefact_estado = 'pendiente' and c.anulado_en is null and c.creado_en < now() - interval '2 minutes'
    union all
    -- R-91: del 1 al 5, registrar los cobros y costos de proveedor del mes anterior antes del cierre de comisiones
    select 'comisiones_cobros', 'Antes del 5: registra los cobros de ' || mes_nombre(m.anterior),
           'El día 5 se calculan las comisiones de ' || mes_nombre(m.anterior) || ' con lo que esté registrado: '
             || 'todos los cobros (con su fecha real de pago) y los costos de proveedor de cada venta.', '/cobranza'
    from (select (date_trunc('month', (now() at time zone 'America/Lima')::date) - interval '1 month')::date as anterior,
                 extract(day from (now() at time zone 'America/Lima'))::int as dia) m
    where m.dia <= 5
    union all
    -- R-91: cierres por aprobar (Gerencia)
    select 'comisiones_aprobar', 'Comisiones de ' || mes_nombre(u.periodo) || ' por aprobar',
           count(*) || ' persona(s) · USD ' || to_char(sum(u.monto_usd), 'FM999G990D00'), '/costos'
    from v_comision_pago_usd u where u.estado = 'por_aprobar'
    group by u.periodo
  ) a
  where (select app_rol()) in ('admin', 'tesoreria')
$$;

-- ---------------------------------------------------------------- cierre automático el día 5 (R-91)
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('comisiones-cierre', '5 11 5 * *', $job$ select public.comision_cerrar() $job$);   -- 06:05 en Lima
  end if;
end $$;
