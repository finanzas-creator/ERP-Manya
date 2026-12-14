-- R-74/R-77/R-81: lo que se anula en el sistema se anula también en Xero (después de eliminar sus pagos)
do $$
declare q uuid; q2 uuid; c uuid; c2 uuid; xd bigint; x jsonb; pv uuid; d uuid;
begin
  select id into q from cuota where comprobante_id is null and anulado_en is null limit 1;
  select id into q2 from cuota where comprobante_id is null and anulado_en is null and id <> q limit 1;
  c := emitir_comprobante(p_empresa => 1::smallint, p_tipo => 'factura', p_serie_numero => 'E001-9901',
         p_fecha_emision => '2026-12-14', p_cuotas => array[q]);
  insert into xero_documento (comprobante_id, estado, xero_id, xero_numero, xero_estado)
  values (c, 'enviado', 'inv-anular', 'PRUEBA-E001-9901', 'AUTHORISED')
  on conflict (comprobante_id) do update set estado = 'enviado', xero_id = 'inv-anular', xero_estado = 'AUTHORISED'
  returning id into xd;
  insert into xero_pago (operacion, comprobante_id, estado) values (gen_random_uuid(), c, 'por_eliminar');

  -- se anula en el sistema: queda por anular en Xero, pero espera a que se eliminen sus pagos
  perform anular('comprobante', c, 'prueba R-74');
  assert (select estado from xero_documento where id = xd) = 'por_anular', 'R-74 lo anulado queda por anular en Xero';
  assert not exists (select 1 from jsonb_array_elements(xero_anulaciones_pendientes(10)) e where (e ->> 'documento')::bigint = xd),
    'R-74 espera a que se eliminen sus pagos';
  update xero_pago set estado = 'eliminado' where comprobante_id = c;
  select e into x from jsonb_array_elements(xero_anulaciones_pendientes(10)) e where (e ->> 'documento')::bigint = xd;
  assert x ->> 'xero_id' = 'inv-anular', format('R-74 se pide anular en Xero: %s', x);
  perform xero_anulacion_resultado(xd, true, 'VOIDED', null);
  assert (select estado = 'anulado' and xero_estado = 'VOIDED' from xero_documento where id = xd), 'R-74 queda anulado en Xero';

  -- si nunca llegó a Xero, solo se descarta
  c2 := emitir_comprobante(p_empresa => 1::smallint, p_tipo => 'factura', p_serie_numero => 'E001-9902',
          p_fecha_emision => '2026-12-14', p_cuotas => array[q2]);
  insert into xero_documento (comprobante_id) values (c2) on conflict (comprobante_id) do nothing;
  perform anular('comprobante', c2, 'prueba R-74');
  assert (select estado from xero_documento where comprobante_id = c2) = 'anulado', 'R-74 lo que no llegó a Xero se descarta';

  -- un comprobante recibido anulado: su bill también se anula en Xero (R-77)
  insert into proveedor (nombre, ruc) values ('Proveedor anular', '20999999990') returning id into pv;
  insert into documento_recibido (empresa_id, proveedor_id, tipo, serie_numero, fecha_emision, moneda, base, descripcion, cuenta)
  values (1, pv, 'factura', 'F001-9', '2026-12-01', 'PEN', 100, 'Prueba', '94366') returning id into d;
  insert into xero_documento (documento_recibido_id, estado, xero_id, xero_numero) values (d, 'enviado', 'bill-anular', 'PRUEBA-F001-9');
  update documento_recibido set anulado_en = now(), anulado_motivo = 'prueba R-77' where id = d;
  assert (select estado from xero_documento where documento_recibido_id = d) = 'por_anular', 'R-77 el bill anulado se anula en Xero';
end $$;
