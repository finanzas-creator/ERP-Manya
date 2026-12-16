-- 072 · Toda venta nueva lleva su empresa (Templates o Manya Media), desde el 16/12/2026 (R-40, R-39).
-- Las ventas anteriores no se tocan ni se deduce nada. La renovación hereda la empresa o se elige al renovar.
-- Los comprobantes de una venta con empresa se emiten por esa misma empresa.

-- R-40: registrar_venta exige empresa, equipo y partner con el sistema como fuente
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
  if not (cfg()).datos_desde_sheet and p_empresa is null then
    raise exception 'R-40: la venta necesita su empresa (Templates o Manya Media)';
  end if;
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

-- R-40: la renovación hereda la empresa de su venta; si no tenía, se elige al renovar
drop function renovar_venta(uuid);
create function renovar_venta(p_venta uuid, p_empresa smallint default null) returns uuid language plpgsql as $$
declare v venta; meses int; nueva uuid; desfase int; emp smallint;
begin
  select * into v from venta where id = p_venta and anulado_en is null;
  if v.id is null then raise exception 'R-51: la venta no existe o está anulada'; end if;
  if v.fecha_fin is null then raise exception 'R-51: la venta no tiene fecha fin de ciclo'; end if;
  emp := coalesce(v.empresa_id, p_empresa);
  if emp is null and not (cfg()).datos_desde_sheet then
    raise exception 'R-40: elige la empresa de la renovación (la venta original no la tiene)';
  end if;
  meses := greatest(1, round(extract(epoch from age(v.fecha_fin, v.fecha_contrato)) / (30.4375 * 86400))::int);
  desfase := v.fecha_fin - v.fecha_contrato;
  insert into venta (servicio_contratado_id, empresa_id, fecha_contrato, fecha_fin, descripcion, moneda, monto_neto,
                     pct_igv, equipo_id, partner_id, pct_comision, modalidad)
  values (v.servicio_contratado_id, emp, v.fecha_fin, (v.fecha_fin + make_interval(months => meses))::date,
          v.descripcion, v.moneda, v.monto_neto, v.pct_igv, v.equipo_id, v.partner_id, v.pct_comision, v.modalidad)
  returning id into nueva;
  insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite)
  select nueva, orden, concepto, monto_neto, fecha_limite + desfase
  from cuota where venta_id = p_venta and anulado_en is null;
  return nueva;
end $$;
grant execute on function renovar_venta(uuid, smallint) to authenticated;

-- R-40: corregir la empresa de una venta (Administrador o Tesorería), si no tiene comprobantes vigentes de otra
create function cambiar_empresa_venta(p_venta uuid, p_empresa smallint) returns void
language plpgsql as $$
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then
    raise exception 'R-40: solo Administrador o Tesorería cambian la empresa de una venta';
  end if;
  if p_empresa is null then raise exception 'R-40: elige la empresa'; end if;
  if exists (select 1 from cuota c join comprobante cp on cp.id = c.comprobante_id
             where c.venta_id = p_venta and c.anulado_en is null and cp.anulado_en is null and cp.empresa_id <> p_empresa) then
    raise exception 'R-40: la venta ya tiene comprobantes vigentes de la otra empresa';
  end if;
  update venta set empresa_id = p_empresa where id = p_venta and anulado_en is null;
  if not found then raise exception 'R-40: la venta no existe o está anulada'; end if;
end $$;
grant execute on function cambiar_empresa_venta(uuid, smallint) to authenticated;

-- R-40: una cuota de una venta con empresa solo se factura con un comprobante de esa empresa
create function cuota_empresa_de_su_venta() returns trigger language plpgsql as $$
declare ev smallint; ec smallint;
begin
  if new.comprobante_id is null then return new; end if;
  select empresa_id into ev from venta where id = new.venta_id;
  select empresa_id into ec from comprobante where id = new.comprobante_id;
  if ev is not null and ec is distinct from ev then
    raise exception 'R-40: la venta es de otra empresa; emite el comprobante con la empresa de la venta';
  end if;
  return new;
end $$;
create trigger cuota_empresa_de_su_venta before insert or update of comprobante_id on cuota
  for each row execute function cuota_empresa_de_su_venta();
