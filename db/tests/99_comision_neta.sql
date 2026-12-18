-- R-41: la comisión se calcula sobre el neto menos el costo de terceros (proporcional a cada cuota)
do $$
declare v uuid; antes numeric; despues numeric; neto numeric;
begin
  select cc.venta_id into v from v_comision_cuota cc group by cc.venta_id having count(*) >= 1 limit 1;
  select sum(comision_usd), sum(base_usd) into antes, neto from v_comision_cuota where venta_id = v;
  assert antes > 0, 'R-41 hay comisión de prueba';
  -- costo de terceros por la mitad del neto de la venta (en USD)
  insert into costo_directo (venta_id, tipo, fecha, moneda, monto, descripcion)
  select v, 'proveedor', vb.fecha_contrato, 'USD', vb.monto_neto_usd / 2, 'tercero R-41' from v_venta_base vb where vb.id = v;
  select sum(comision_usd) into despues from v_comision_cuota where venta_id = v;
  assert abs(despues - antes / 2) < 0.02, format('R-41 la comisión baja a la mitad: antes %s, después %s', antes, despues);
  -- un costo mayor que la venta no deja base negativa
  insert into costo_directo (venta_id, tipo, fecha, moneda, monto, descripcion)
  select v, 'proveedor', vb.fecha_contrato, 'USD', vb.monto_neto_usd * 2, 'tercero R-41 b' from v_venta_base vb where vb.id = v;
  assert (select min(base_usd) from v_comision_cuota where venta_id = v) = 0, 'R-41 base nunca negativa';
end $$;

-- R-41: la pauta de clientes (naturaleza terceros) no comisiona aunque su venta tenga % de partner
do $$
declare v uuid;
begin
  v := '00000000-0000-0000-0000-0000000000a3';   -- pauta del fixture
  update venta set partner_id = 1, pct_comision = 0.05 where id = v;
  insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite) values (v, 1, 'Pauta', 500, '2026-01-20');
  assert exists (select 1 from v_venta_base where id = v and naturaleza = 'terceros'), 'R-41 la venta es pauta';
  assert not exists (select 1 from v_comision_cuota where venta_id = v), 'R-41 la pauta no comisiona';
end $$;

-- R-41: una cuota cerrada con nota de crédito registrada como cobro (cuenta de notas de crédito) no comisiona
do $$
declare v_cuenta smallint;
begin
  assert exists (select 1 from v_comision_cuota where cuota_id = '00000000-0000-0000-0000-0000000000b1'), 'R-41 la cuota comisiona';
  insert into cuenta_bancaria (nombre, empresa_id, moneda, es_nota_credito) values ('Notas de crédito prueba', 1, 'USD', true)
  returning id into v_cuenta;
  insert into pago (cuota_id, cuenta_id, fecha, monto, tc) values ('00000000-0000-0000-0000-0000000000b1', v_cuenta, '2026-01-25', 100, 1);
  assert not exists (select 1 from v_comision_cuota where cuota_id = '00000000-0000-0000-0000-0000000000b1'),
    'R-41 lo cerrado con nota de crédito no comisiona';
end $$;
