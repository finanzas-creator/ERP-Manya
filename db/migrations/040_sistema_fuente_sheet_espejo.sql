-- 040 · El sistema como fuente y el sheet administrativo como espejo (R-72, D-31, D-32).
-- Mientras datos_desde_sheet = sí (R-71) nada de esto actúa: los disparadores no encolan.

-- ---------------------------------------------------------------- catálogo: código de cada categoría en el sheet
-- La pestaña Contratos escribe el "Tipo de servicio" con su código (columna F). Se guarda en el catálogo
-- (los ids 1..9 son los que creó la migración del sheet, en el orden de etl/migrar.py CATEGORIAS).
alter table categoria add column codigo_sheet text unique;
update categoria c set codigo_sheet = v.codigo
from (values (1, 'Proformace'), (2, 'Gestion_de_media'), (3, 'Produccion audiovisual'), (4, 'Equipo_exclusivo'),
             (5, 'Inbound'), (6, 'Soporte'), (7, 'UX_UI'), (8, 'Branding'), (9, 'Hosting_y_dominio')) v(id, codigo)
where c.id = v.id;

-- Prefijo con que el sheet escribe los números de comprobante de cada empresa (R-39: "MM" = Manya Media).
alter table empresa add column prefijo_sheet text not null default '';
update empresa set prefijo_sheet = 'MM ' where ruc = '20606381132';

-- Texto del tipo de comprobante en la columna "Tipo de Recibo" del plan de facturación.
create function tipo_comprobante_sheet(t tipo_comprobante) returns text language sql immutable as $$
  select case t when 'factura' then 'Factura' when 'boleta' then 'Boleta'
                when 'recibo_honorarios' then 'Recibo' when 'comanda' then 'Comanda' end
$$;

-- ---------------------------------------------------------------- destino y filas
-- A qué sheet se escribe y la última fila usada de cada pestaña (las filas nuevas van debajo).
create table sheet_destino (
  hoja            text primary key check (hoja in ('Contratos', 'Plan de facturacion', 'Pagos de facturas')),
  spreadsheet_id  text not null,
  sheet_id        bigint not null,
  ultima_fila     int not null,
  fila_modelo     int not null      -- fila cuyas fórmulas por fila se copian a las filas nuevas
);

-- Fila del sheet de cada registro del sistema (la carga desde el sheet la conoce; las nuevas las asigna el escritor).
create table fila_sheet (
  tabla        text not null check (tabla in ('venta', 'cuota', 'pago')),
  registro_id  uuid not null,
  hoja         text not null references sheet_destino(hoja),
  fila         int not null check (fila >= 2),
  escrito_en   timestamptz,
  primary key (tabla, registro_id)
);
create index on fila_sheet (hoja, fila);

-- Registros por escribir (los encolan los disparadores; el escritor los saca al confirmar).
create table sheet_pendiente (
  tabla        text not null check (tabla in ('venta', 'cuota', 'pago')),
  registro_id  uuid not null,
  desde        timestamptz not null default now(),
  primary key (tabla, registro_id)
);

-- Bitácora de cada escritura y de cada verificación.
create table sheet_escritura (
  id         bigint generated always as identity primary key,
  en         timestamptz not null default now(),
  accion     text not null check (accion in ('escritura', 'verificacion')),
  resultado  text not null check (resultado in ('ok', 'error')),
  detalle    jsonb
);

alter table sheet_destino enable row level security;
alter table fila_sheet enable row level security;
alter table sheet_pendiente enable row level security;
alter table sheet_escritura enable row level security;
revoke all on sheet_destino, fila_sheet, sheet_pendiente, sheet_escritura from anon, authenticated;

-- ---------------------------------------------------------------- encolar (R-72)
create function sheet_encolar(p_tabla text, p_id uuid) returns void language sql as $$
  insert into sheet_pendiente (tabla, registro_id) values (p_tabla, p_id) on conflict do nothing
$$;

create function r72_encolar() returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Solo cuando el sistema es la fuente; el escritor marca su propia sesión para no encolarse a sí mismo.
  if (cfg()).datos_desde_sheet or coalesce(current_setting('manya.escritor_sheet', true), '') = 'si' then
    return null;
  end if;
  case tg_table_name
    when 'venta' then
      perform sheet_encolar('venta', new.id);
      if tg_op = 'UPDATE' and new.anulado_en is distinct from old.anulado_en then   -- su plan y sus pagos también
        perform sheet_encolar('cuota', q.id) from cuota q where q.venta_id = new.id;
        perform sheet_encolar('pago', p.id) from pago p join cuota q on q.id = p.cuota_id where q.venta_id = new.id;
      end if;
    when 'cuota' then
      perform sheet_encolar('cuota', new.id);
      if tg_op = 'UPDATE' and new.anulado_en is distinct from old.anulado_en then
        perform sheet_encolar('pago', p.id) from pago p where p.cuota_id = new.id;
      end if;
    when 'pago' then
      perform sheet_encolar('pago', new.id);
      perform sheet_encolar('cuota', new.cuota_id);                       -- último día de pago
    when 'comprobante' then
      perform sheet_encolar('cuota', q.id) from cuota q where q.comprobante_id = new.id;
    when 'costo_directo' then
      perform sheet_encolar('venta', new.venta_id);                       -- costo de proveedores y consumo de pauta
    when 'servicio_contratado' then                                     -- "Siguiente ciclo" de su última venta
      perform sheet_encolar('venta', v.id) from venta v where v.servicio_contratado_id = new.id;
  end case;
  return null;
end $$;

create trigger venta_r72 after insert or update on venta for each row execute function r72_encolar();
create trigger cuota_r72 after insert or update on cuota for each row execute function r72_encolar();
create trigger pago_r72 after insert or update on pago for each row execute function r72_encolar();
create trigger comprobante_r72 after update on comprobante for each row execute function r72_encolar();
create trigger costo_directo_r72 after insert or update on costo_directo for each row execute function r72_encolar();
create trigger servicio_contratado_r72 after update of estado on servicio_contratado
  for each row execute function r72_encolar();

-- ---------------------------------------------------------------- lo que dice cada fila (R-72)
-- Fechas como número de serie de Google Sheets; montos en USD como en el sheet.
create function serial_sheet(d date) returns int language sql immutable as $$ select d - date '1899-12-30' $$;

-- ID del contrato tal como lo arma la columna A de Contratos: Marca - Servicio - dd/mm/aa.
create view v_sheet_contrato as
select v.id as venta_id,
       coalesce(v.codigo_legacy,
                coalesce(m.nombre, c.razon_social) || ' - ' || s.nombre || ' - ' || to_char(v.fecha_contrato, 'DD/MM/YY')) as codigo,
       v.codigo_legacy is not null as codigo_fijo,
       v.anulado_en is not null as anulado,
       serial_sheet(v.fecha_contrato) as c_fecha,
       c.razon_social as d_razon_social,
       coalesce(m.nombre, c.razon_social) as e_marca,
       cat.codigo_sheet as f_tipo,
       s.nombre as g_servicio,
       v.descripcion as h_detalle,
       case when coalesce(v.modalidad, s.modalidad) = 'proyecto' then to_jsonb('Es un proyecto'::text)
            when sc.estado = 'finalizado' and v.id = (select v2.id from venta v2 where v2.servicio_contratado_id = sc.id
                                                       and v2.anulado_en is null order by v2.fecha_contrato desc, v2.creado_en desc limit 1)
              then to_jsonb('No se renueva'::text)
            when v.fecha_fin is not null then to_jsonb(serial_sheet(v.fecha_fin))
            else to_jsonb('No se renueva'::text)                       -- mensual sin siguiente ciclo
       end as j_siguiente_ciclo,
       case when coalesce(v.modalidad, s.modalidad) = 'proyecto' and v.fecha_fin is not null then serial_sheet(v.fecha_fin) end
         as m_entrega_final,
       v.monto_neto as n_monto,
       nullif((select sum(cd.monto) from costo_directo cd where cd.venta_id = v.id and cd.tipo = 'proveedor'
                 and cd.anulado_en is null), 0) as o_proveedores,
       v.pct_igv as q_pct_igv,
       p.nombre as y_partner,
       v.pct_comision as z_pct_partner,
       e.nombre as ab_equipo,
       nullif((select sum(cd.monto) from costo_directo cd where cd.venta_id = v.id and cd.tipo = 'consumo_pauta'
                 and cd.anulado_en is null), 0) as ac_consumo_pauta
from venta v
join servicio_contratado sc on sc.id = v.servicio_contratado_id
join cliente c on c.id = sc.cliente_id
left join marca m on m.id = sc.marca_id
join servicio s on s.id = sc.servicio_id
join categoria cat on cat.id = s.categoria_id
left join persona p on p.id = v.partner_id
left join equipo e on e.id = v.equipo_id;

-- Línea del plan de facturación: "contrato : N° de recibo"; Manya Media lleva el prefijo "MM " en el número.
create view v_sheet_cuota as
select q.id as cuota_id,
       q.venta_id,
       ct.codigo || ' : ' || coalesce(case when cp.anulado_en is null and cp.serie_numero is not null
                                           then em.prefijo_sheet || cp.serie_numero end, '') as codigo_calculado,
       q.codigo_legacy,
       q.anulado_en is not null or ct.anulado as anulado,
       ct.codigo as b_contrato,
       q.concepto as c_concepto,
       q.monto_neto as d_monto,
       v.pct_igv,
       case when cp.anulado_en is null then serial_sheet(cp.fecha_emision) end as g_emision,
       case when cp.anulado_en is null then tipo_comprobante_sheet(cp.tipo) end as h_tipo,
       case when cp.anulado_en is null and cp.serie_numero is not null then em.prefijo_sheet || cp.serie_numero end
         as i_numero,
       serial_sheet(q.fecha_limite) as j_limite_contrato,
       case when cp.anulado_en is null then serial_sheet(cp.fecha_limite) end as k_limite_cliente,
       case when cp.anulado_en is null then cp.pct_detraccion end as l_pct_detraccion,
       serial_sheet((select max(pg.fecha) from pago pg where pg.cuota_id = q.id and pg.anulado_en is null)) as aa_ultimo_pago
from cuota q
join venta v on v.id = q.venta_id
join v_sheet_contrato ct on ct.venta_id = q.venta_id
left join comprobante cp on cp.id = q.comprobante_id
left join empresa em on em.id = cp.empresa_id;

-- Fila de "Pagos de facturas": código de la línea, fecha, monto en la moneda de la cuenta, TC y cuenta.
create view v_sheet_pago as
select pg.id as pago_id,
       pg.cuota_id,
       pg.anulado_en is not null as anulado,
       serial_sheet(pg.fecha) as b_fecha,
       pg.monto as c_monto,
       pg.tc as d_tc,
       cb.nombre as f_banco
from pago pg
join cuenta_bancaria cb on cb.id = pg.cuenta_id;

-- ---------------------------------------------------------------- verificación ida y vuelta (R-72)
-- Después de leer el sheet espejo al esquema `carga` (preparar_carga + lotes, sin aplicar), compara lo que dice
-- el sheet con el sistema: ventas por ID de contrato, cuotas y pagos por código de línea (sin distinguir espacios
-- ni mayúsculas, D-19), contando y sumando montos. Devuelve las diferencias; vacío = el sheet dice lo mismo.
create function comparar_espejo() returns jsonb language plpgsql as $$
declare r jsonb := '{}';
begin
  with s as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from public.venta where anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from carga.venta group by 1)
  select r || jsonb_build_object('ventas', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where s.n is distinct from h.n or abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;

  with s as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(q.monto_neto) m
             from public.cuota q join public.venta v on v.id = q.venta_id
             where q.anulado_en is null and v.anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from carga.cuota group by 1)
  select r || jsonb_build_object('cuotas', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where s.n is distinct from h.n or abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;

  with s as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(p.monto) m
             from public.pago p join public.cuota q on q.id = p.cuota_id join public.venta v on v.id = q.venta_id
             where p.anulado_en is null and q.anulado_en is null and v.anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(p.monto) m
             from carga.pago p join carga.cuota q on q.id = p.cuota_id group by 1)
  select r || jsonb_build_object('pagos', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;
  return r;
end $$;
