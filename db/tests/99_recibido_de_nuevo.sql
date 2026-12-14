-- R-77: un comprobante recibido no se repite, salvo que el anterior esté anulado
do $$
declare pv uuid; d uuid; f boolean;
begin
  insert into proveedor (nombre, ruc) values ('Proveedor repetido', '20999888777') returning id into pv;
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, igv, descripcion, cuenta)
  values (2, pv, 'factura', 'F777-1', '2026-12-01', 'PEN', 100, 18, 'Internet', '94366') returning id into d;
  f := false;
  begin
    insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, igv, descripcion, cuenta)
    values (2, pv, 'factura', 'F777-1', '2026-12-01', 'PEN', 100, 18, 'Internet', '93331');
  exception when unique_violation then f := true; end;
  assert f, 'R-77 el mismo comprobante vigente no se registra dos veces';
  update documento_recibido set anulado_en = now(), anulado_motivo = 'cuenta equivocada' where id = d;  -- como lo hace la app
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, igv, descripcion, cuenta)
  values (2, pv, 'factura', 'F777-1', '2026-12-01', 'PEN', 100, 18, 'Internet', '93331');
  assert (select count(*) from documento_recibido where proveedor_id = pv) = 2, 'R-77 anulado, se registra de nuevo';
end $$;
