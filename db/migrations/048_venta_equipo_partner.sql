-- 048 · Toda venta nueva lleva equipo y partner comercial (R-40); el % de comisión puede ser 0.
-- Se exige al registrar una venta nueva con el sistema como fuente. Las renovaciones heredan los de su venta
-- y la carga desde el sheet trae la historia tal como viene (hay ventas antiguas sin ellos).
create or replace function registrar_venta(
  p_cliente uuid, p_servicio int, p_fecha_contrato date, p_monto_neto numeric,
  p_plantilla smallint,
  p_marca uuid default null, p_servicio_contratado uuid default null,
  p_fecha_fin date default null, p_periodo_servicio date default null, p_descripcion text default null,
  p_moneda moneda default 'USD', p_pct_igv numeric default null, p_equipo smallint default null,
  p_partner int default null, p_pct_comision numeric default 0, p_empresa smallint default null,
  p_modalidad modalidad default null
) returns uuid language plpgsql as $$
declare sc uuid := p_servicio_contratado; vid uuid;
begin
  -- R-40: con el sistema como fuente, toda venta nueva lleva equipo y partner (la comisión puede ser 0)
  if not (cfg()).datos_desde_sheet and (p_equipo is null or p_partner is null) then
    raise exception 'R-40: la venta necesita equipo y partner comercial (el %% de comisión puede ser 0)';
  end if;
  if sc is null then
    insert into servicio_contratado (cliente_id, marca_id, servicio_id)
    values (p_cliente, p_marca, p_servicio) returning id into sc;
  end if;
  insert into venta (servicio_contratado_id, empresa_id, fecha_contrato, fecha_fin, periodo_servicio, descripcion,
                     moneda, monto_neto, pct_igv, equipo_id, partner_id, pct_comision, modalidad)
  values (sc, p_empresa, p_fecha_contrato, p_fecha_fin, date_trunc('month', p_periodo_servicio)::date, p_descripcion,
          p_moneda, p_monto_neto, coalesce(p_pct_igv, igv_por_defecto(p_cliente)),
          p_equipo, p_partner, coalesce(p_pct_comision, 0),
          nullif(p_modalidad, (select modalidad from servicio where id = p_servicio)))   -- R-02
  returning id into vid;
  perform generar_cuotas(vid, p_plantilla);
  return vid;
end $$;
