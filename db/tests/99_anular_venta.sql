-- R-14: una venta con cobros no se anula; primero se anulan sus pagos.
do $$
declare q uuid; v uuid; pid uuid;
begin
  select c.id, c.venta_id into q, v from cuota c where c.anulado_en is null and not exists (select 1 from pago p where p.cuota_id = c.id) limit 1;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-03-01', 1, 100, 1) returning id into pid;
  begin
    perform anular('venta', v, 'prueba');
    assert false, 'R-14 se anuló una venta con cobros';
  exception when raise_exception then
    assert sqlerrm like 'R-14%', sqlerrm;
  end;
  -- con sus pagos anulados sí se anula
  update pago set anulado_en = now(), anulado_motivo = 'prueba' where cuota_id in (select id from cuota where venta_id = v) and anulado_en is null;
  perform anular('venta', v, 'prueba');
  assert (select anulado_en is not null from venta where id = v), 'R-14 sin cobros se anula';
end $$;
