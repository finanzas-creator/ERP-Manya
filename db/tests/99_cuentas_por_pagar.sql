-- R-77 cuentas por pagar: comprobante recibido, aprobación del financista, pago y bill en Xero
insert into usuario (id, email, rol) values
  ('00000000-0000-0000-0000-0000000000a7', 'admin-cxp@manya.pe', 'admin'),
  ('00000000-0000-0000-0000-0000000000b7', 'teso-cxp@manya.pe', 'tesoreria');
select xero_guardar_conexion('t-cxp', 'Templates', '00000000-0000-0000-0000-0000000000a7', 'r-cxp', 'offline_access');
update xero_conexion set empresas = array[1::smallint, 2::smallint];
update empresa set prefijo_sheet = 'MM ' where id = 2;

do $$
declare pv uuid; d uuid; d2 uuid; f boolean; b jsonb; cpen smallint; cusd smallint;
begin
  insert into proveedor (nombre, ruc) values ('VL Contadores', '20123456789') returning id into pv;
  -- tesorería registra; el total es base + IGV − retención; nace por aprobar
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000b7"}', true);
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, fecha_vencimiento, moneda,
                                  base, igv, descripcion, cuenta, cuenta_sugerida)
  values (1, pv, 'factura', 'F001-77', '2026-12-01', '2026-12-15', 'PEN', 1000, 180, 'Honorarios contables noviembre',
          '94342', null) returning id into d;
  assert (select total = 1180 and estado = 'por_aprobar' from v_documento_recibido where id = d), 'R-77 total y estado inicial';

  -- solo el Administrador aprueba, y con el archivo del comprobante
  f := false; begin perform aprobar_documento_recibido(d); exception when others then f := sqlerrm like 'R-77%'; end;
  assert f, 'R-77 tesorería no aprueba';
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a7"}', true);
  f := false; begin perform aprobar_documento_recibido(d); exception when others then f := sqlerrm like 'R-77: falta%'; end;
  assert f, 'R-77 sin archivo no se aprueba';
  update documento_recibido set archivo = '1/F001-77.pdf' where id = d;
  perform aprobar_documento_recibido(d);
  perform set_config('manya.aprobando', '', true);   -- cada aprobación es su propia transacción
  assert (select estado = 'vencido' or estado = 'por_pagar' from v_documento_recibido where id = d), 'R-77 aprobado queda por pagar';
  f := false; begin update documento_recibido set base = 900 where id = d; exception when others then f := sqlerrm like 'R-77%'; end;
  assert f, 'R-77 lo aprobado no se cambia';
  f := false; begin update documento_recibido set aprobado_en = null where id = d; exception when others then f := sqlerrm like 'R-77%'; end;
  assert f, 'R-77 la aprobación no se toca a mano';

  -- al aprobarse se encola su bill para Xero, con su cuenta e IGV de compras
  b := xero_bills_pendientes(10) -> 0;
  assert b -> 'factura' ->> 'Type' = 'ACCPAY' and b -> 'factura' ->> 'InvoiceNumber' = 'PRUEBA-F001-77'
     and b -> 'factura' -> 'LineItems' -> 0 ->> 'AccountCode' = '94342'
     and b -> 'factura' -> 'LineItems' -> 0 ->> 'TaxType' = 'INPUT' and b ->> 'ruc' = '20123456789', format('R-77 bill: %s', b);

  -- la siguiente vez, la cuenta sugerida para el proveedor es la que se aprobó
  assert (select cuenta_sugerida from v_proveedor where id = pv) = '94342', 'R-77 cuenta sugerida = la última aprobada';

  -- recibo por honorarios de Manya Media: retención de 4ta como línea negativa y número con "MM "
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, retencion,
                                  descripcion, cuenta, cuenta_sugerida, archivo)
  values (2, pv, 'recibo_honorarios', 'E001-5', '2026-12-02', 'PEN', 2000, 160, 'Diseño', '95375', '94342', '2/E001-5.pdf')
  returning id into d2;
  assert (select total = 1840 and cambio_cuenta and numero = 'MM E001-5' from v_documento_recibido where id = d2),
    'R-77 RxH: total con retención, cambio de cuenta marcado, número con prefijo';
  perform aprobar_documento_recibido(d2);
  perform set_config('manya.aprobando', '', true);
  select x into b from jsonb_array_elements(xero_bills_pendientes(10)) x where x -> 'factura' ->> 'InvoiceNumber' = 'PRUEBA-MM E001-5';
  assert b -> 'factura' -> 'LineItems' -> 1 ->> 'AccountCode' = '40172'
     and (b -> 'factura' -> 'LineItems' -> 1 ->> 'UnitAmount')::numeric = -160, format('R-77 retención en Xero: %s', b);

  -- pago en otra moneda que el documento: se lleva a la moneda del documento con el TC
  select id into cpen from cuenta_bancaria where moneda = 'PEN' and not es_detraccion limit 1;
  select id into cusd from cuenta_bancaria where moneda = 'USD' limit 1;
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc) values (d, '2026-12-05', cpen, 590, 1);
  assert (select estado = 'pago_parcial' or estado = 'vencido' from v_documento_recibido where id = d), 'R-77 pago parcial';
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto, tc) values (d, '2026-12-06', cusd, 170, 3.47058824);
  assert (select estado = 'pagado' from v_documento_recibido where id = d), 'R-77 pagado (dólares convertidos a soles)';

  -- con pagos no se anula (R-14)
  f := false; begin update documento_recibido set anulado_en = now(), anulado_motivo = 'x' where id = d;
  exception when others then f := sqlerrm like 'R-14%'; end;
  assert f, 'R-14 un comprobante con pagos no se anula';

  -- adjuntos: el archivo del recibido va a Xero desde su carpeta
  update xero_documento set estado = 'enviado', xero_id = 'bill-1', xero_numero = 'PRUEBA-F001-77' where documento_recibido_id = d;
  select x into b from jsonb_array_elements(xero_adjuntos_pendientes(10)) x where x ->> 'xero_id' = 'bill-1';
  assert b ->> 'carpeta' = 'recibidos' and b ->> 'nombre' = 'PRUEBA-F001-77.pdf', format('R-77 adjunto del bill: %s', b);

  -- R-78: la constancia de un pago enviado se adjunta a su bill (Xero no admite adjuntos en el pago); una sola vez
  declare xp bigint; pr uuid;
  begin
    select id into pr from pago_recibido where documento_id = d and cuenta_id = cpen;
    update pago_recibido set constancia = '2/constancia-590.pdf', numero_operacion = '445566' where id = pr;
    select id into xp from xero_pago where pago_recibido_id = pr;
    assert not exists (select 1 from jsonb_array_elements(xero_pago_adjuntos_pendientes(10)) x where (x ->> 'pago')::bigint = xp),
      'R-78 la constancia espera a que el pago esté en Xero';
    perform xero_pago_resultado(xp, 'enviado', 'pay-9', null);
    select x into b from jsonb_array_elements(xero_pago_adjuntos_pendientes(10)) x where (x ->> 'pago')::bigint = xp;
    assert b ->> 'xero_id' = 'bill-1' and b ->> 'carpeta' = 'constancias' and b ->> 'nombre' = 'Constancia_Op_445566_PRUEBA-F001-77.pdf',
      format('R-78 constancia al bill: %s', b);
    perform xero_pago_adjunto_resultado(xp, '2/constancia-590.pdf', true, null);
    assert not exists (select 1 from jsonb_array_elements(xero_pago_adjuntos_pendientes(10)) x where (x ->> 'pago')::bigint = xp),
      'R-78 la constancia se adjunta una sola vez';
  end;
end $$;
