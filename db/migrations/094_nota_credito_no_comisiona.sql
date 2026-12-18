-- 094 · Lo cerrado con nota de crédito no comisiona (R-41). El sheet registraba algunas notas de crédito como "cobro"
-- en las cuentas "NC USD" / "NC Soles": no entró dinero. Ahora es un atributo de la cuenta (no se deduce del nombre).
-- Caso que lo destapó: Sabina Restobar E001-3627 (la mitad se cerró con nota de crédito el 02/09/2026).
alter table cuenta_bancaria add column es_nota_credito boolean not null default false;
update cuenta_bancaria set es_nota_credito = true where id in (11, 12);   -- NC Soles, NC USD (Templates), decisión de Gerencia 18/12/2026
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
  and vb.naturaleza = 'propio'   -- R-41: la pauta de terceros no comisiona
  and not exists (select 1 from pago p join cuenta_bancaria cb on cb.id = p.cuenta_id   -- R-41: cerrada con nota de crédito
                  where p.cuota_id = q.id and p.anulado_en is null and cb.es_nota_credito);

-- La recarga desde el sheet conserva el atributo (como numero, cci, activo y recibe_cobros, 069).
create or replace function aplicar_carga(p_revision text, p_forzar boolean default false) returns jsonb
language plpgsql as $$
declare
  t text; n_nuevo bigint; n_hoy bigint; filas jsonb := '{}'; sin_cuadrar int; gc record;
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
  drop table if exists g_empresa, g_categoria, g_servicio, g_cuenta, g_razon, g_marca, g_comprobante, g_gestion, g_nota, g_tc;
  create temp table g_empresa on commit drop as select * from public.empresa;
  create temp table g_categoria on commit drop as select nombre, codigo_sheet from public.categoria;
  create temp table g_servicio on commit drop as
    select c.nombre categoria, s.nombre, s.activo from public.servicio s join public.categoria c on c.id = s.categoria_id;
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
         ubigeo = g.ubigeo, correo = g.correo, telefono = g.telefono, cuenta_detracciones = g.cuenta_detracciones,
         prefijo_sheet = g.prefijo_sheet                                 -- R-72: "MM " de Manya Media en el sheet
  from g_empresa g where g.id = e.id;
  -- R-72: el código con que el sheet escribe cada tipo de servicio, y los servicios desactivados en el ERP
  update public.categoria c set codigo_sheet = g.codigo_sheet from g_categoria g where g.nombre = c.nombre;
  update public.servicio s set activo = g.activo
  from g_servicio g join public.categoria c on c.nombre = g.categoria
  where s.categoria_id = c.id and s.nombre = g.nombre;
  update public.cuenta_bancaria c set numero = g.numero, cci = g.cci, activo = g.activo, recibe_cobros = g.recibe_cobros, es_nota_credito = g.es_nota_credito
  from g_cuenta g where g.nombre = c.nombre;
  -- R-71: las cuentas que solo viven en el ERP (p. ej. Caja chica, R-31) vuelven con su mismo número interno;
  -- si ese número ya lo tomó otra cuenta, toman uno nuevo
  for gc in select g.* from g_cuenta g where not exists (select 1 from public.cuenta_bancaria c where c.nombre = g.nombre) order by g.id loop
    insert into public.cuenta_bancaria overriding system value
    select (jsonb_populate_record(null::public.cuenta_bancaria, to_jsonb(gc) || jsonb_build_object('id',
      case when exists (select 1 from public.cuenta_bancaria where id = gc.id)
           then (select max(id) + 1 from public.cuenta_bancaria) else gc.id end))).*;
  end loop;
  -- lo que solo vive en el ERP y apunta a una cuenta (bancos de Xero, pagos a proveedores) sigue a su cuenta por nombre
  update public.xero_banco x set cuenta_id = c.id
  from g_cuenta g join public.cuenta_bancaria c on c.nombre = g.nombre where x.cuenta_id = g.id and c.id <> g.id;
  update public.pago_recibido p set cuenta_id = c.id
  from g_cuenta g join public.cuenta_bancaria c on c.nombre = g.nombre where p.cuenta_id = g.id and c.id <> g.id;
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
