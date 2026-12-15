-- R-80: el Lector ve todo lo operativo, pero no registra, no edita ni anula
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000e4', 'lector@manya.pe', 'lector');
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e4"}', false);
do $$
declare n int;
begin
  assert (select count(*) from venta) > 0, 'R-80 el Lector lee ventas';
  assert (select count(*) from v_cuota) > 0, 'R-80 el Lector lee cuotas';
  assert (select count(*) from v_kpi_mes) > 0, 'R-80 el Lector lee KPIs';
  begin
    insert into cliente (razon_social) values ('No permitido');
    raise exception 'R-80 el Lector no debe crear clientes';
  exception when insufficient_privilege then null;
  end;
  update venta set descripcion = 'x' where true;
  get diagnostics n = row_count;
  assert n = 0, 'R-80 el Lector no edita ventas';
  assert (select count(*) from auditoria) = 0, 'R-80 el Lector no ve la bitácora';
end $$;
reset role;
