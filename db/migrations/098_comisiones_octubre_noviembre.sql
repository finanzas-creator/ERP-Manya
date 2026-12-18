-- 098 · Puesta en marcha del cierre de comisiones (R-91) con las decisiones de Gerencia del 18/12/2026:
--   · Kommo de Zensa (Defe Salon, V-013416) es reventa: costo de proveedor igual a la venta, no comisiona (así lo
--     liquidó el reporte de septiembre de Patti). Para lo demás, el costo de proveedor se registra en cada venta.
--   · Cortes: lo generado hasta el corte ya se pagó (reporte PDF a septiembre). Los demás partners, hasta noviembre.
--   · Las filas de octubre y noviembre de "Comision de venta" eran referenciales (copiadas): se anulan y las reemplaza
--     el cierre calculado, que se escribe en esas mismas filas del sheet.
-- Todo en un solo paso: el escritor del sheet no puede tomar los cierres antes de saber en qué fila van.
do $$
begin
  insert into costo_directo (venta_id, tipo, fecha, moneda, monto, descripcion)
  select v.id, 'proveedor', '2026-08-18', 'USD', v.monto_neto, 'Licencia Kommo (reventa, sin comisión) · Gerencia 18/12/2026'
  from venta v where v.codigo = 'V-013416' and v.anulado_en is null
    and not exists (select 1 from costo_directo cd where cd.venta_id = v.id and cd.tipo = 'proveedor' and cd.anulado_en is null);

  update config set comision_liquidado_hasta = '2026-11-01';
  insert into comision_corte (persona_id, liquidado_hasta, nota)
  select p.id, x.hasta::date, x.nota from (values
    ('Patti', '2026-09-01', 'Pagado según reporte a septiembre 2026'),
    ('Christian Quispe', '2026-09-01', 'Sin comisiones antes de octubre 2026'),
    ('Antuané Churampi', '2026-08-01', 'Pagado hasta agosto; septiembre estaba al 0% por error (095)'),
    ('Roy Pessis', '2026-10-01', 'Pagado septiembre y octubre 2026')) x(nombre, hasta, nota)
  join persona p on p.nombre = x.nombre
  on conflict (persona_id) do update set liquidado_hasta = excluded.liquidado_hasta, nota = excluded.nota;

  update comision_pago c set anulado_en = now(),
    anulado_motivo = 'Referencial del sheet; lo reemplaza el cierre calculado (R-91), Gerencia 18/12/2026'
  from persona p
  where p.id = c.persona_id and c.cerrado_en is null and c.anulado_en is null
    and ((c.periodo in ('2026-10-01', '2026-11-01') and p.nombre in ('Patti', 'Antuané Churampi'))
         or (c.periodo = '2026-11-01' and p.nombre = 'Roy Pessis'));

  perform comision_cerrar('2026-10-01');
  perform comision_cerrar('2026-11-01');

  -- El sheet espejo (solo donde está configurado): pestaña "Comision de venta"; los cierres van en las filas de las
  -- referenciales que reemplazan (octubre: 486 Antuané, 487 Patti; noviembre: 489 Roy, 490 Antuané, 491 Patti).
  insert into sheet_destino (hoja, spreadsheet_id, sheet_id, ultima_fila, fila_modelo)
  select 'Comision de venta', d.spreadsheet_id, 947199225, 491, 491 from sheet_destino d
  where d.hoja = 'Contratos' and d.spreadsheet_id = '1J9uiNYgqa8ptMTD9s3GSgmW1QZe_a4D2g8LQhMfENsY'
  on conflict (hoja) do nothing;
  insert into fila_sheet (tabla, registro_id, hoja, fila)
  select 'comision_pago', c.id, 'Comision de venta', x.fila
  from (values ('2026-10-01'::date, 'Antuané Churampi', 486), ('2026-10-01'::date, 'Patti', 487),
               ('2026-11-01'::date, 'Roy Pessis', 489), ('2026-11-01'::date, 'Antuané Churampi', 490),
               ('2026-11-01'::date, 'Patti', 491)) x(periodo, nombre, fila)
  join persona p on p.nombre = x.nombre
  join comision_pago c on c.persona_id = p.id and c.periodo = x.periodo and c.cerrado_en is not null and c.anulado_en is null
  where exists (select 1 from sheet_destino where hoja = 'Comision de venta');
end $$;
