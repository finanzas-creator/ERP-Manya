-- R-72 + R-06: el sheet administrativo lleva los contratos y su plan en USD (columna "Costo neto (USD)") y los
-- pagos en soles con su TC. Una venta en soles se escribe convertida con el TC de su mes (R-06), y el pago en soles
-- de una venta en soles lleva ese TC (en el sistema su TC es 1 porque no hay conversión). La verificación ida y
-- vuelta compara también en USD.

-- ID del contrato tal como lo arma la columna A de Contratos: Marca - Servicio - dd/mm/aa.
create or replace view v_sheet_contrato as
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
       a_usd(v.monto_neto, v.moneda, v.fecha_contrato)::dinero as n_monto,              -- R-06: el sheet va en USD
       nullif((select sum(a_usd(cd.monto, cd.moneda, cd.fecha)) from costo_directo cd where cd.venta_id = v.id and cd.tipo = 'proveedor'
                 and cd.anulado_en is null), 0) as o_proveedores,
       v.pct_igv as q_pct_igv,
       p.nombre as y_partner,
       v.pct_comision as z_pct_partner,
       e.nombre as ab_equipo,
       nullif((select sum(a_usd(cd.monto, cd.moneda, cd.fecha)) from costo_directo cd where cd.venta_id = v.id and cd.tipo = 'consumo_pauta'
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
create or replace view v_sheet_cuota as
select q.id as cuota_id,
       q.venta_id,
       ct.codigo || ' : ' || coalesce(case when cp.anulado_en is null and cp.serie_numero is not null
                                           then em.prefijo_sheet || cp.serie_numero end, '') as codigo_calculado,
       q.codigo_legacy,
       q.anulado_en is not null or ct.anulado as anulado,
       ct.codigo as b_contrato,
       q.concepto as c_concepto,
       a_usd(q.monto_neto, v.moneda, v.fecha_contrato)::dinero as d_monto,              -- R-06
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
create or replace view v_sheet_pago as
select pg.id as pago_id,
       pg.cuota_id,
       pg.anulado_en is not null as anulado,
       serial_sheet(pg.fecha) as b_fecha,
       pg.monto as c_monto,
       case when cb.moneda = 'USD' then 1                                       -- cuenta en USD
            when v.moneda = 'USD' then pg.tc                                     -- soles de una venta en USD
            else tc_de(v.fecha_contrato) end::numeric(10,6) as d_tc,                         -- soles de una venta en soles (R-06)
       cb.nombre as f_banco
from pago pg
join cuenta_bancaria cb on cb.id = pg.cuenta_id
join cuota q on q.id = pg.cuota_id
join venta v on v.id = q.venta_id;

create or replace function comparar_espejo() returns jsonb language plpgsql as $$
declare r jsonb := '{}';
begin
  with s as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n,
                    sum(a_usd(monto_neto, moneda, fecha_contrato)) m
             from public.venta where anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from carga.venta group by 1)
  select r || jsonb_build_object('ventas', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where s.n is distinct from h.n or abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;

  with s as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n,
                    sum(a_usd(q.monto_neto, v.moneda, v.fecha_contrato)) m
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
