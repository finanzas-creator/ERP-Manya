-- R-40: con el sistema como fuente, toda venta nueva lleva equipo y partner (comisión puede ser 0)
insert into plantilla_pago (nombre) values ('100% R-40');
insert into plantilla_pago_item select id, 1, '100% al inicio', 1, 'inicio'::momento_cuota from plantilla_pago where nombre = '100% R-40';
do $$
declare cli uuid; srv int; pl smallint; eq smallint; pa int; v uuid; fallo boolean := false;
begin
  update config set datos_desde_sheet = false;
  select id into cli from cliente limit 1;
  select id into srv from servicio limit 1;
  select id into pl from plantilla_pago where nombre = '100% R-40';
  select id into eq from equipo limit 1;
  select id into pa from persona limit 1;
  begin
    perform registrar_venta(cli, srv, '2026-12-01', 100, pl);
  exception when others then fallo := sqlerrm like 'R-40%';
  end;
  assert fallo, 'R-40 una venta sin equipo ni partner se rechaza';
  v := registrar_venta(cli, srv, '2026-12-01', 100, pl, p_equipo := eq, p_partner := pa, p_pct_comision := 0, p_empresa := 1::smallint);
  assert exists (select 1 from venta where id = v and pct_comision = 0), 'R-40 con equipo y partner y comisión 0 se registra';
end $$;
