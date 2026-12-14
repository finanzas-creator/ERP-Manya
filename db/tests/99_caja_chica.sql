-- R-31 caja chica: solo para pagos a proveedores y compras; no recibe cobros
do $$
declare caja smallint; q uuid; f boolean; pv uuid; d uuid;
begin
  insert into cuenta_bancaria (nombre, empresa_id, moneda, recibe_cobros)
  values ('Caja chica prueba', (select min(id) from empresa), 'PEN', false) returning id into caja;
  select id into q from cuota where anulado_en is null limit 1;
  f := false;
  begin insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-12-01', caja, 10, 3.5);
  exception when others then f := sqlerrm like 'R-31%'; end;
  assert f, 'R-31 un cobro no entra a la caja chica';
  -- sí paga a un proveedor
  insert into proveedor (nombre, ruc) values ('Bodega', '10999999991') returning id into pv;
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, descripcion, cuenta)
  values (1, pv, 'boleta', 'B001-1', '2026-12-01', 'PEN', 50, 'Agua', '94566') returning id into d;
  insert into pago_recibido (documento_id, fecha, cuenta_id, monto) values (d, '2026-12-01', caja, 50);
  assert (select pagado = 50 from v_documento_recibido where id = d), 'R-31 la caja chica paga proveedores';
end $$;
