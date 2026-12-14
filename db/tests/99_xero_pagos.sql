-- R-78 cobros y pagos → Xero, contra su banco; un cobro es una operación bancaria (R-43): un solo pago por factura
do $$
declare c uuid; q uuid; q2 uuid; cta smallint; p uuid; x jsonb; xp bigint; op uuid; n int;
begin
  -- una factura con dos cuotas (dos servicios)
  select q1.id, q1.comprobante_id into q, c from cuota q1 where q1.comprobante_id is not null and q1.anulado_en is null limit 1;
  select q3.id into q2 from cuota q3 join venta v3 on v3.id = q3.venta_id
  where q3.id <> q and q3.anulado_en is null and v3.moneda = (select v.moneda from venta v join cuota x on x.venta_id = v.id where x.id = q)
  limit 1;
  update cuota set comprobante_id = c where id = q2;
  select id into cta from cuenta_bancaria where moneda = 'USD' and not es_detraccion limit 1;
  insert into xero_documento (comprobante_id, estado, xero_id, xero_numero, xero_estado)
  values (c, 'enviado', 'inv-p', 'PRUEBA-1', 'DRAFT') on conflict (comprobante_id) do update set estado = 'enviado', xero_id = 'inv-p', xero_estado = 'DRAFT';
  insert into xero_banco (account_id, nombre, moneda, cuenta_id) values ('acc-usd', 'BCP - USD', 'USD', cta);

  -- un depósito repartido entre las dos cuotas es UNA operación: a Xero va un solo pago por el total
  op := gen_random_uuid();
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc, operacion) values
    (q, '2026-12-08', cta, 100, 1, op), (q2, '2026-12-08', cta, 60, 1, op);
  select count(*) into n from xero_pago where operacion = op;
  assert n = 1, format('R-78 una operación de dos cuotas es un solo pago en la cola (%s)', n);
  select id into xp from xero_pago where operacion = op;
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert (x -> 'payment' ->> 'Amount')::numeric = 160 and x -> 'payment' -> 'Invoice' ->> 'InvoiceID' = 'inv-p'
     and x -> 'payment' -> 'Account' ->> 'AccountID' = 'acc-usd' and x -> 'payment' ->> 'Reference' = 'ERP ' || op
     and x ->> 'motivo' is null and x ->> 'documento_estado' = 'DRAFT', format('R-78 payload por el total de la operación: %s', x);
  -- con N° de operación del banco, va primero en la referencia del pago
  update pago set numero_operacion = '778899' where operacion = op;
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert x -> 'payment' ->> 'Reference' = 'Op. 778899 · ERP ' || op, format('R-78 referencia con N° de operación: %s', x);
  -- la constancia del cobro se adjunta a su factura cuando el pago ya está en Xero; se puede subir después
  declare f boolean := false; begin
    begin perform adjuntar_constancia_cobro(op, 'x.pdf'); exception when others then f := sqlerrm like 'R-43%'; end;
    assert f, 'R-43 sin sesión no se sube la constancia';
  end;
  insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000a1', 'admin-xp@manya.pe', 'admin');
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1"}', true);
  assert adjuntar_constancia_cobro(op, 'cobros/op-778899.pdf') = 2, 'R-43 la constancia va a toda la operación';
  assert (select constancia from v_operacion_pago where operacion = op) = 'cobros/op-778899.pdf', 'R-43 la operación muestra su constancia';
  assert not exists (select 1 from jsonb_array_elements(xero_pago_adjuntos_pendientes(10)) e where (e ->> 'pago')::bigint = xp),
    'R-78 la constancia espera a que el cobro esté en Xero';
  update xero_documento set estado = 'enviado' where xero_id = 'inv-p';
  perform xero_pago_resultado(xp, 'enviado', 'pay-0', null);
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  select e into x from jsonb_array_elements(xero_pago_adjuntos_pendientes(10)) e where (e ->> 'pago')::bigint = xp;
  assert x ->> 'xero_id' = 'inv-p' and x ->> 'nombre' like 'Constancia_Op_778899_%', format('R-78 constancia del cobro a la factura: %s', x);
  perform xero_pago_adjunto_resultado(xp, 'cobros/op-778899.pdf', true, null);
  update xero_pago set estado = 'pendiente', xero_id = null where id = xp;   -- sigue la prueba como antes

  -- sin banco de Xero para su cuenta queda con el motivo
  update xero_banco set cuenta_id = null where account_id = 'acc-usd';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert x ->> 'motivo' like 'su cuenta bancaria no tiene banco%', 'R-78 sin banco de Xero no se envía';
  update xero_banco set cuenta_id = cta where account_id = 'acc-usd';

  -- enviado y luego se anula solo una parte: se elimina en Xero y vuelve a la cola por lo que queda
  perform xero_pago_resultado(xp, 'enviado', 'pay-1', null);
  update pago set anulado_en = now(), anulado_motivo = 'prueba R-78' where operacion = op and cuota_id = q2;
  assert (select estado from xero_pago where id = xp) = 'por_eliminar', 'R-78 el pago anulado se elimina en Xero';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert (x ->> 'eliminar')::boolean and x ->> 'xero_id' = 'pay-1', 'R-78 se pide eliminar el pago de Xero';
  perform xero_pago_resultado(xp, 'eliminado', null, null);
  assert (select estado from xero_pago where id = xp) = 'pendiente', 'R-78 lo que queda de la operación vuelve a la cola';
  select e into x from jsonb_array_elements(xero_pagos_pendientes(50)) e where (e ->> 'pago')::bigint = xp;
  assert (x -> 'payment' ->> 'Amount')::numeric = 100, format('R-78 se registra de nuevo por lo que queda: %s', x);

  -- anulada toda la operación sin haber llegado a Xero: solo se descarta
  op := gen_random_uuid();
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc, operacion) values (q, '2026-12-09', cta, 50, 1, op);
  update pago set anulado_en = now(), anulado_motivo = 'prueba R-78' where operacion = op;
  assert (select estado from xero_pago where operacion = op) = 'eliminado', 'R-78 lo que no llegó a Xero solo se descarta';

  -- mientras el sheet es la fuente no se encola nada
  update config set datos_desde_sheet = true;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-12-08', cta, 10, 1) returning operacion into op;
  assert not exists (select 1 from xero_pago where operacion = op), 'R-78 con el sheet como fuente no se envía a Xero';
  update config set datos_desde_sheet = false;
end $$;
