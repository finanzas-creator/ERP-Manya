-- R-90: notas de crédito a Xero, aplicadas a su factura, con el prefijo de la empresa
insert into xero_conexion (id, tenant_id, organizacion, token_secreto, empresas)
values (1, 't-r90', 'Org', gen_random_uuid(), (select array_agg(id) from empresa))
on conflict (id) do update set empresas = excluded.empresas;
update config set xero_modo_prueba = false;
update empresa set prefijo_sheet = 'MM ' where nombre = 'Manya Media';
do $$
declare q uuid; c uuid; n uuid; p jsonb;
begin
  update config set datos_desde_sheet = false;
  select id into q from cuota where comprobante_id is null and anulado_en is null and monto_neto > 50 limit 1;
  c := emitir_comprobante((select id from empresa where nombre = 'Manya Media'), 'factura', 'E001-7700', '2026-12-10', array[q]);
  perform xero_documento_resultado((select id from xero_documento where comprobante_id = c), true, 'inv-7700', 'MM E001-7700', 'AUTHORISED', null);
  n := emitir_nota_credito(c, 'E001-15', '2026-12-12', (select codigo from motivo_nota_credito where not anula limit 1), 10, 'descuento');
  assert exists (select 1 from xero_nota where nota_credito_id = n and estado = 'pendiente'), 'R-90 la nota se encola';
  select f into p from jsonb_array_elements(xero_notas_pendientes(100)) f
  where (f ->> 'nota')::bigint = (select id from xero_nota where nota_credito_id = n);
  assert p #>> '{credito,CreditNoteNumber}' = 'MM E001-15', format('R-90 número con MM: %s', p);
  assert p #>> '{credito,Reference}' = 'MM E001-7700', 'R-90 referencia a la factura';
  assert p ->> 'factura_xero_id' = 'inv-7700', 'R-90 se aplica a su factura';
  assert (p #>> '{credito,LineItems,0,UnitAmount}')::numeric = 10, 'R-90 neto de la nota';
  -- anular la nota en el sistema: se anula en Xero
  perform xero_nota_resultado((select id from xero_nota where nota_credito_id = n), true, 'cn-1', 'MM E001-15', true, null, null);
  perform anular('nota_credito', n, 'registro por error');
  assert (select estado from xero_nota where nota_credito_id = n) = 'por_anular', 'R-90 anulada en el sistema, se anula en Xero';
end $$;
