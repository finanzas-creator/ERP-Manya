-- R-79 plan de liquidez: quincenas del mes actual y los dos siguientes, saldo acumulado desde el disponible de hoy
do $$
declare n int; r record; acum numeric; firme numeric;
begin
  assert (select count(*) from v_liquidez_tramo_base) = 6, 'R-79 seis quincenas';
  assert (select bool_and(extract(day from desde) in (1, 16)) from v_liquidez_tramo_base), 'R-79 quincenas del 1 y del 16';
  select count(*) into n from v_liquidez;
  assert n between 5 and 6, 'R-79 desde la quincena de hoy';
  -- el saldo final de cada quincena = disponible de hoy + lo que entra − lo que sale, acumulado
  acum := (select saldo_inicial_hoy from v_liquidez limit 1); firme := acum;
  for r in select * from v_liquidez order by tramo loop
    acum := acum + r.entradas - r.salidas;
    firme := firme + r.entradas - r.entradas_estimadas - r.salidas;
    assert abs(r.saldo_final - acum) < 0.01 and abs(r.saldo_final_firme - firme) < 0.01, format('R-79 saldo acumulado tramo %s', r.tramo);
  end loop;
  -- lo atrasado cae en la quincena de hoy, nunca en una pasada
  assert not exists (select 1 from v_liquidez_movimiento where fecha < current_date), 'R-79 nada en el pasado';
end $$;
