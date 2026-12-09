-- R-72 el sistema como fuente y el sheet como espejo: qué se encola, cómo se arma cada fila y la verificación
do $$
declare v uuid; q uuid; r record; dif jsonb;
begin
  -- Mientras el sheet es la fuente (R-71) nada se encola
  update config set datos_desde_sheet = true;
  delete from sheet_pendiente;
  update venta set descripcion = coalesce(descripcion, '') where true;
  assert not exists (select 1 from sheet_pendiente), 'R-72 no se encola mientras el sheet es la fuente';

  update config set datos_desde_sheet = false;
  select venta_id, id into v, q from cuota where anulado_en is null order by venta_id, orden limit 1;
  update venta set descripcion = 'cambio' where id = v;
  assert exists (select 1 from sheet_pendiente where tabla = 'venta' and registro_id = v), 'R-72 un cambio en la venta se encola';
  -- Un pago nuevo se encola junto con su línea del plan (el estado de la línea cambia)
  delete from sheet_pendiente;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (q, '2026-03-01', 1, 100, 1);
  assert exists (select 1 from sheet_pendiente where tabla = 'cuota' and registro_id = q)
     and (select count(*) from sheet_pendiente where tabla = 'pago') = 1, 'R-72 un pago encola el pago y su cuota';

  -- El ID del contrato es el de la columna A del sheet: Marca - Servicio - dd/mm/aa
  select * into r from v_sheet_contrato where venta_id = v;
  assert r.codigo = r.e_marca || ' - ' || r.g_servicio || ' - ' || to_char(date '1899-12-30' + r.c_fecha, 'DD/MM/YY'),
    format('R-72 ID del contrato: %s', r.codigo);
  -- El número del comprobante lleva el prefijo de su empresa ("MM" = Manya Media); el código de la línea es contrato : número
  update empresa set prefijo_sheet = 'MM ';
  for r in select c.* from v_sheet_cuota c join cuota q2 on q2.id = c.cuota_id where q2.comprobante_id is not null loop
    assert r.i_numero like 'MM %', format('R-72 prefijo del número: %s', r.i_numero);
    assert r.codigo_calculado = r.b_contrato || ' : ' || r.i_numero, 'R-72 código de la línea = contrato : número';
  end loop;

  -- Verificación ida y vuelta: si el sheet dice lo mismo que el sistema no hay diferencias…
  perform preparar_carga();
  insert into carga.venta select * from public.venta where anulado_en is null;
  -- el plan del sheet lleva lo facturado (R-72): las cuotas sin factura no están en él
  insert into carga.cuota select q2.* from public.cuota q2 join public.venta v2 on v2.id = q2.venta_id
    where q2.anulado_en is null and v2.anulado_en is null and q2.comprobante_id is not null;
  insert into carga.pago select p.* from public.pago p join public.cuota q2 on q2.id = p.cuota_id
    join public.venta v2 on v2.id = q2.venta_id where p.anulado_en is null and q2.anulado_en is null and v2.anulado_en is null;
  -- el sheet lleva contratos y plan en USD (R-06): las ventas en soles aparecen convertidas
  update carga.cuota q2 set monto_neto = a_usd(q2.monto_neto, v2.moneda, v2.fecha_contrato) from carga.venta v2 where v2.id = q2.venta_id;
  update carga.venta set monto_neto = a_usd(monto_neto, moneda, fecha_contrato), moneda = 'USD';
  dif := comparar_espejo();
  assert dif = '{"ventas": [], "cuotas": [], "pagos": []}'::jsonb, format('R-72 sin diferencias: %s', dif);
  -- …y una diferencia de monto o una fila que falta se detectan
  update carga.pago set monto = monto + 10;
  assert jsonb_array_length(comparar_espejo() -> 'pagos') = 1, 'R-72 detecta un pago distinto';
  update venta set codigo_legacy = 'Otra - Web - 01/01/26' where id = (select id from venta where id <> v limit 1);
  assert jsonb_array_length(comparar_espejo() -> 'ventas') = 2, 'R-72 detecta una venta que falta en el sheet';

  -- Anular la venta encola también su plan y sus pagos (sus filas se vacían). R-14: primero sus pagos.
  update pago set anulado_en = now(), anulado_motivo = 'prueba R-72' where cuota_id in (select id from cuota where venta_id = v) and anulado_en is null;
  delete from sheet_pendiente;
  perform anular('venta', v, 'prueba R-72');
  assert (select count(*) from sheet_pendiente where tabla = 'cuota') = (select count(*) from cuota where venta_id = v),
    'R-72 anular la venta encola sus cuotas';
  assert (select count(*) from sheet_pendiente where tabla = 'pago')
       = (select count(*) from pago p join cuota c on c.id = p.cuota_id where c.venta_id = v), 'R-72 y sus pagos';
  assert (select bool_and(anulado) from v_sheet_cuota where venta_id = v), 'R-72 las cuotas de una venta anulada se vacían';

  -- El escritor no se encola a sí mismo al guardar los códigos del sheet
  delete from sheet_pendiente;
  perform set_config('manya.escritor_sheet', 'si', true);
  update venta set codigo_legacy = 'X - Y - 01/01/26' where id = v;
  assert not exists (select 1 from sheet_pendiente), 'R-72 el escritor no se encola';
end $$;
