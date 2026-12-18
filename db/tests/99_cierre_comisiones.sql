-- R-91: cierre mensual de comisiones: por aprobar (se recalcula), aprobado (fijo), ajustes al cierre siguiente, corte
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000f9', 'gerencia-r91@manya.pe', 'admin');
update config set comision_liquidado_hasta = null;   -- la prueba usa meses de 2026 antes del corte real
do $$
declare v_id uuid; v_monto numeric; fallo boolean := false;
begin
  -- la cuota de la venta a1 (partner 1 al 5%) queda pagada al 100% en febrero (la detracción del 03/02)
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values
    ('00000000-0000-0000-0000-0000000000b1', '2026-01-25', 1, 1038.40, 1),
    ('00000000-0000-0000-0000-0000000000b1', '2026-02-03', 3, 531.00, 3.75);
  assert (select periodo_ganada from v_comision_cuota where cuota_id = '00000000-0000-0000-0000-0000000000b1') = '2026-02-01',
    'R-41 se gana en febrero';

  -- no se cierra el mes en curso
  begin perform comision_cerrar((now() at time zone 'America/Lima')::date);
  exception when others then fallo := sqlerrm like 'R-91%'; end;
  assert fallo, 'R-91 solo se cierra un mes terminado';

  -- enero no tiene nada; febrero: un cierre por aprobar con los 50 de la cuota
  assert comision_cerrar('2026-01-01') = 0, 'R-91 enero sin comisiones';
  assert comision_cerrar('2026-02-01') = 1, 'R-91 febrero crea un cierre';
  assert comision_cerrar('2026-02-01') = 0, 'R-91 cerrar de nuevo no duplica';
  select id, monto_usd into v_id, v_monto from v_comision_pago_usd where periodo = '2026-02-01' and estado = 'por_aprobar';
  assert v_monto = 50, format('R-91 por aprobar suma 50: %s', v_monto);
  assert (select comisiones_usd from v_costos_mes where periodo = '2026-02-01') = 50, 'R-91 es el costo de comisiones del mes';

  -- por aprobar se recalcula: un costo de proveedor por la mitad de la venta baja la comisión a 25
  insert into costo_directo (venta_id, tipo, fecha, moneda, monto, descripcion)
  values ('00000000-0000-0000-0000-0000000000a1', 'proveedor', '2026-01-15', 'USD', 500, 'tercero R-91');
  assert (select monto_usd from v_comision_pago_usd where id = v_id) = 25, 'R-91 por aprobar se recalcula';
  delete from costo_directo where descripcion = 'tercero R-91';
  perform set_config('manya.r91_cierre', v_id::text, false);
end $$;

-- Gerencia aprueba
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000f9","role":"authenticated"}', false);
select comision_aprobar(current_setting('manya.r91_cierre')::uuid);
select set_config('manya.comision', '', true);   -- en la app cada llamada es su propia transacción
do $$
declare fallo boolean := false;
begin
  -- desde el corte general, la comisión del mes no se registra a mano
  begin
    insert into comision_pago (periodo, persona_id, moneda, monto) values ('2026-12-01', 1, 'PEN', 10);
  exception when others then fallo := sqlerrm like 'R-91%' or sqlerrm like '%row-level%'; end;
  assert fallo or (select comision_liquidado_hasta from config) is null, 'R-91 no se registra a mano';
end $$;
reset role;

do $$
declare v_id uuid := current_setting('manya.r91_cierre')::uuid; fallo boolean := false;
begin
  assert (select estado from v_comision_pago_usd where id = v_id) = 'aprobado', 'R-91 aprobado';
  assert (select monto from comision_pago where id = v_id) = 50, 'R-91 el monto aprobado queda fijo';
  assert (select count(*) from comision_linea where comision_pago_id = v_id) = 1, 'R-91 sus líneas quedan';

  -- un aprobado no se anula
  begin update comision_pago set anulado_en = now(), anulado_motivo = 'x' where id = v_id;
  exception when others then fallo := sqlerrm like 'R-91%'; end;
  assert fallo, 'R-91 un aprobado no se anula';

  -- un costo registrado después: el aprobado no cambia y la diferencia (-25) va como ajuste al cierre siguiente
  insert into costo_directo (venta_id, tipo, fecha, moneda, monto, descripcion)
  values ('00000000-0000-0000-0000-0000000000a1', 'proveedor', '2026-01-15', 'USD', 500, 'tercero R-91');
  assert (select monto_usd from v_comision_pago_usd where id = v_id) = 50, 'R-91 lo aprobado no se mueve';
  assert comision_cerrar('2026-03-01') = 1, 'R-91 el ajuste abre el cierre de marzo';
  assert (select monto_usd from v_comision_pago_usd where periodo = '2026-03-01' and persona_id = 1) = -25,
    'R-91 ajuste de -25 en marzo';
  assert (select periodo_ganada from v_comision_linea_detalle where periodo = '2026-03-01' and persona_id = 1) = '2026-02-01',
    'R-91 el ajuste dice de qué mes es';

  -- corte: lo generado hasta marzo ya se liquidó fuera del sistema -> el cierre de marzo queda en 0
  insert into comision_corte values (1, '2026-03-01', 'prueba R-91');
  assert (select monto_usd from v_comision_pago_usd where periodo = '2026-03-01' and persona_id = 1) = 0, 'R-91 corte';
end $$;

-- R-91 / R-72: el cierre se escribe en la pestaña "Comision de venta" (soles, TC del mes); una fila existente
-- (la referencial del mes) se reescribe en su lugar y una nueva va al final con su correlativo
do $$
declare plan jsonb; a jsonb; v_id uuid; v_nuevo uuid;
begin
  delete from fila_sheet; delete from sheet_destino; delete from sheet_pendiente;
  insert into sheet_destino values ('Contratos', 'hoja-x', 11, 2, 2), ('Plan de facturacion', 'hoja-x', 12, 2, 2),
                                   ('Pagos de facturas', 'hoja-x', 13, 2, 2), ('Comisiones de venta', 'hoja-y', 14, 10, 10);
  select id into v_id from comision_pago where periodo = '2026-02-01' and cerrado_en is not null;
  insert into fila_sheet (tabla, registro_id, hoja, fila) values ('comision_pago', v_id, 'Comisiones de venta', 7);
  select id into v_nuevo from comision_pago where periodo = '2026-03-01' and cerrado_en is not null;
  perform sheet_encolar('comision_pago', v_id);
  perform sheet_encolar('comision_pago', v_nuevo);
  plan := sheet_planear();
  select x into a from jsonb_array_elements(plan -> 'asignaciones') x where x ->> 'id' = v_id::text;
  assert not (a ->> 'nueva')::boolean and (a ->> 'fila')::int = 7 and (a -> 'esperado' ->> 'E')::numeric = round(50 * tc_de('2026-02-01'), 2)
     and a -> 'esperado' ->> 'B' = serial_sheet('2026-02-01')::text and not a -> 'esperado' ? 'A',
    format('R-91 reescribe la fila existente en soles: %s', a);
  select x into a from jsonb_array_elements(plan -> 'asignaciones') x where x ->> 'id' = v_nuevo::text;
  assert (a ->> 'nueva')::boolean and (a ->> 'fila')::int = 11 and a -> 'esperado' ->> 'A' = '=A10+1',
    format('R-91 la fila nueva va al final con su correlativo: %s', a);
  assert plan ->> 'spreadsheet_id' = 'hoja-y', 'R-91 la comisión va a su propio archivo';

  -- un lote es de un solo archivo: con algo pendiente del sheet administrativo, la comisión espera su vuelta
  perform sheet_encolar('venta', (select id from venta where anulado_en is null limit 1));
  plan := sheet_planear();
  assert plan ->> 'spreadsheet_id' = 'hoja-x'
     and not exists (select 1 from jsonb_array_elements(plan -> 'asignaciones') x where x ->> 'tabla' = 'comision_pago'),
    format('R-91 primero el sheet administrativo, solo: %s', plan -> 'asignaciones');
end $$;
