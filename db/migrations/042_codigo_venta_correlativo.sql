-- R-01: el código de una venta es correlativo y nunca se repite. La carga desde el sheet deja la secuencia
-- en el número de ventas (no en el mayor código), y la primera venta registrada en el sistema chocaba con
-- una existente. Si el número que toca ya existe, se salta al mayor código + 1.
create function proximo_codigo_venta() returns text language plpgsql as $$
declare n bigint := nextval('venta_codigo_seq');
begin
  if exists (select 1 from venta where codigo = 'V-' || lpad(n::text, 6, '0')) then
    n := coalesce((select max(substring(codigo from '^V-(\d+)$')::bigint) from venta), 0) + 1;
    perform setval('venta_codigo_seq', n);
  end if;
  return 'V-' || lpad(n::text, 6, '0');
end $$;
alter table venta alter column codigo set default proximo_codigo_venta();
