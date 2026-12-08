-- R-01: el código de venta es correlativo aunque la secuencia haya quedado atrás (p. ej. tras una carga).
select setval('venta_codigo_seq', 1);
do $$
declare cli uuid; sc uuid; c1 text; c2 text; maximo bigint;
begin
  select coalesce(max(substring(codigo from '^V-(\d+)$')::bigint), 0) into maximo from venta;
  insert into cliente (razon_social) values ('Cliente correlativo') returning id into cli;
  insert into servicio_contratado (cliente_id, servicio_id) values (cli, (select id from servicio limit 1)) returning id into sc;
  insert into venta (servicio_contratado_id, fecha_contrato, moneda, monto_neto, pct_igv) values (sc, '2026-12-01', 'USD', 100, 0.18) returning codigo into c1;
  insert into venta (servicio_contratado_id, fecha_contrato, moneda, monto_neto, pct_igv) values (sc, '2026-12-01', 'USD', 100, 0.18) returning codigo into c2;
  assert c1 = 'V-' || lpad((maximo + 1)::text, 6, '0'), format('R-01 sigue al mayor código: %s', c1);
  assert c2 = 'V-' || lpad((maximo + 2)::text, 6, '0'), format('R-01 correlativo: %s', c2);
end $$;
