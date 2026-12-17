-- R-85: varias facturas de montos libres; la cuota se divide; nunca más que el contrato
insert into plantilla_pago (nombre) values ('100% R-85');
insert into plantilla_pago_item select id, 1, '100% al inicio', 1, 'inicio'::momento_cuota from plantilla_pago where nombre = '100% R-85';
do $$
declare v uuid; q uuid; q2 uuid; c uuid; fallo boolean;
begin
  update config set datos_desde_sheet = false;
  v := registrar_venta(p_cliente => (select id from cliente limit 1), p_servicio => (select min(id) from servicio),
         p_fecha_contrato => '2026-12-14', p_monto_neto => 3517, p_plantilla => (select id from plantilla_pago where nombre = '100% R-85'),
         p_equipo => 1::smallint, p_partner => 1, p_empresa => 1::smallint);
  select id into q from cuota where venta_id = v;

  -- más que la cuota: no
  fallo := false;
  begin
    perform emitir_comprobante_montos(1::smallint, 'factura', 'F001-851', '2026-12-16', array[q], array[4000]);
  exception when others then fallo := sqlerrm like 'R-85%';
  end;
  assert fallo, 'R-85 no se factura más que la cuota';
  assert (select count(*) from cuota where venta_id = v) = 1, 'R-85 si la emisión falla, la cuota no se divide';

  -- primera factura por 2000: la cuota se divide
  c := emitir_comprobante_montos(1::smallint, 'factura', 'F001-852', '2026-12-16', array[q], array[2000]);
  assert (select monto_neto from cuota where id = q) = 2000 and (select comprobante_id from cuota where id = q) = c, 'R-85 la parte facturada';
  select id into q2 from cuota where venta_id = v and id <> q;
  assert (select monto_neto from cuota where id = q2) = 1517 and (select comprobante_id from cuota where id = q2) is null,
    'R-85 el saldo queda por facturar';
  assert (select concepto from cuota where id = q2) = '100% al inicio (saldo)', 'R-85 concepto del saldo';
  assert (select estado_plan from v_venta where id = v) = 'cuadra', 'R-85 el plan sigue sumando el contrato';

  -- segunda por 1000, tercera por el resto: el concepto no se repite "(saldo) (saldo)"
  perform emitir_comprobante_montos(1::smallint, 'factura', 'F001-853', '2026-12-16', array[q2], array[1000]);
  assert (select count(*) from cuota where venta_id = v and concepto = '100% al inicio (saldo)' and comprobante_id is null) = 1,
    'R-85 nuevo saldo con el mismo concepto';
  perform emitir_comprobante_montos(1::smallint, 'factura', 'F001-854', '2026-12-16',
    array[(select id from cuota where venta_id = v and comprobante_id is null)], array[null::numeric]);
  assert (select sum(monto_neto) from cuota where venta_id = v and comprobante_id is not null) = 3517, 'R-85 tres facturas suman el contrato';

  -- plan sobre-planificado: lo facturado no puede superar el contrato
  insert into cuota (venta_id, orden, concepto, monto_neto) values (v, 9, 'Extra', 500);
  fallo := false;
  begin
    perform emitir_comprobante_montos(1::smallint, 'factura', 'F001-855', '2026-12-16',
      array[(select id from cuota where venta_id = v and concepto = 'Extra')], array[null::numeric]);
  exception when others then fallo := sqlerrm like 'R-85%supera%';
  end;
  assert fallo, 'R-85 nunca se factura más que el monto del contrato';
end $$;

-- R-24: al emitir se elige la razón social; obligatoria si el cliente tiene alguna; va a Xero como contacto
do $$
declare v uuid; q uuid; c uuid; cli uuid; rs uuid; fallo boolean := false;
begin
  insert into cliente (razon_social) values ('Grupo R-24') returning id into cli;
  insert into razon_social (cliente_id, tipo_documento, numero, nombre) values (cli, 'RUC', '20538211380', 'AUCALLAMA BEACH CLUB S.A.C.')
    returning id into rs;
  v := registrar_venta(p_cliente => cli, p_servicio => (select min(id) from servicio), p_fecha_contrato => '2026-12-14',
         p_monto_neto => 400, p_plantilla => (select id from plantilla_pago where nombre = '100% R-85'),
         p_equipo => 1::smallint, p_partner => 1, p_empresa => 1::smallint);
  select id into q from cuota where venta_id = v;
  begin
    perform emitir_comprobante_montos(1::smallint, 'factura', 'F001-861', '2026-12-16', array[q], array[null::numeric]);
  exception when others then fallo := sqlerrm like 'R-24%';
  end;
  assert fallo, 'R-24 sin razón social no se emite si el cliente tiene alguna';
  c := emitir_comprobante_montos(1::smallint, 'factura', 'F001-862', '2026-12-16', array[q], array[null::numeric], p_razon_social => rs);
  assert (select razon_social_id from comprobante where id = c) = rs, 'R-24 el comprobante guarda su razón social';
  assert (select cliente_ruc from v_facturacion where id = c) = '20538211380', 'R-24 el RUC es el de la razón social';
end $$;
