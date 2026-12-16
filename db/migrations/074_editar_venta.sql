-- 074 · Editar una venta (R-84).
-- Siempre: partner, % comisión, equipo, detalle, entrega/fin de ciclo y modalidad.
-- Sin comprobantes vigentes: monto, % IGV y moneda.
-- Sin comprobantes, pagos, costos ni renovaciones: cliente, marca, servicio y fecha de contrato. Esos datos arman el
-- código de la fila en el sheet, así que la corrección anula la venta (el espejo quita su fila) y registra la venta
-- corregida con las mismas cuotas (el espejo escribe la fila nueva): lo mismo que anular y volver a registrar.
-- La bitácora (R-82) y el espejo (R-72) actúan por los disparadores de venta y cuota.
create function editar_venta(
  p_venta uuid, p_equipo smallint, p_partner int, p_pct_comision numeric, p_descripcion text,
  p_fecha_fin date, p_modalidad modalidad, p_monto_neto numeric, p_pct_igv numeric, p_moneda moneda,
  p_cliente uuid default null, p_marca uuid default null, p_servicio int default null, p_fecha_contrato date default null
) returns uuid language plpgsql as $$
declare v venta; sc servicio_contratado; facturada boolean; cat modalidad; nueva uuid; desfase int;
        v_cliente uuid; v_servicio int; v_fecha date;
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then
    raise exception 'R-84: solo Administrador o Tesorería editan una venta';
  end if;
  select * into v from venta where id = p_venta and anulado_en is null for update;
  if v.id is null then raise exception 'R-84: la venta no existe o está anulada'; end if;
  select * into sc from servicio_contratado where id = v.servicio_contratado_id;
  -- R-40: lo que la venta ya tiene no se quita
  if (v.equipo_id is not null and p_equipo is null) or (v.partner_id is not null and p_partner is null) then
    raise exception 'R-40: no se puede quitar el equipo ni el partner de una venta';
  end if;
  if p_pct_comision is null or p_pct_comision < 0 or p_pct_comision > 1 then
    raise exception 'R-84: el %% de comisión va de 0 a 100';
  end if;
  if p_monto_neto is null or p_monto_neto < 0 then raise exception 'R-84: el monto neto no puede ser negativo'; end if;

  select exists (select 1 from cuota c join comprobante cp on cp.id = c.comprobante_id
                 where c.venta_id = p_venta and c.anulado_en is null and cp.anulado_en is null) into facturada;
  if facturada and (p_monto_neto is distinct from v.monto_neto or p_pct_igv is distinct from v.pct_igv
                    or p_moneda is distinct from v.moneda) then
    raise exception 'R-84: la venta ya tiene comprobantes; el monto, el IGV y la moneda no se cambian';
  end if;

  v_cliente := coalesce(p_cliente, sc.cliente_id);
  v_servicio := coalesce(p_servicio, sc.servicio_id);
  v_fecha := coalesce(p_fecha_contrato, v.fecha_contrato);

  -- R-02: la modalidad igual a la del catálogo se guarda como "la del catálogo"
  select modalidad into cat from servicio where id = v_servicio;

  -- 1) lo que se edita en la misma venta
  -- (cliente, marca, servicio y fecha se consideran solo si llegan: la pantalla los manda siempre los cuatro)
  if p_cliente is null or (v_cliente = sc.cliente_id and p_marca is not distinct from sc.marca_id
                           and v_servicio = sc.servicio_id and v_fecha = v.fecha_contrato) then
    update venta set equipo_id = p_equipo, partner_id = p_partner, pct_comision = p_pct_comision,
           descripcion = nullif(trim(p_descripcion), ''), fecha_fin = p_fecha_fin,
           modalidad = nullif(p_modalidad, cat), monto_neto = p_monto_neto, pct_igv = p_pct_igv, moneda = p_moneda
    where id = p_venta;
    return p_venta;
  end if;

  -- 2) corregir cliente, marca, servicio o fecha de contrato: solo en una venta sin movimientos
  if facturada then
    raise exception 'R-84: la venta ya tiene comprobantes; para cambiar cliente, marca, servicio o fecha, anula primero el comprobante';
  end if;
  if exists (select 1 from pago p join cuota c on c.id = p.cuota_id where c.venta_id = p_venta and p.anulado_en is null) then
    raise exception 'R-84: la venta ya tiene pagos; no se cambian cliente, marca, servicio ni fecha';
  end if;
  if exists (select 1 from costo_directo where venta_id = p_venta and anulado_en is null) then
    raise exception 'R-84: la venta tiene costos registrados; anúlalos antes de cambiar cliente, marca, servicio o fecha';
  end if;
  if exists (select 1 from venta where servicio_contratado_id = v.servicio_contratado_id and id <> p_venta and anulado_en is null) then
    raise exception 'R-84: la venta es parte de una renovación; no se cambian cliente, marca, servicio ni fecha';
  end if;
  if p_marca is not null and not exists (select 1 from marca where id = p_marca and cliente_id = v_cliente) then
    raise exception 'R-84: la marca no es de ese cliente';
  end if;

  desfase := v_fecha - v.fecha_contrato;
  insert into servicio_contratado (cliente_id, marca_id, servicio_id) values (v_cliente, p_marca, v_servicio)
  returning * into sc;
  insert into venta (servicio_contratado_id, empresa_id, fecha_contrato, fecha_fin, periodo_servicio, descripcion,
                     moneda, monto_neto, pct_igv, equipo_id, partner_id, pct_comision, modalidad)
  values (sc.id, v.empresa_id, v_fecha, p_fecha_fin, v.periodo_servicio, nullif(trim(p_descripcion), ''),
          p_moneda, p_monto_neto, p_pct_igv, p_equipo, p_partner, p_pct_comision, nullif(p_modalidad, cat))
  returning id into nueva;
  insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite)
  select nueva, orden, concepto, monto_neto, fecha_limite + desfase
  from cuota where venta_id = p_venta and anulado_en is null;
  perform anular('venta', p_venta,
    'R-84: corregida (cliente, marca, servicio o fecha); reemplazada por ' || (select codigo from venta where id = nueva));
  return nueva;
end $$;
grant execute on function editar_venta(uuid, smallint, int, numeric, text, date, modalidad, numeric, numeric, moneda,
                                       uuid, uuid, int, date) to authenticated;
