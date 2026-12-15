-- R-72 espejo en segundos: el plan de escritura lo arma la base (filas nuevas al final, lo anulado se elimina, columnas, versión de la cola)
do $$
declare v uuid; v2 uuid; plan jsonb; a jsonb; filas jsonb; res jsonb; arr jsonb;
begin
  -- celdas y comparación de lo escrito con lo leído
  assert sheet_igual('"BCP: SOLES"', '"BCP: Soles"') and sheet_igual('750', '"750"') and sheet_igual('null', '""')
     and sheet_igual('false', 'false') and sheet_igual('"=D3*18%"', '5') and not sheet_igual('750', '751')
     and not sheet_igual('"No se renueva"', 'null'), 'R-72 comparación de celdas';
  assert sheet_celda('"=D3*18%"') = '{"userEnteredValue": {"formulaValue": "=D3*18%"}}'
     and sheet_celda('0.18') = '{"userEnteredValue": {"numberValue": 0.18}}' and sheet_celda('null') = '{}'
     and sheet_letra(28) = 'AC' and sheet_indice('AC') = 28 and sheet_indice('H') = 7, 'R-72 celdas y letras';

  -- un solo escritor a la vez
  assert sheet_tomar_turno() and not sheet_tomar_turno(), 'R-72 un solo escritor a la vez';
  perform sheet_soltar_turno();
  assert sheet_tomar_turno(), 'R-72 el turno se suelta';
  perform sheet_soltar_turno();

  update config set datos_desde_sheet = false;
  delete from fila_sheet; delete from sheet_destino; delete from sheet_pendiente;
  insert into sheet_destino values ('Contratos', 'hoja-x', 11, 2, 2), ('Plan de facturacion', 'hoja-x', 12, 2, 2),
                                   ('Pagos de facturas', 'hoja-x', 13, 2, 2);
  assert sheet_planear() is null, 'R-72 nada pendiente';

  select id into v from venta where anulado_en is null order by codigo limit 1;
  update venta set descripcion = 'detalle uno' where id = v;
  plan := sheet_planear();
  assert jsonb_array_length(plan -> 'asignaciones') = 1, format('R-72 una venta pendiente: %s', plan -> 'asignaciones');
  a := plan -> 'asignaciones' -> 0;
  assert (a ->> 'nueva')::boolean and (a ->> 'fila')::int = 3 and a -> 'esperado' ->> 'H' = 'detalle uno'
     and a -> 'esperado' ? 'C', format('R-72 una venta nueva va a la fila siguiente con todas sus columnas: %s', a);
  assert plan -> 'requests' -> 0 -> 'copyPaste' ->> 'pasteType' = 'PASTE_FORMAT', 'R-72 la fila nueva toma el formato de la fila modelo';
  assert plan -> 'requests' -> 1 -> 'copyPaste' ->> 'pasteType' = 'PASTE_DATA_VALIDATION', 'R-72 y su validación (casillas, listas)';
  assert exists (select 1 from jsonb_array_elements(plan -> 'requests') x where x -> 'copyPaste' ->> 'pasteType' = 'PASTE_FORMULA'),
    'R-72 la fila nueva copia las fórmulas por fila';
  assert plan -> 'rangos' = '["''Contratos''!A3:AC3"]', format('R-72 rango a releer: %s', plan -> 'rangos');

  -- si la venta cambia mientras se escribe, sigue en la cola (sale solo la versión escrita)
  update venta set descripcion = 'detalle dos' where id = v;
  assert sheet_confirmar(plan) = 1, 'R-72 confirmar';
  perform set_config('manya.escritor_sheet', '', true);
  assert exists (select 1 from fila_sheet where tabla = 'venta' and registro_id = v and fila = 3)
     and (select ultima_fila from sheet_destino where hoja = 'Contratos') = 3, 'R-72 la fila queda registrada';
  assert exists (select 1 from sheet_pendiente where tabla = 'venta' and registro_id = v),
    'R-72 un cambio a mitad de la escritura no se pierde';

  -- en una fila existente no se reescriben el ID ni los nombres
  plan := sheet_planear();
  a := plan -> 'asignaciones' -> 0;
  assert not (a ->> 'nueva')::boolean and (a ->> 'fila')::int = 3 and a -> 'esperado' ->> 'H' = 'detalle dos'
     and not a -> 'esperado' ? 'C' and not a -> 'esperado' ? 'D', format('R-72 fila existente: %s', a);

  -- verificar releyendo: igual → ok; una celda distinta → error con el detalle
  select jsonb_agg(coalesce(a -> 'esperado' -> sheet_letra(i), 'null') order by i) into arr from generate_series(0, 28) i;
  filas := jsonb_build_object('Contratos!3', arr);
  res := sheet_verificar(plan, filas);
  assert (res ->> 'ok')::boolean, format('R-72 verificación ok: %s', res);
  res := sheet_verificar(plan, jsonb_build_object('Contratos!3', jsonb_set(arr, '{7}', '"otro"')));
  assert not (res ->> 'ok')::boolean and jsonb_array_length(res -> 'errores') = 1, format('R-72 detecta la diferencia: %s', res);
  perform sheet_confirmar(plan);
  perform set_config('manya.escritor_sheet', '', true);   -- cada confirmación es su propia transacción
  assert not exists (select 1 from sheet_pendiente), 'R-72 la cola queda vacía';

  -- lo nuevo va siempre después del último registro
  select id into v2 from venta where anulado_en is null and id <> v order by codigo limit 1;
  update venta set descripcion = 'otra venta' where id = v2;
  plan := sheet_planear();
  assert (plan -> 'asignaciones' -> 0 ->> 'fila')::int = 4 and (plan -> 'asignaciones' -> 0 ->> 'nueva')::boolean,
    format('R-72 lo nuevo va después del último: %s', plan);
  perform sheet_confirmar(plan);
  perform set_config('manya.escritor_sheet', '', true);

  -- lo anulado se elimina de su pestaña (al final del lote) y los de abajo suben: no quedan huecos
  update pago set anulado_en = now(), anulado_motivo = 'prueba 047'
  where cuota_id in (select id from cuota where venta_id = v) and anulado_en is null;
  perform anular('venta', v, 'prueba 047');
  plan := sheet_planear(100);
  select x into a from jsonb_array_elements(plan -> 'asignaciones') x where x ->> 'tabla' = 'venta';
  assert (a ->> 'anulado')::boolean and (a ->> 'fila')::int = 3 and a ->> 'antes' = (select codigo_legacy from venta where id = v),
    format('R-72 lo anulado sale con su fila y el ID que debe tener antes de borrarla: %s', a);
  assert (select r -> 'deleteDimension' -> 'range' from jsonb_array_elements(plan -> 'requests') r
          where r ? 'deleteDimension') = '{"sheetId": 11, "dimension": "ROWS", "startIndex": 2, "endIndex": 3}'::jsonb
     and plan -> 'requests' -> -1 ? 'deleteDimension', format('R-72 su fila se elimina al final del lote: %s', plan -> 'requests');
  assert jsonb_array_length(plan -> 'sin_cambio') > 0, 'R-72 lo que nunca llegó al sheet no se escribe';
  assert (plan -> 'ultima' ->> 'Contratos')::int = 3, 'R-72 la última fila baja';
  perform sheet_confirmar(plan);
  perform set_config('manya.escritor_sheet', '', true);   -- cada confirmación es su propia transacción
  assert not exists (select 1 from fila_sheet where registro_id = v) and not exists (select 1 from sheet_pendiente)
     and (select fila from fila_sheet where tabla = 'venta' and registro_id = v2) = 3
     and (select ultima_fila from sheet_destino where hoja = 'Contratos') = 3, 'R-72 los de abajo suben una fila';
  update venta set descripcion = 'otra más' where id = (select id from venta where anulado_en is null and id not in (v, v2) order by codigo limit 1);
  plan := sheet_planear();
  assert (plan -> 'asignaciones' -> 0 ->> 'fila')::int = 4, format('R-72 el siguiente nuevo va después del último: %s', plan);
  delete from sheet_pendiente;

  -- el plan de facturación del sheet lleva lo facturado: una cuota sin factura no ocupa fila…
  delete from sheet_pendiente;
  select q.id into v from cuota q join venta x on x.id = q.venta_id
  where q.comprobante_id is null and q.anulado_en is null and x.anulado_en is null limit 1;
  assert v is not null, 'fixture: hace falta una cuota sin factura';
  perform sheet_encolar('cuota', v);
  plan := sheet_planear();
  assert jsonb_array_length(plan -> 'asignaciones') = 0 and plan -> 'sin_cambio' -> 0 ->> 'id' = v::text,
    format('R-72 una cuota sin factura no se escribe en el plan: %s', plan);
  -- …si el sistema la había escrito (p. ej. antes de esta regla) se elimina; si venía del sheet, se conserva
  insert into fila_sheet (tabla, registro_id, hoja, fila, creada_por_sistema) values ('cuota', v, 'Plan de facturacion', 3, true);
  plan := sheet_planear();
  assert (plan -> 'asignaciones' -> 0 ->> 'anulado')::boolean, format('R-72 la fila escrita por el sistema se elimina: %s', plan);
  update fila_sheet set creada_por_sistema = false where registro_id = v;
  plan := sheet_planear();
  assert not (plan -> 'asignaciones' -> 0 ->> 'anulado')::boolean and (plan -> 'asignaciones' -> 0 ->> 'fila')::int = 3,
    'R-72 la fila sin factura que venía del sheet se conserva';
  -- el ID del sheet de un registro anulado (su fila ya no está) lo toma el registro nuevo que lo necesita
  update venta set codigo_legacy = 'Marca - Servicio - 01/01/26' where id = (select id from venta where anulado_en is not null limit 1);
  select id into v2 from venta where anulado_en is null and codigo_legacy is null limit 1;
  perform sheet_confirmar(jsonb_build_object('asignaciones', jsonb_build_array(jsonb_build_object('tabla', 'venta', 'id', v2,
    'version', 1, 'hoja', 'Contratos', 'fila', 9, 'nueva', true, 'anulado', false, 'codigo', 'Marca - Servicio - 01/01/26')),
    'sin_cambio', '[]'::jsonb, 'ultima', '{}'::jsonb, 'requests', '[]'::jsonb, 'avisos', '[]'::jsonb));
  perform set_config('manya.escritor_sheet', '', true);
  assert (select codigo_legacy from venta where id = v2) = 'Marca - Servicio - 01/01/26'
     and (select count(*) from venta where codigo_legacy = 'Marca - Servicio - 01/01/26') = 1, 'R-72 el ID de lo anulado pasa al nuevo';
  -- un cobro anulado junto con su factura: su fila se reconoce por el ID con el que se escribió (con el N° de factura)
  delete from sheet_pendiente; delete from fila_sheet;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc)
  select q.id, '2026-12-10', (select id from cuenta_bancaria where recibe_cobros and not es_detraccion limit 1), 1, 1
  from cuota q join venta x on x.id = q.venta_id
  where q.anulado_en is null and x.anulado_en is null limit 1
  returning id into v;
  assert v is not null, 'fixture: hace falta una cuota vigente';
  delete from sheet_pendiente;
  update cuota set codigo_legacy = 'Marca - Servicio - 01/01/26 : E001-9' where id = (select cuota_id from pago where id = v);
  insert into fila_sheet (tabla, registro_id, hoja, fila, creada_por_sistema) values ('pago', v, 'Pagos de facturas', 3, true);
  update pago set anulado_en = now(), anulado_motivo = 'prueba 068' where id = v;
  plan := sheet_planear(100);
  select x into a from jsonb_array_elements(plan -> 'asignaciones') x where x ->> 'tabla' = 'pago' and x ->> 'id' = v::text;
  assert (a ->> 'anulado')::boolean and a ->> 'antes' = 'Marca - Servicio - 01/01/26 : E001-9',
    format('R-72 el cobro anulado se reconoce por el ID con el que se escribió: %s', a);
  delete from sheet_pendiente; delete from fila_sheet; delete from sheet_destino;
end $$;
