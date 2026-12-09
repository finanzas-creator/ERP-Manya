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
  -- el límite cuenta solo lo pendiente: un documento ya adjuntado no tapa a los siguientes
  perform xero_adjunto_resultado(d, 'empresa/E001-1/g.pdf', true, null);
  insert into comprobante select * from jsonb_populate_record(null::comprobante,
    (select to_jsonb(x) from comprobante x where x.id = c) || jsonb_build_object('id', gen_random_uuid(), 'serie_numero', 'E001-99998'));
  insert into xero_documento (comprobante_id, estado, xero_id, xero_numero)
  select id, 'enviado', 'inv-2', 'PRUEBA-2' from comprobante where serie_numero = 'E001-99998';
  update comprobante set archivo_pdf = 'empresa/2/h.pdf' where id = (select comprobante_id from xero_documento where xero_id = 'inv-2');
  assert jsonb_array_length(xero_adjuntos_pendientes(1)) = 1, 'R-74 el siguiente PDF pendiente se ve aunque el primero ya esté adjunto';

  -- bancos: lo que trae Xero no cambia la selección; solo se ven las cuentas elegidas
  insert into xero_banco (account_id, nombre, empresa_id, uso, mostrar) values ('b1', 'BCP - Soles', 1, 'operativo', true);
  perform xero_bancos_guardar('[{"account_id": "b1", "nombre": "BCP - Soles", "moneda": "PEN", "saldo": 3478},
                                {"account_id": "b2", "nombre": "Otro banco", "moneda": "USD", "saldo": 50}]', current_date);
  assert (select mostrar and uso = 'operativo' and saldo_base = 3478 from xero_banco where account_id = 'b1'), 'R-76 se conserva la selección';
  assert not (select mostrar from xero_banco where account_id = 'b2'), 'R-76 una cuenta nueva de Xero no se muestra sola';
  assert (select count(*) from v_banco_saldo) = 1 and (select disponible from v_banco_saldo),
    'R-76 solo las elegidas; operativo cuenta como disponible';
  assert abs((select saldo_usd from v_banco_saldo) - 3478 / tc_de(current_date)) < 0.01, 'R-76 saldo en USD con el TC del mes';

  -- una cuenta en dólares: el informe de Xero la da en soles; su saldo sale de sus movimientos en dólares
  insert into xero_banco (account_id, nombre, empresa_id, uso, mostrar) values ('b3', 'BCP - USD', 1, 'operativo', true);
  perform xero_bancos_guardar('[{"account_id": "b3", "nombre": "BCP - USD", "moneda": "USD", "saldo": 198.15}]', current_date);
  assert (select saldo from v_xero_banco where account_id = 'b3') is null, 'R-76 sin movimientos no se muestra el monto en soles como dólares';
  assert xero_bancos_divisa() @> '[{"account_id": "b3"}]', 'R-76 la cuenta en dólares pide sus movimientos';
  perform xero_banco_movs_guardar('b3', '[{"origen": "pago", "xero_id": "p1", "fecha": "2026-12-01", "monto": 100, "vigente": true},
    {"origen": "transaccion", "xero_id": "t1", "fecha": "2026-12-02", "monto": -42.82, "vigente": true},
    {"origen": "pago", "xero_id": "p2", "fecha": "2026-12-03", "monto": 500, "vigente": false}]', now());
  assert (select saldo from v_xero_banco where account_id = 'b3') = 57.18, 'R-76 saldo en dólares = sus movimientos vigentes';
  perform xero_banco_movs_guardar('b3', '[{"origen": "transaccion", "xero_id": "t1", "fecha": "2026-12-02", "monto": -42.82, "vigente": false}]', now());
  assert (select saldo from v_xero_banco where account_id = 'b3') = 100, 'R-76 un movimiento anulado en Xero deja de contar';
  -- calibrar: la apertura que no viene en los movimientos (saldo de conversión) la fija el Administrador una vez
  update xero_banco set apertura = 57.18 - 100 where account_id = 'b3';
  assert (select saldo from v_xero_banco where account_id = 'b3') = 57.18, 'R-76 saldo = apertura + movimientos';
  assert (select tc_implicito from v_xero_banco_control where account_id = 'b3') = round(198.15 / 57.18, 4), 'R-76 TC implícito de control';
end $$;
