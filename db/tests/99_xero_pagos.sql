-- R-78 cobros y pagos → Xero, contra su banco
do $$
declare c uuid; q uuid; cta smallint; p uuid; x jsonb; xp bigint;
begin
  select q2.id, q2.comprobante_id into q, c from cuota q2 where q2.comprobante_id is not null and q2.anulado_en is null limit 1;
  select id into cta from cuenta_bancaria where moneda = 'USD' and not es_detraccion limit 1;
  insert into xero_documento (comprobante_id, estado, xero_id, xero_numero, xero_estado)
  values (c, 'enviado', 'inv-p', 'PRUEBA-1', 'DRAFT') on conflict (comprobante_id) do update set estado = 'enviado', xero_id = 'inv-p', xero_estado = 'DRAFT';
  insert into xero_banco (account_id, nombre, moneda, cuenta_id) values ('acc-usd', 'BCP - USD', 'USD', cta);

  -- un cobro se encola; su payload va a la factura de Xero y al banco de Xero de su cuenta, en la moneda del documento
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-12-08', cta, 100, 1) returning id into p;
  select id into xp from xero_pago where pago_id = p;
  assert xp is not null, 'R-78 el cobro se encola';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert x -> 'payment' -> 'Invoice' ->> 'InvoiceID' = 'inv-p' and x -> 'payment' -> 'Account' ->> 'AccountID' = 'acc-usd'
     and x ->> 'motivo' is null and x ->> 'documento_estado' = 'DRAFT', format('R-78 payload: %s', x);

  -- sin banco de Xero para su cuenta queda con el motivo
  update xero_banco set cuenta_id = null where account_id = 'acc-usd';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert x ->> 'motivo' like 'su cuenta bancaria no tiene banco%', 'R-78 sin banco de Xero no se envía';
  update xero_banco set cuenta_id = cta where account_id = 'acc-usd';

  -- enviado y luego anulado en el sistema: se elimina en Xero; si nunca se envió, no hay nada que eliminar
  perform xero_pago_resultado(xp, 'enviado', 'pay-1', null);
  update pago set anulado_en = now(), anulado_motivo = 'prueba R-78' where id = p;
  assert (select estado from xero_pago where id = xp) = 'por_eliminar', 'R-78 el pago anulado se elimina en Xero';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert (x ->> 'eliminar')::boolean and x ->> 'xero_id' = 'pay-1', 'R-78 se pide eliminar el pago de Xero';
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-12-08', cta, 50, 1) returning id into p;
  update pago set anulado_en = now(), anulado_motivo = 'prueba R-78' where id = p;
  assert (select estado from xero_pago where pago_id = p) = 'eliminado', 'R-78 lo que no llegó a Xero solo se descarta';

  -- mientras el sheet es la fuente no se encola nada
  update config set datos_desde_sheet = true;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-12-08', cta, 10, 1) returning id into p;
  assert not exists (select 1 from xero_pago where pago_id = p), 'R-78 con el sheet como fuente no se envía a Xero';
  update config set datos_desde_sheet = false;
end $$;
