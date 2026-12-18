-- 103 · La comisión de venta del mes (R-91) se escribe en el archivo de donde la toma el sheet administrativo:
-- "Manya - Proffit and Loss", pestaña "Comisiones de venta" (valores normales; el sheet administrativo la trae con
-- IMPORTRANGE). Mes, Nombre y monto en soles (TC del mes); en filas nuevas también el correlativo y el tipo de cargo.
delete from sheet_columna where hoja = 'Comision de venta';
delete from sheet_destino where hoja = 'Comision de venta';
alter table sheet_destino drop constraint sheet_destino_hoja_check,
  add constraint sheet_destino_hoja_check check (hoja in ('Contratos', 'Plan de facturacion', 'Pagos de facturas', 'Comisiones de venta'));
alter table sheet_columna drop constraint sheet_columna_hoja_check,
  add constraint sheet_columna_hoja_check check (hoja in ('Contratos', 'Plan de facturacion', 'Pagos de facturas', 'Comisiones de venta'));
insert into sheet_columna (hoja, columna, campo, en_existente) values
  ('Comisiones de venta', 0, 'a_it', false), ('Comisiones de venta', 1, 'b_mes', true),
  ('Comisiones de venta', 2, 'c_nombre', true), ('Comisiones de venta', 3, 'd_cargo', false),
  ('Comisiones de venta', 4, 'e_monto', true);

-- Tipo de cargo de la persona tal como lo agrupa la pestaña (Comercial, Medios, Ejecución…): decisión humana.
alter table persona add column tipo_cargo text;
update persona set tipo_cargo = x.cargo from (values ('Patti', 'Medios'), ('Antuané Churampi', 'Ejecución'),
  ('Roy Pessis', 'Comercial'), ('Christian Quispe', 'Medios'), ('Maddy Lopez', 'Gerencia')) x(nombre, cargo)
where persona.nombre = x.nombre;

create or replace function sheet_datos(p_tabla text, p_ids uuid[]) returns setof jsonb language sql stable as $$
  select to_jsonb(v) || jsonb_build_object('rid', v.venta_id, 'fila', f.fila, 'codigo_sheet', v.codigo)
  from v_sheet_contrato v left join fila_sheet f on f.tabla = 'venta' and f.registro_id = v.venta_id
  where p_tabla = 'venta' and v.venta_id = any(p_ids)
  union all
  select * from (
    select to_jsonb(c) || jsonb_build_object('rid', c.cuota_id, 'fila', f.fila, 'codigo_previo', c.codigo_legacy,
             'sin_factura', c.g_emision is null, 'creada_por_sistema', coalesce(f.creada_por_sistema, false),
             'codigo_sheet', case when c.codigo_legacy is not null
                                       and regexp_replace(lower(c.codigo_legacy), '\s', '', 'g')
                                         = regexp_replace(lower(c.codigo_calculado), '\s', '', 'g')
                                  then c.codigo_legacy else c.codigo_calculado end)
    from v_sheet_cuota c left join fila_sheet f on f.tabla = 'cuota' and f.registro_id = c.cuota_id
    join cuota q on q.id = c.cuota_id
    where p_tabla = 'cuota' and c.cuota_id = any(p_ids)
    order by c.venta_id, q.orden) x
  union all
  select * from (
    select to_jsonb(p) || jsonb_build_object('rid', p.pago_id, 'fila', f.fila, 'cuota_anulada', c.anulado,
             'a_codigo', case when c.codigo_legacy is not null
                                   and regexp_replace(lower(c.codigo_legacy), '\s', '', 'g')
                                     = regexp_replace(lower(c.codigo_calculado), '\s', '', 'g')
                              then c.codigo_legacy else c.codigo_calculado end)
    from v_sheet_pago p join v_sheet_cuota c on c.cuota_id = p.cuota_id
    left join fila_sheet f on f.tabla = 'pago' and f.registro_id = p.pago_id
    where p_tabla = 'pago' and p.pago_id = any(p_ids)
    order by p.b_fecha, p.pago_id) y
  union all
  select to_jsonb(x) || jsonb_build_object('rid', x.id, 'fila', f.fila, 'codigo_sheet', null)
  from (select c.id, false as anulado, serial_sheet(c.periodo) as b_mes, pe.nombre as c_nombre, pe.tipo_cargo as d_cargo,
               round(coalesce(u.monto_pen, 0), 2) as e_monto      -- anulado: 0 (R-91)
        from comision_pago c join persona pe on pe.id = c.persona_id
        left join v_comision_pago_usd u on u.id = c.id
        where c.cerrado_en is not null) x
  left join fila_sheet f on f.tabla = 'comision_pago' and f.registro_id = x.id
  where p_tabla = 'comision_pago' and x.id = any(p_ids)
$$;

-- R-91: la pestaña de comisiones va en su propio lote (misma función que en 097).
create or replace function sheet_planear(p_limite int default 40) returns jsonb language plpgsql as $$
declare
  v_creado    timestamptz := clock_timestamp();
  v_ultima    jsonb;
  v_borrar    jsonb;
  v_requests  jsonb := '[]';
  v_asign     jsonb := '[]';
  v_sin       jsonb := '[]';
  v_avisos    jsonb := '[]';
  v_nuevos    text[] := '{}';
  v_pend      jsonb;
  d           sheet_destino;
  t           text;
  r           jsonb;
  v_hoja      text;
  v_fila      int;
  v_nueva     boolean;
  v_anulado   boolean;
  v_version   int;
  g           record;
  v_esperado  jsonb;
begin
  if not exists (select 1 from sheet_destino) then
    raise exception 'R-72: no hay sheet_destino; el sistema no tiene un sheet espejo configurado';
  end if;
  select jsonb_agg(jsonb_build_array(tabla, registro_id, version)
                   order by case tabla when 'venta' then 1 when 'cuota' then 2 when 'pago' then 3 else 4 end, desde)
    into v_pend
  -- R-91: la comisión de venta va a otro archivo (P&L): se escribe en su propia vuelta, cuando ya no queda nada
  -- del sheet administrativo (un lote es de un solo archivo)
  from (select * from sheet_pendiente sp
        where (sp.tabla = 'comision_pago') = not exists (select 1 from sheet_pendiente x where x.tabla <> 'comision_pago')
        order by case tabla when 'venta' then 1 when 'cuota' then 2 when 'pago' then 3 else 4 end, desde limit p_limite) p;
  if v_pend is null then
    return null;
  end if;
  select jsonb_object_agg(hoja, ultima_fila) into v_ultima from sheet_destino;

  foreach t in array array['venta', 'cuota', 'pago', 'comision_pago'] loop
    v_hoja := case t when 'venta' then 'Contratos' when 'cuota' then 'Plan de facturacion'
                   when 'comision_pago' then 'Comisiones de venta' else 'Pagos de facturas' end;
    select * into d from sheet_destino where hoja = v_hoja;
    for r in select * from sheet_datos(t, array(select (e ->> 1)::uuid from jsonb_array_elements(v_pend) e where e ->> 0 = t)) loop
      select (e ->> 2)::int into v_version from jsonb_array_elements(v_pend) e where e ->> 0 = t and e ->> 1 = r ->> 'rid';
      v_anulado := coalesce((r ->> 'anulado')::boolean, false) or coalesce((r ->> 'cuota_anulada')::boolean, false);
      v_fila := (r ->> 'fila')::int;
      -- R-72: el plan de facturación del sheet lleva lo facturado. Una cuota sin comprobante vigente no ocupa
      -- fila (lo pendiente se ve en Contratos como "falta facturar"); si el sistema la había escrito, se vacía.
      -- Las filas sin factura que ya venían del sheet se conservan como estaban.
      if t = 'cuota' and not v_anulado and coalesce((r ->> 'sin_factura')::boolean, false)
         and (v_fila is null or (r ->> 'creada_por_sistema')::boolean) then
        v_anulado := true;
      end if;
      if v_anulado and v_fila is null then          -- nunca llegó al sheet: no hay nada que vaciar
        v_sin := v_sin || jsonb_build_array(jsonb_build_object('tabla', t, 'id', r ->> 'rid', 'version', v_version));
        continue;
      end if;
      v_nueva := v_fila is null;
      -- R-72: lo anulado se elimina de su pestaña al final del lote (las filas de abajo suben: no quedan huecos)
      if v_anulado then
        -- 'antes': el ID que debe tener la fila en la columna A; si el sheet dice otra cosa, no se borra nada
        v_asign := v_asign || jsonb_build_array(jsonb_build_object('tabla', t, 'id', r ->> 'rid', 'version', v_version,
          'hoja', v_hoja, 'fila', v_fila, 'nueva', false, 'anulado', true, 'esperado', '{}'::jsonb,
          -- el ID tal como se escribió (codigo_legacy), no el de hoy: al anular una factura, el ID de su línea cambia
          'antes', coalesce(case t when 'venta' then (select codigo_legacy from venta where id = (r ->> 'rid')::uuid)
                                   when 'cuota' then (select codigo_legacy from cuota where id = (r ->> 'rid')::uuid)
                                   -- un pago lleva el ID de su cuota tal como se escribió (si su factura se anuló, el de hoy cambió)
                                   when 'pago' then (select q.codigo_legacy from pago p join cuota q on q.id = p.cuota_id
                                                     where p.id = (r ->> 'rid')::uuid) end,
                            r ->> 'codigo_sheet', r ->> 'a_codigo')));
        continue;
      end if;
      if t = 'venta' and v_nueva and (lower(r ->> 'codigo') = any(v_nuevos)
           or exists (select 1 from venta where lower(codigo_legacy) = lower(r ->> 'codigo') and anulado_en is null)) then   -- lo anulado ya no está en el sheet
        v_avisos := v_avisos || to_jsonb(format('venta %s: el ID ''%s'' ya existe en el sheet; no se escribe (revisar)',
                                                 r ->> 'rid', r ->> 'codigo'));
        continue;
      end if;
      if v_nueva then
        -- R-72: lo nuevo va siempre después del último registro, en el orden en que se registró
        v_fila := (v_ultima ->> v_hoja)::int + 1;
        v_ultima := jsonb_set(v_ultima, array[v_hoja], to_jsonb(v_fila));
        -- R-72: la fila nueva toma el formato de la fila modelo (fechas, números, listas)
        v_requests := v_requests || jsonb_build_array(jsonb_build_object('copyPaste', jsonb_build_object(
          'source', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', d.fila_modelo - 1, 'endRowIndex', d.fila_modelo),
          'destination', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', v_fila - 1, 'endRowIndex', v_fila),
          'pasteType', 'PASTE_FORMAT')),
          -- y su validación de datos (casillas de verificación, listas desplegables)
          jsonb_build_object('copyPaste', jsonb_build_object(
          'source', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', d.fila_modelo - 1, 'endRowIndex', d.fila_modelo),
          'destination', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', v_fila - 1, 'endRowIndex', v_fila),
          'pasteType', 'PASTE_DATA_VALIDATION')));
      end if;
      if t = 'comision_pago' then
        r := r || jsonb_build_object('a_it', '=A' || (v_fila - 1) || '+1');   -- R-91: el correlativo, como en la pestaña
      end if;
      if t = 'cuota' then
        r := r || jsonb_build_object(
          'e_igv', case when coalesce((r ->> 'pct_igv')::numeric, 0) > 0 then to_jsonb('=D' || v_fila || '*18%') else to_jsonb(0) end,
          't_detraccion_ingresada', false);
      end if;
      -- Un updateCells por bloque de columnas contiguas, sin tocar las que no se escriben.
      for g in
        select min(columna) c0, jsonb_agg(case when v_anulado then '{}'::jsonb else sheet_celda(r -> campo) end order by columna) celdas
        from (select columna, campo, columna - row_number() over (order by columna) grupo
              from sheet_columna where hoja = v_hoja and campo is not null and (v_nueva or en_existente or v_anulado)) s
        group by grupo order by 1
      loop
        v_requests := v_requests || jsonb_build_array(jsonb_build_object('updateCells', jsonb_build_object(
          'start', jsonb_build_object('sheetId', d.sheet_id, 'rowIndex', v_fila - 1, 'columnIndex', g.c0),
          'rows', jsonb_build_array(jsonb_build_object('values', g.celdas)), 'fields', 'userEnteredValue')));
      end loop;
      for g in select columna c0 from sheet_columna where hoja = v_hoja and campo is null order by columna loop
        if v_anulado then
          v_requests := v_requests || jsonb_build_array(jsonb_build_object('updateCells', jsonb_build_object(
            'start', jsonb_build_object('sheetId', d.sheet_id, 'rowIndex', v_fila - 1, 'columnIndex', g.c0),
            'rows', '[{"values": [{}]}]'::jsonb, 'fields', 'userEnteredValue')));
        elsif v_nueva then
          v_requests := v_requests || jsonb_build_array(jsonb_build_object('copyPaste', jsonb_build_object(
            'source', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', d.fila_modelo - 1, 'endRowIndex', d.fila_modelo,
                                         'startColumnIndex', g.c0, 'endColumnIndex', g.c0 + 1),
            'destination', jsonb_build_object('sheetId', d.sheet_id, 'startRowIndex', v_fila - 1, 'endRowIndex', v_fila,
                                              'startColumnIndex', g.c0, 'endColumnIndex', g.c0 + 1),
            'pasteType', 'PASTE_FORMULA')));
        end if;
      end loop;
      select jsonb_object_agg(sheet_letra(columna), case when v_anulado then 'null'::jsonb else coalesce(r -> campo, 'null') end)
        into v_esperado
      from sheet_columna where hoja = v_hoja and campo is not null and (v_nueva or en_existente or v_anulado);
      v_asign := v_asign || jsonb_build_array(jsonb_build_object(
        'tabla', t, 'id', r ->> 'rid', 'version', v_version, 'hoja', v_hoja, 'fila', v_fila, 'nueva', v_nueva,
        'anulado', v_anulado, 'codigo', r -> 'codigo_sheet', 'codigo_previo', r -> 'codigo_previo', 'esperado', v_esperado));
      if t = 'venta' and v_nueva then
        v_nuevos := v_nuevos || lower(r ->> 'codigo');
      end if;
    end loop;
  end loop;

  -- R-72: las filas de lo anulado se eliminan al final del lote, de abajo hacia arriba (así las demás escrituras del
  -- lote usan sus filas de antes); después, cada registro queda en su fila final y la última fila baja.
  select coalesce(jsonb_agg(jsonb_build_object('deleteDimension', jsonb_build_object('range', jsonb_build_object(
           'sheetId', sd.sheet_id, 'dimension', 'ROWS', 'startIndex', (a ->> 'fila')::int - 1, 'endIndex', (a ->> 'fila')::int)))
           order by sd.hoja, (a ->> 'fila')::int desc), '[]')
    into v_borrar
  from jsonb_array_elements(v_asign) a join sheet_destino sd on sd.hoja = a ->> 'hoja'
  where (a ->> 'anulado')::boolean;
  v_requests := v_requests || v_borrar;
  select coalesce(jsonb_agg(case when (a ->> 'anulado')::boolean then a
           else jsonb_set(a, '{fila}', to_jsonb((a ->> 'fila')::int - (select count(*) from jsonb_array_elements(v_asign) b
                  where (b ->> 'anulado')::boolean and b ->> 'hoja' = a ->> 'hoja' and (b ->> 'fila')::int < (a ->> 'fila')::int)::int))
           end order by o), '[]')
    into v_asign
  from jsonb_array_elements(v_asign) with ordinality x(a, o);
  select jsonb_object_agg(k, (v #>> '{}')::int - (select count(*) from jsonb_array_elements(v_asign) b
           where (b ->> 'anulado')::boolean and b ->> 'hoja' = k)::int)
    into v_ultima
  from jsonb_each(v_ultima) e(k, v);

  return jsonb_build_object(
    'creado', v_creado, 'spreadsheet_id', (select spreadsheet_id from sheet_destino
                                    where hoja = case when v_pend -> 0 ->> 0 = 'comision_pago' then 'Comisiones de venta' else 'Contratos' end),
    'requests', v_requests, 'asignaciones', v_asign, 'sin_cambio', v_sin, 'ultima', v_ultima, 'avisos', v_avisos,
    'rangos', coalesce((select jsonb_agg(distinct format('''%s''!A%s:AC%s', a ->> 'hoja', a ->> 'fila', a ->> 'fila'))
                        from jsonb_array_elements(v_asign) a where not (a ->> 'anulado')::boolean), '[]'));
end $$;

-- Los cierres del sistema van al archivo; los por aprobar se reescriben cada día (cambian con cada cobro).
create trigger comision_pago_r72 after insert or update on comision_pago for each row execute function r91_encolar_sheet();
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('comisiones-sheet', '15 11 * * *', $job$
      select public.sheet_encolar('comision_pago', id) from public.comision_pago
      where cerrado_en is not null and aprobado_en is null and anulado_en is null $job$);
  end if;
end $$;

-- Puesta en marcha (solo donde está el sheet de producción): los cierres de octubre y noviembre van en las filas de
-- las referenciales que reemplazan (octubre: 486 Antuané, 487 Patti; noviembre: 489 Roy, 490 Antuané, 491 Patti);
-- Christian (octubre) va en una fila nueva al final.
do $$
begin
  if exists (select 1 from sheet_destino where hoja = 'Contratos' and spreadsheet_id = '1J9uiNYgqa8ptMTD9s3GSgmW1QZe_a4D2g8LQhMfENsY') then
    insert into sheet_destino (hoja, spreadsheet_id, sheet_id, ultima_fila, fila_modelo)
    values ('Comisiones de venta', '1Tis_vGOpgk4KX6uUFTC1S-3vQw1GsqeonwOaLd6zJuo', 1250017662, 491, 491)
    on conflict (hoja) do nothing;
    insert into fila_sheet (tabla, registro_id, hoja, fila)
    select 'comision_pago', c.id, 'Comisiones de venta', x.fila
    from (values ('2026-10-01'::date, 'Antuané Churampi', 486), ('2026-10-01'::date, 'Patti', 487),
                 ('2026-11-01'::date, 'Roy Pessis', 489), ('2026-11-01'::date, 'Antuané Churampi', 490),
                 ('2026-11-01'::date, 'Patti', 491)) x(periodo, nombre, fila)
    join persona p on p.nombre = x.nombre
    join comision_pago c on c.persona_id = p.id and c.periodo = x.periodo and c.cerrado_en is not null and c.anulado_en is null
    on conflict (tabla, registro_id) do nothing;
    perform sheet_encolar('comision_pago', id) from comision_pago where cerrado_en is not null and anulado_en is null;
  end if;
end $$;
