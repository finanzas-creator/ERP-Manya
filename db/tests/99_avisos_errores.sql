-- R-88: avisos y bloqueos contra errores humanos
do $$
declare q record; a text[]; fallo boolean := false; v record;
begin
  select c.id, c.saldo, c.moneda into q from v_cuota c where c.saldo > 10 and c.moneda = 'USD' limit 1;
  -- fecha futura: bloquea
  begin
    insert into pago (cuota_id, fecha, cuenta_id, monto, tc)
    values (q.id, (now() at time zone 'America/Lima')::date + 2, (select id from cuenta_bancaria where moneda = 'USD' limit 1), 1, 1);
  exception when others then fallo := sqlerrm like 'R-88%futura%';
  end;
  assert fallo, 'R-88 cobro con fecha futura se bloquea';
  -- más que el saldo y fecha antigua
  a := avisos_cobro('cuota', q.id, (now() at time zone 'America/Lima')::date - 90, q.saldo + 100,
                    (select id from cuenta_bancaria where moneda = 'USD' limit 1), 1, null);
  assert exists (select 1 from unnest(a) t where t like '%mayor que el saldo%'), format('R-88 sobrepago: %s', a);
  assert exists (select 1 from unnest(a) t where t like '%más de 60 días%'), 'R-88 fecha antigua';
  -- operación repetida
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc, numero_operacion)
  values (q.id, '2026-12-01', (select id from cuenta_bancaria where moneda = 'USD' limit 1), 1, 1, 'OP-R88');
  a := avisos_cobro('cuota', q.id, '2026-12-02', 1, (select id from cuenta_bancaria where moneda = 'USD' limit 1), 1, ' op-r88 ');
  assert exists (select 1 from unnest(a) t where t like '%operación op-r88%'), format('R-88 operación repetida: %s', a);
  -- venta duplicada
  select v2.cliente_id, v2.servicio_id, v2.fecha_contrato, v2.monto_neto, v2.moneda into v from v_venta v2 limit 1;
  a := avisos_venta(v.cliente_id, v.servicio_id, v.fecha_contrato + 2, v.monto_neto, v.moneda);
  assert exists (select 1 from unnest(a) t where t like 'Posible duplicado%'), format('R-88 venta duplicada: %s', a);
  -- planilla: mismo tipo avisa; otro tipo no
  insert into persona (nombre) values ('Persona R-88');
  insert into planilla (periodo, persona_id, tipo_recibo, costo_total) values ('2026-12-01', (select id from persona where nombre = 'Persona R-88'), 'Planilla', 1000);
  assert array_length(avisos_planilla('2026-12-01', (select id from persona where nombre = 'Persona R-88'), 'planilla'), 1) = 1, 'R-88 misma persona, mismo recibo';
  assert coalesce(array_length(avisos_planilla('2026-12-01', (select id from persona where nombre = 'Persona R-88'), 'RH'), 1), 0) = 0, 'R-88 planilla + RH es válido';
end $$;
