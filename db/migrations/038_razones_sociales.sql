-- 038 · Razones sociales de facturación (R-24, D-29).
-- Un cliente es la cuenta comercial; se le factura a una o varias razones sociales (cada una con su
-- documento). Cada comprobante guarda a cuál se emitió. Ambas cosas viven solo en el ERP (R-71): la
-- recarga desde el sheet las conserva. Los datos fiscales que estaban en `cliente` pasan aquí.

create table razon_social (
  id                  uuid primary key default gen_random_uuid(),
  cliente_id          uuid not null references cliente,
  tipo_documento      tipo_documento not null default 'RUC',             -- catálogo 06 SUNAT
  numero              text,
  nombre              text not null check (trim(nombre) <> ''),          -- nombre legal
  direccion_fiscal    text,
  correo_facturacion  text,
  creado_en           timestamptz not null default now(),
  anulado_en          timestamptz,
  anulado_motivo      text,
  check ((anulado_en is null) = (anulado_motivo is null)),
  check (case tipo_documento
           when 'RUC' then numero ~ '^(10|15|17|20)\d{9}$'
           when 'DNI' then numero ~ '^\d{8}$'
           when 'SIN_DOCUMENTO' then numero is null
           else coalesce(trim(numero), '') <> '' end)
);
-- R-24: un documento pertenece a un solo cliente
create unique index razon_social_documento on razon_social (tipo_documento, numero)
  where anulado_en is null and numero is not null;
create index on razon_social (cliente_id);

insert into razon_social (cliente_id, tipo_documento, numero, nombre, direccion_fiscal, correo_facturacion)
select id, tipo_documento, ruc, razon_social, direccion_fiscal, correo_facturacion from cliente where ruc is not null;

-- R-24: a quién se emitió cada comprobante (dato legal impreso)
alter table comprobante add column razon_social_id uuid references razon_social;

-- R-24: la razón social es una del cliente de las cuotas del comprobante (sin cuotas: cualquiera)
create function r24_razon_del_cliente(p_comprobante uuid, p_razon uuid) returns boolean language sql stable as $$
  select p_razon is null or exists (
    select 1 from razon_social r
    where r.id = p_razon
      and (not exists (select 1 from cuota c where c.comprobante_id = p_comprobante and c.anulado_en is null)
           or r.cliente_id in (select sc.cliente_id from cuota c
                               join venta v on v.id = c.venta_id
                               join servicio_contratado sc on sc.id = v.servicio_contratado_id
                               where c.comprobante_id = p_comprobante and c.anulado_en is null)))
$$;
create function r24_razon_social_comprobante() returns trigger language plpgsql as $$
begin
  if not r24_razon_del_cliente(new.id, new.razon_social_id) then
    raise exception 'R-24: esa razón social no es del cliente de este comprobante';
  end if;
  if exists (select 1 from razon_social where id = new.razon_social_id and anulado_en is not null) then
    raise exception 'R-24: esa razón social está anulada';
  end if;
  return new;
end $$;
create trigger comprobante_r24 before insert or update of razon_social_id on comprobante
  for each row when (new.razon_social_id is not null) execute function r24_razon_social_comprobante();

-- Vistas: el RUC del comprobante es el de su razón social; la ficha del cliente lista sus documentos.
create or replace view v_facturacion with (security_invoker = true) as
with lineas as (
  select c.comprobante_id, min(sc.cliente_id::text)::uuid as cliente_id, min(v.moneda::text)::moneda as moneda,
         sum(c.monto_neto) as neto, sum(c.monto_neto * (1 + v.pct_igv)) as total, count(*) as cuotas
  from cuota c join venta v on v.id = c.venta_id join servicio_contratado sc on sc.id = v.servicio_contratado_id
  where c.anulado_en is null and c.comprobante_id is not null
  group by c.comprobante_id
), notas as (
  select comprobante_id, count(*) as notas, sum(monto_neto) as notas_neto
  from nota_credito where anulado_en is null group by comprobante_id
)
select co.id, co.empresa_id, e.nombre as empresa, e.ruc as empresa_ruc, co.tipo, co.serie_numero,
       co.fecha_emision, co.fecha_limite, co.pct_detraccion, l.cliente_id, cl.razon_social as cliente,
       rs.numero as cliente_ruc, l.moneda, l.neto, l.total, l.cuotas,
       coalesce(n.notas, 0) as notas_credito, coalesce(n.notas_neto, 0) as notas_credito_neto,
       vc.saldo, vc.pagado_banco, vc.pagado_detraccion, vc.vencimiento, vc.detraccion,
       case
         when co.anulado_en is not null then 'anulado'
         when t.comprobante_id is not null then 'sin_efecto'
         when vc.pagado_100 then 'pagada'
         when vc.vencimiento < current_date then 'vencida'
         else 'por_cobrar'
       end as estado,
       co.anulado_motivo, t.serie_numero as nota_credito_total, co.archivo_pdf, co.archivo_xml,
       co.razon_social_id, rs.nombre as receptor, rs.tipo_documento as receptor_tipo_documento   -- R-24
from comprobante co
join empresa e on e.id = co.empresa_id
left join lineas l on l.comprobante_id = co.id
left join cliente cl on cl.id = l.cliente_id
left join razon_social rs on rs.id = co.razon_social_id
left join notas n on n.comprobante_id = co.id
left join v_nota_credito_total t on t.comprobante_id = co.id
left join v_comprobante vc on vc.id = co.id;

create or replace view v_cliente with (security_invoker = true) as
with ventas as (
  select cliente_id, count(*) as ventas, max(fecha_contrato) as ultima_venta,
         sum(monto_neto_usd) filter (where naturaleza = 'propio' and fecha_contrato > current_date - 365) as ventas_12m_usd
  from v_venta_base group by 1
), servicios as (
  select cliente_id, count(*) filter (where estado = 'activo') as servicios_activos
  from servicio_contratado group by 1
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

alter table cliente drop column ruc, drop column tipo_documento, drop column direccion_fiscal, drop column correo_facturacion;

-- R-71: lo que la app registra en tablas del sheet (los datos fiscales del cliente ya no están en `cliente`).
create or replace function registro_en_erp() returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'columnas', jsonb_build_object(
      'empresa', jsonb_build_array('nombre_comercial', 'direccion_fiscal', 'ubigeo', 'correo', 'telefono', 'cuenta_detracciones'),
      'cuenta_bancaria', jsonb_build_array('numero', 'cci', 'activo'),
      'comprobante', jsonb_build_array('autodetraccion_fecha', 'autodetraccion_operacion', 'autodetraccion_constancia',
                                       'archivo_pdf', 'archivo_xml', 'razon_social_id'),     -- R-24
      'tipo_cambio_mensual', jsonb_build_array('tc', 'fuente')),           -- D-14: TC de los meses sin sheet
    'altas', jsonb_build_array('marca', 'tipo_cambio_mensual'))
$$;

-- R-71: la recarga conserva las razones sociales y a cuál se emitió cada comprobante.
create or replace function aplicar_carga(p_revision text, p_forzar boolean default false) returns jsonb
language plpgsql as $$
declare
  t text; n_nuevo bigint; n_hoy bigint; filas jsonb := '{}'; sin_cuadrar int;
  todas text[] := tablas_carga() || array['razon_social', 'gestion_cobranza', 'nota_credito'];
begin
  if to_regnamespace('carga') is null then raise exception 'R-71: no hay carga preparada'; end if;
  -- 1) una carga que trae bastante menos que lo que hay se rechaza (sheet incompleto o mal leído)
  foreach t in array array['cliente', 'venta', 'comprobante', 'cuota', 'pago'] loop
    execute format('select count(*) from carga.%I', t) into n_nuevo;
    execute format('select count(*) from public.%I', t) into n_hoy;
    filas := filas || jsonb_build_object(t, n_nuevo);
    if not p_forzar and n_nuevo < n_hoy * (1 - (cfg()).carga_caida_max_pct) then
      raise exception 'R-71: la carga trae % filas de % y hoy hay %; no se aplica', n_nuevo, t, n_hoy;
    end if;
  end loop;

  -- 2) lo que solo vive en el ERP
  drop table if exists g_empresa, g_cuenta, g_razon, g_marca, g_comprobante, g_gestion, g_nota, g_tc;
  create temp table g_empresa on commit drop as select * from public.empresa;
  create temp table g_cuenta on commit drop as select * from public.cuenta_bancaria;
  create temp table g_razon on commit drop as select * from public.razon_social;
  create temp table g_marca on commit drop as select * from public.marca;
  create temp table g_comprobante on commit drop as
    select id, autodetraccion_fecha, autodetraccion_operacion, autodetraccion_constancia, archivo_pdf, archivo_xml, razon_social_id
    from public.comprobante
    where num_nonnulls(autodetraccion_fecha, autodetraccion_operacion, autodetraccion_constancia, archivo_pdf, archivo_xml, razon_social_id) > 0;
  create temp table g_gestion on commit drop as select * from public.gestion_cobranza;
  create temp table g_nota on commit drop as select * from public.nota_credito;
  create temp table g_tc on commit drop as select * from public.tipo_cambio_mensual;

  -- 3) reemplazo (la bitácora no registra la recarga; el cierre mensual sigue protegiendo, R-70)
  foreach t in array todas loop
    if exists (select 1 from pg_trigger where tgname = t || '_auditoria') then
      execute format('alter table public.%I disable trigger %I', t, t || '_auditoria');
    end if;
  end loop;
  execute 'truncate ' || (select string_agg(format('public.%I', x), ', ') from unnest(todas) x) || ' restart identity';
  foreach t in array tablas_carga() loop
    execute format('insert into public.%I overriding system value select * from carga.%I', t, t);
  end loop;

  -- 4) se devuelve lo del ERP
  alter table public.comprobante disable trigger comprobante_r24;   -- R-24: se repone, no se asigna de nuevo
  update public.empresa e set nombre_comercial = g.nombre_comercial, direccion_fiscal = g.direccion_fiscal,
         ubigeo = g.ubigeo, correo = g.correo, telefono = g.telefono, cuenta_detracciones = g.cuenta_detracciones
  from g_empresa g where g.id = e.id;
  update public.cuenta_bancaria c set numero = g.numero, cci = g.cci, activo = g.activo
  from g_cuenta g where g.nombre = c.nombre;
  insert into public.razon_social select g.* from g_razon g          -- R-24
  where exists (select 1 from public.cliente c where c.id = g.cliente_id);
  insert into public.marca
  select g.* from g_marca g
  where exists (select 1 from public.cliente c where c.id = g.cliente_id)
    and not exists (select 1 from public.marca m where m.id = g.id
                    or (m.cliente_id = g.cliente_id and lower(m.nombre) = lower(g.nombre)));
  update public.comprobante c set autodetraccion_fecha = g.autodetraccion_fecha,
         autodetraccion_operacion = g.autodetraccion_operacion, autodetraccion_constancia = g.autodetraccion_constancia,
         archivo_pdf = g.archivo_pdf, archivo_xml = g.archivo_xml,
         razon_social_id = case when r24_razon_del_cliente(c.id, g.razon_social_id) then g.razon_social_id end
  from g_comprobante g where g.id = c.id;
  alter table public.comprobante enable trigger comprobante_r24;
  insert into public.gestion_cobranza select * from g_gestion g
  where exists (select 1 from public.cliente c where c.id = g.cliente_id);
  insert into public.nota_credito select * from g_nota g
  where exists (select 1 from public.comprobante c where c.id = g.comprobante_id);
  -- D-14: el TC de los meses que el sheet no trae es el de SUNAT (o el corregido a mano): se conserva
  -- el que había si tenía fuente, y si no, el último TC venta SUNAT publicado en ese mes.
  insert into public.tipo_cambio_mensual select * from g_tc g
  where g.fuente is not null and not exists (select 1 from public.tipo_cambio_mensual x where x.periodo = g.periodo);
  insert into public.tipo_cambio_mensual (periodo, tc, fuente)
  select distinct on (date_trunc('month', s.fecha)) date_trunc('month', s.fecha)::date, s.venta, 'sunat'
  from tipo_cambio_sunat s
  where not exists (select 1 from public.tipo_cambio_mensual x where x.periodo = date_trunc('month', s.fecha)::date)
  order by date_trunc('month', s.fecha), s.fecha desc;

  -- 5) secuencias y bitácora otra vez activas
  for t in select c.table_name from information_schema.columns c
           where c.table_schema = 'public' and c.is_identity = 'YES' and c.column_name = 'id'
             and c.table_name = any(tablas_carga()) loop
    execute format('select setval(pg_get_serial_sequence(%L, ''id''), coalesce((select max(id) from public.%I), 0) + 1, false)',
                   'public.' || t, t);
  end loop;
  perform setval('venta_codigo_seq', greatest((select count(*) from public.venta), 1));
  foreach t in array todas loop
    if exists (select 1 from pg_trigger where tgname = t || '_auditoria') then
      execute format('alter table public.%I enable trigger %I', t, t || '_auditoria');
    end if;
  end loop;
  drop schema carga cascade;

  select count(*) filter (where not cuadra) into sin_cuadrar from v_validacion_mes;
  filas := filas || jsonb_build_object('meses_sin_cuadrar', sin_cuadrar,
    'gestiones', (select count(*) from public.gestion_cobranza), 'notas_credito', (select count(*) from public.nota_credito));
  insert into carga_sheet (revision, resultado, filas, detalle)
  values (p_revision, 'ok', filas, case when sin_cuadrar > 0 then sin_cuadrar || ' meses no cuadran con el sheet (ver Validación)' end);
  return filas;
end $$;

revoke execute on function aplicar_carga(text, boolean) from public, anon, authenticated;

-- R-81: las razones sociales se anulan, no se borran.
create or replace function anular(p_tabla text, p_id uuid, p_motivo text) returns void language plpgsql as $$
begin
  if p_tabla not in ('venta', 'cuota', 'comprobante', 'pago', 'costo_directo', 'planilla',
                     'herramienta_gasto', 'comision_pago', 'gestion_cobranza', 'nota_credito', 'razon_social') then
    raise exception 'R-81: % no admite anulación', p_tabla;
  end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'R-81: la anulación requiere motivo'; end if;
  execute format('update %I set anulado_en = now(), anulado_motivo = $1 where id = $2 and anulado_en is null', p_tabla)
    using p_motivo, p_id;
end $$;

-- Permisos y bitácora como el resto (R-80, R-82): Administrador y Tesorería.
alter table razon_social enable row level security;
create policy lectura on razon_social for select to authenticated using ((select app_rol() in ('admin', 'tesoreria')));
create policy alta on razon_social for insert to authenticated with check ((select app_rol() in ('admin', 'tesoreria')));
create policy edicion on razon_social for update to authenticated
  using ((select app_rol() in ('admin', 'tesoreria'))) with check ((select app_rol() in ('admin', 'tesoreria')));
grant select, insert, update on razon_social to authenticated;
revoke all on razon_social from anon;
create trigger razon_social_auditoria after insert or update or delete on razon_social
  for each row execute function registrar_auditoria();
