-- R-37: una deuda atrasada menor a config.moroso_minimo_usd no hace moroso al cliente
do $$
declare c uuid := '00000000-0000-0000-0000-0000000000c1'; deuda numeric; antes numeric;
begin
  select moroso_usd into deuda from v_morosidad where cliente_id = c;
  select moroso_minimo_usd into antes from config;
  assert deuda > 0 and (select moroso from v_morosidad where cliente_id = c), 'R-37 la prueba parte de un moroso';
  update config set moroso_minimo_usd = deuda + 0.01;
  assert not (select moroso from v_morosidad where cliente_id = c), 'R-37 deuda menor al mínimo: no es moroso';
  assert (select vencido_usd from v_morosidad where cliente_id = c) > 0, 'R-37 la deuda sigue en la cartera';
  update config set moroso_minimo_usd = deuda;
  assert (select moroso from v_morosidad where cliente_id = c), 'R-37 deuda igual al mínimo: es moroso';
  update config set moroso_minimo_usd = antes;
end $$;
