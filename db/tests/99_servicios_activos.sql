-- R-81: un servicio cuyas ventas están todas anuladas no cuenta como servicio activo del cliente
do $$
declare cli uuid; sc uuid; v uuid; antes int;
begin
  select id into cli from cliente limit 1;
  select servicios_activos into antes from v_cliente where id = cli;
  insert into servicio_contratado (cliente_id, servicio_id) values (cli, (select id from servicio limit 1)) returning id into sc;
  insert into venta (servicio_contratado_id, fecha_contrato, moneda, monto_neto, pct_igv)
  values (sc, '2026-12-01', 'USD', 100, 0.18) returning id into v;
  assert (select servicios_activos from v_cliente where id = cli) = antes + 1, 'R-81 el servicio con venta vigente cuenta';
  perform anular('venta', v, 'prueba servicios activos');
  assert (select servicios_activos from v_cliente where id = cli) = antes, 'R-81 el servicio con su venta anulada no cuenta';
end $$;
