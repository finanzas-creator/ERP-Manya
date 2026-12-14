-- 061 · Ajustes de la auditoría del 14/12.
-- 1) R-81: "servicios activos" de un cliente no cuenta un servicio cuyas ventas están todas anuladas (al anular una venta
--    su servicio contratado quedaba "activo").
create or replace view v_cliente with (security_invoker = true) as
with ventas as (
  select cliente_id, count(*) as ventas, max(fecha_contrato) as ultima_venta,
         sum(monto_neto_usd) filter (where naturaleza = 'propio' and fecha_contrato > current_date - 365) as ventas_12m_usd
  from v_venta_base group by 1
), servicios as (                                                              -- R-81: lo anulado no cuenta
  select sc.cliente_id, count(*) filter (where sc.estado = 'activo') as servicios_activos
  from servicio_contratado sc
  where exists (select 1 from venta v where v.servicio_contratado_id = sc.id and v.anulado_en is null)
  group by 1
), deuda as (
  select cliente_id, sum(saldo_usd) as por_cobrar_usd,
         sum(saldo_usd) filter (where estado = 'vencida') as vencido_usd
  from v_cuota where not pagada and comprobante_id is not null group by 1
), marcas as (
  select cliente_id, string_agg(nombre, ', ' order by nombre) as marcas from marca group by 1
), documentos as (                                                             -- R-24
  select cliente_id, string_agg(numero, ', ' order by numero) as ruc
  from razon_social where anulado_en is null and numero is not null group by 1
)
select c.id, c.razon_social, doc.ruc, c.no_domiciliado, m.marcas,
       coalesce(s.servicios_activos, 0) as servicios_activos,
       coalesce(v.ventas, 0) as ventas, v.ultima_venta,
       coalesce(v.ventas_12m_usd, 0) as ventas_12m_usd,
       coalesce(d.por_cobrar_usd, 0) as por_cobrar_usd,
       coalesce(d.vencido_usd, 0) as vencido_usd
from cliente c
left join ventas v on v.cliente_id = c.id
left join servicios s on s.cliente_id = c.id
left join deuda d on d.cliente_id = c.id
left join marcas m on m.cliente_id = c.id
left join documentos doc on doc.cliente_id = c.id;

-- 2) R-06: el TC del día se trae de SUNAT cada hora (7:00 a 18:00 de Lima) hasta tenerlo, y cada intento queda anotado
--    (antes eran dos intentos al día y, si fallaban, no quedaba rastro: del 7 al 13/12 no entró el TC).
create table tc_sunat_intento (
  id         bigint generated always as identity primary key,
  en         timestamptz not null default now(),
  resultado  text not null
);
alter table tc_sunat_intento enable row level security;
create policy lectura on tc_sunat_intento for select to authenticated using ((select app_rol()) = 'admin');
grant select on tc_sunat_intento to authenticated;
revoke all on tc_sunat_intento from anon;

create or replace function actualizar_tc_sunat() returns text language plpgsql security definer set search_path = public as $$
declare r record; j jsonb; res text;
begin
  begin
    select status, content into r from extensions.http_get('https://api.apis.net.pe/v1/tipo-cambio-sunat');
    if r.status <> 200 then
      res := format('SUNAT no respondió (%s)', r.status);
    else
      j := r.content::jsonb;
      res := registrar_tc_sunat((j ->> 'fecha')::date, (j ->> 'compra')::numeric, (j ->> 'venta')::numeric);
    end if;
  exception when others then
    res := 'Error al consultar SUNAT: ' || sqlerrm;
  end;
  insert into tc_sunat_intento (resultado) values (left(res, 500));
  return res;
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobname) from cron.job where jobname in ('tc-sunat-manana', 'tc-sunat-tarde', 'tc-sunat-7am', 'tc-sunat-reintento');
    perform cron.schedule('tc-sunat', '0 12-23 * * *', $job$
      select actualizar_tc_sunat()
      where not exists (select 1 from public.tipo_cambio_sunat where fecha = (now() at time zone 'America/Lima')::date)
    $job$);
  end if;
end $$;
