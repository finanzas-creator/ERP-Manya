-- R-77 detalle y detracción de un comprobante recibido: líneas tal como están impresas, IGV repartido en el bill de
-- Xero sumando exacto el impreso, y el pago en dos partes (proveedor y detracción).
insert into usuario (id, email, rol) values
  ('00000000-0000-0000-0000-0000000000a8', 'admin-det@manya.pe', 'admin');
select xero_guardar_conexion('t-det', 'Templates', '00000000-0000-0000-0000-0000000000a8', 'r-det', 'offline_access');
update xero_conexion set empresas = array[1::smallint, 2::smallint];
update empresa set prefijo_sheet = 'MM ' where id = 2;

do $$
declare pv uuid; d uuid; d2 uuid; f boolean; b jsonb; li jsonb; cpen smallint; cusd smallint; suma numeric;
begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a8"}', true);
  insert into proveedor (nombre, ruc) values ('Yuca EIRL', '20601009171') returning id into pv;

  -- factura en dólares con 3 líneas impresas con IGV incluido y detracción impresa
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, fecha_vencimiento, moneda,
                                  base, igv, detraccion, precios_con_igv, descripcion, cuenta, archivo)
  values (2, pv, 'factura', 'F777-1', '2026-12-01', '2026-12-16', 'USD', 100.00, 18.00, 14.16, true,
          'Google Workspace noviembre', '94366', '2/F777-1.pdf') returning id into d;
  insert into documento_recibido_linea (documento_id, orden, descripcion, cantidad, importe) values
    (d, 1, 'Usuarios Business Starter', 34, 67.40), (d, 2, 'Usuarios Business Starter', 31, 30.00),
    (d, 3, 'Usuarios Business Standard', 1, 20.50);

  -- las líneas deben sumar el total impreso (aquí con IGV): 117.90 ≠ 118.00, no se aprueba
  f := false; begin perform aprobar_documento_recibido(d); exception when others then f := sqlerrm like 'R-77: las líneas suman%'; end;
  assert f, 'R-77 líneas que no suman no se aprueban';
  update documento_recibido_linea set importe = 20.60 where documento_id = d and orden = 3;
  perform aprobar_documento_recibido(d);
  perform set_config('manya.aprobando', '', true);

  -- aprobado: el detalle no cambia
  f := false; begin update documento_recibido_linea set importe = 1 where documento_id = d and orden = 1;
  exception when others then f := sqlerrm like 'R-77%'; end;
  assert f, 'R-77 el detalle aprobado no cambia';
  f := false; begin update documento_recibido set detraccion = 0 where id = d; exception when others then f := sqlerrm like 'R-77%'; end;
  assert f, 'R-77 la detracción aprobada no cambia';

  -- bill: una línea por línea impresa, con IGV incluido, cantidad en la descripción, IGV que suma exacto el impreso
  select x into b from jsonb_array_elements(xero_bills_pendientes(10)) x where x -> 'factura' ->> 'InvoiceNumber' = 'PRUEBA-MM F777-1';
  assert b -> 'factura' ->> 'LineAmountTypes' = 'Inclusive' and jsonb_array_length(b -> 'factura' -> 'LineItems') = 3,
    format('R-77 bill con su detalle: %s', b);
  li := b -> 'factura' -> 'LineItems';
  assert li -> 0 ->> 'Description' = '34 × Usuarios Business Starter' and (li -> 0 ->> 'UnitAmount')::numeric = 67.40
     and li -> 2 ->> 'Description' = 'Usuarios Business Standard', format('R-77 líneas: %s', li);
  select sum((x ->> 'TaxAmount')::numeric) into suma from jsonb_array_elements(li) x;
  assert suma = 18.00, format('R-77 el IGV de las líneas suma el impreso: %s', suma);

  -- sin detalle registrado: una sola línea sin IGV incluido, como antes
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, igv,
                                  detraccion, descripcion, cuenta, archivo)
  values (2, pv, 'factura', 'E001-704', '2026-11-25', 'PEN', 2000, 360, 283, 'Servicio contable octubre', '94342', '2/E.pdf')
  returning id into d2;
  perform aprobar_documento_recibido(d2);
  perform set_config('manya.aprobando', '', true);
  select x into b from jsonb_array_elements(xero_bills_pendientes(10)) x where x -> 'factura' ->> 'InvoiceNumber' = 'PRUEBA-MM E001-704';
  assert b -> 'factura' ->> 'LineAmountTypes' = 'Exclusive' and jsonb_array_length(b -> 'factura' -> 'LineItems') = 1
     and (b -> 'factura' -> 'LineItems' -> 0 ->> 'UnitAmount')::numeric = 2000, format('R-77 bill sin detalle: %s', b);

  -- pago en dos partes: lo neto al proveedor y la detracción (marcada) a su cuenta del BN
  assert (select neto_proveedor = 2077 and falta_proveedor = 2077 and falta_detraccion = 283 from v_documento_recibido where id = d2),
    'R-77 neto al proveedor y detracción por pagar';
  select id into cpen from cuenta_bancaria where moneda = 'PEN' and not es_detraccion limit 1;
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc) values (d2, '2026-12-05', cpen, 2077, 1);
  assert (select falta_proveedor = 0 and falta_detraccion = 283 and saldo = 283 from v_documento_recibido where id = d2),
    'R-77 pagado el proveedor, falta la detracción';
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc, es_detraccion) values (d2, '2026-12-05', cpen, 283, 1, true);
  assert (select estado = 'pagado' and falta_detraccion = 0 and pagado_detraccion = 283 from v_documento_recibido where id = d2),
    'R-77 con la detracción depositada queda pagado';

  -- R-77: pagado el 100% al proveedor (sin separar la detracción): la detracción la deposita él (autodetracción)
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, igv,
                                  detraccion, descripcion, cuenta, archivo)
  values (2, pv, 'factura', 'E001-705', '2026-11-25', 'PEN', 2000, 360, 283, 'Servicio contable noviembre', '94342', '2/E5.pdf')
  returning id into d2;
  perform aprobar_documento_recibido(d2);
  perform set_config('manya.aprobando', '', true);
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc) values (d2, '2026-12-05', cpen, 2200, 1);
  assert (select falta_proveedor = 0 and detraccion_por_proveedor = 123 and falta_detraccion = 160 from v_documento_recibido where id = d2),
    'R-77 lo pagado de más al proveedor cubre parte de la detracción';
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc) values (d2, '2026-12-06', cpen, 160, 1);
  assert (select estado = 'pagado' and detraccion_por_proveedor = 283 and falta_detraccion = 0 from v_documento_recibido where id = d2),
    'R-77 pagado el 100% al proveedor: la detracción no falta, la deposita él';

  -- detracción de un documento en dólares pagada en soles: se lleva a dólares con su TC
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc, es_detraccion) values (d, '2026-12-16', cpen, 49, 3.4605, true);
  assert (select abs(pagado_detraccion - 49 / 3.4605) < 0.0001 and falta_proveedor = 118 - 14.16 from v_documento_recibido where id = d),
    'R-77 detracción en soles de un documento en dólares';
end $$;
