-- R-74 PDF como adjunto en Xero · R-76 saldos de bancos de Xero
do $$
declare c uuid; d bigint; p jsonb;
begin
  select id into c from comprobante where anulado_en is null limit 1;
  insert into xero_documento (comprobante_id, estado, xero_id, xero_numero) values (c, 'enviado', 'inv-1', 'PRUEBA-E001-1')
  on conflict (comprobante_id) do update set estado = 'enviado', xero_id = 'inv-1', xero_numero = 'PRUEBA-E001-1'
  returning id into d;
  update comprobante set archivo_pdf = null where id = c;
  assert not exists (select 1 from jsonb_array_elements(xero_adjuntos_pendientes(100)) x where (x ->> 'documento')::bigint = d),
    'R-74 sin PDF no hay adjunto';
  update comprobante set archivo_pdf = 'empresa/E001-1/f.pdf' where id = c;
  select x into p from jsonb_array_elements(xero_adjuntos_pendientes(100)) x where (x ->> 'documento')::bigint = d;
  assert p ->> 'nombre' = 'PRUEBA-E001-1.pdf' and p ->> 'xero_id' = 'inv-1', format('R-74 PDF por adjuntar: %s', p);
  perform xero_adjunto_resultado(d, 'empresa/E001-1/f.pdf', true, null);
  assert not exists (select 1 from jsonb_array_elements(xero_adjuntos_pendientes(100)) x where (x ->> 'documento')::bigint = d),
    'R-74 un PDF se adjunta una vez';
  update comprobante set archivo_pdf = 'empresa/E001-1/g.pdf' where id = c;
  assert exists (select 1 from jsonb_array_elements(xero_adjuntos_pendientes(100)) x where (x ->> 'documento')::bigint = d),
    'R-74 un PDF nuevo se vuelve a adjuntar';

  -- bancos: lo que trae Xero no cambia la selección; solo se ven las cuentas elegidas
  insert into xero_banco (account_id, nombre, empresa_id, uso, mostrar) values ('b1', 'BCP - Soles', 1, 'operativo', true);
  perform xero_bancos_guardar('[{"account_id": "b1", "nombre": "BCP - Soles", "moneda": "PEN", "saldo": 3478},
                                {"account_id": "b2", "nombre": "Otro banco", "moneda": "USD", "saldo": 50}]', current_date);
  assert (select mostrar and uso = 'operativo' and saldo = 3478 from xero_banco where account_id = 'b1'), 'R-76 se conserva la selección';
  assert not (select mostrar from xero_banco where account_id = 'b2'), 'R-76 una cuenta nueva de Xero no se muestra sola';
  assert (select count(*) from v_banco_saldo) = 1 and (select disponible from v_banco_saldo),
    'R-76 solo las elegidas; operativo cuenta como disponible';
  assert abs((select saldo_usd from v_banco_saldo) - 3478 / tc_de(current_date)) < 0.01, 'R-76 saldo en USD con el TC del mes';
end $$;
