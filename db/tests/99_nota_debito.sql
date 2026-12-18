-- R-90: nota de débito: comprobante propio que factura un cargo adicional; se cobra y va a Xero como factura
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000ed', 'teso-nd@manya.pe', 'tesoreria');
insert into xero_conexion (id, tenant_id, organizacion, token_secreto, empresas)
values (1, 't-nd', 'Org', gen_random_uuid(), (select array_agg(id) from empresa))
on conflict (id) do update set empresas = excluded.empresas;
create temp table t_nd as select null::uuid c, null::uuid nd, null::uuid venta, null::numeric monto, null::numeric falta;
grant select, update on t_nd to authenticated;
do $$
declare q uuid; v_c uuid;
begin
  update config set datos_desde_sheet = false;
  select id into q from cuota where comprobante_id is null and anulado_en is null and monto_neto > 50 limit 1;
  v_c := emitir_comprobante(1::smallint, 'factura', 'E001-6600', '2026-12-10', array[q]);
  update t_nd set c = v_c, venta = (select venta_id from cuota where id = q), monto = (select monto_neto from venta where id = (select venta_id from cuota where id = q)),
    falta = (select falta_planificar from v_venta where id = (select venta_id from cuota where id = q));
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000ed","role":"authenticated"}', false);
do $$
declare t t_nd; v_nd uuid;
begin
  select * into t from t_nd;
  v_nd := emitir_nota_debito(t.c, 'E001-80', '2026-12-15', 'Intereses por mora', 25);
  assert (select tipo = 'nota_debito' and modifica_id = t.c and serie_numero = 'E001-80' from comprobante where id = v_nd), 'R-90 comprobante propio que modifica la factura';
  assert (select monto_neto from venta where id = t.venta) = t.monto + 25, 'R-90 el cargo se suma a la venta';
  assert exists (select 1 from cuota where comprobante_id = v_nd and concepto = 'Nota de débito: Intereses por mora' and monto_neto = 25), 'R-90 cuota del cargo';
  assert (select falta_planificar from v_venta where id = t.venta) = t.falta, 'R-90 el cargo no descuadra el plan';
  update t_nd set nd = v_nd;
end $$;
reset role;
do $$
declare t t_nd;
begin
  select * into t from t_nd;
  assert exists (select 1 from xero_documento where comprobante_id = t.nd), 'R-90 la nota de débito va a Xero como factura';
  assert exists (select 1 from v_facturacion where id = t.nd and saldo > 0), 'R-90 se cobra como cualquier factura';
end $$;
