-- 058 · Sheet espejo en orden (R-72): lo nuevo se escribe siempre después del último registro, en el orden en que se
-- registró; lo anulado se elimina de su pestaña (la fila se borra y las de abajo suben), así no quedan huecos y nadie
-- tiene que borrar filas a mano. Antes, lo anulado se vaciaba y su fila la ocupaba el siguiente registro nuevo.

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
                   order by case tabla when 'venta' then 1 when 'cuota' then 2 else 3 end, desde)
    into v_pend
  from (select * from sheet_pendiente
        order by case tabla when 'venta' then 1 when 'cuota' then 2 else 3 end, desde limit p_limite) p;
  if v_pend is null then
    return null;
  end if;
  select jsonb_object_agg(hoja, ultima_fila) into v_ultima from sheet_destino;

  foreach t in array array['venta', 'cuota', 'pago'] loop
    v_hoja := case t when 'venta' then 'Contratos' when 'cuota' then 'Plan de facturacion' else 'Pagos de facturas' end;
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
                                   when 'cuota' then (select codigo_legacy from cuota where id = (r ->> 'rid')::uuid) end,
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
          'pasteType', 'PASTE_FORMAT')));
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
    'creado', v_creado, 'spreadsheet_id', (select spreadsheet_id from sheet_destino limit 1),
    'requests', v_requests, 'asignaciones', v_asign, 'sin_cambio', v_sin, 'ultima', v_ultima, 'avisos', v_avisos,
    'rangos', coalesce((select jsonb_agg(distinct format('''%s''!A%s:AC%s', a ->> 'hoja', a ->> 'fila', a ->> 'fila'))
                        from jsonb_array_elements(v_asign) a where not (a ->> 'anulado')::boolean), '[]'));
end $$;

create or replace function sheet_confirmar(p_plan jsonb) returns int language plpgsql as $$
declare
  a jsonb;
  n int := 0;
begin
  perform set_config('manya.escritor_sheet', 'si', true);
  -- R-72: las filas de lo anulado se eliminaron del sheet: esos registros pierden su fila y los de abajo suben
  -- (también la fila modelo, si estaba debajo)
  delete from fila_sheet f using jsonb_array_elements(p_plan -> 'asignaciones') z
  where (z ->> 'anulado')::boolean and f.tabla = z ->> 'tabla' and f.registro_id = (z ->> 'id')::uuid;
  update fila_sheet f set fila = f.fila - (select count(*) from jsonb_array_elements(p_plan -> 'asignaciones') z
                                           where (z ->> 'anulado')::boolean and z ->> 'hoja' = f.hoja and (z ->> 'fila')::int < f.fila)
  where exists (select 1 from jsonb_array_elements(p_plan -> 'asignaciones') z
                where (z ->> 'anulado')::boolean and z ->> 'hoja' = f.hoja and (z ->> 'fila')::int < f.fila);
  update sheet_destino d set fila_modelo = d.fila_modelo - (select count(*) from jsonb_array_elements(p_plan -> 'asignaciones') z
                                           where (z ->> 'anulado')::boolean and z ->> 'hoja' = d.hoja and (z ->> 'fila')::int < d.fila_modelo)
  where exists (select 1 from jsonb_array_elements(p_plan -> 'asignaciones') z
                where (z ->> 'anulado')::boolean and z ->> 'hoja' = d.hoja and (z ->> 'fila')::int < d.fila_modelo);
  for a in select * from jsonb_array_elements(p_plan -> 'asignaciones') loop
    n := n + 1;
    if (a ->> 'anulado')::boolean then
      null;   -- R-72: su fila ya se eliminó (arriba)
    elsif (a ->> 'nueva')::boolean then
      insert into fila_sheet (tabla, registro_id, hoja, fila, escrito_en, creada_por_sistema)
      values (a ->> 'tabla', (a ->> 'id')::uuid, a ->> 'hoja', (a ->> 'fila')::int, now(), true)
      on conflict (tabla, registro_id) do update set hoja = excluded.hoja, fila = excluded.fila, escrito_en = now(),
        creada_por_sistema = true;
    else
      update fila_sheet set escrito_en = now() where tabla = a ->> 'tabla' and registro_id = (a ->> 'id')::uuid;
    end if;
    if a ->> 'tabla' in ('venta', 'cuota') and a ->> 'codigo' is not null and not (a ->> 'anulado')::boolean then
      -- R-72: el ID del sheet que tenía un registro anulado (su fila ya no está en el sheet) pasa al registro nuevo
      execute format('update %I set codigo_legacy = null where codigo_legacy = $1 and anulado_en is not null and id <> $2', a ->> 'tabla')
        using a ->> 'codigo', (a ->> 'id')::uuid;
      execute format('update %I set codigo_legacy = $1 where id = $2 and codigo_legacy is distinct from $1', a ->> 'tabla')
        using a ->> 'codigo', (a ->> 'id')::uuid;
      if a ->> 'tabla' = 'cuota' and a ->> 'codigo_previo' is not null
         and regexp_replace(lower(a ->> 'codigo_previo'), '\s', '', 'g') <> regexp_replace(lower(a ->> 'codigo'), '\s', '', 'g') then
        -- cambió el código de la línea: sus pagos ya escritos deben seguirlo (columna A de Pagos)
        perform sheet_encolar('pago', p.id) from pago p
        join fila_sheet f on f.tabla = 'pago' and f.registro_id = p.id where p.cuota_id = (a ->> 'id')::uuid;
      end if;
    end if;
    delete from sheet_pendiente where tabla = a ->> 'tabla' and registro_id = (a ->> 'id')::uuid
      and version = (a ->> 'version')::int;
  end loop;
  for a in select * from jsonb_array_elements(p_plan -> 'sin_cambio') loop
    delete from sheet_pendiente where tabla = a ->> 'tabla' and registro_id = (a ->> 'id')::uuid
      and version = (a ->> 'version')::int;
  end loop;
  update sheet_destino d set ultima_fila = (p_plan -> 'ultima' ->> d.hoja)::int
  where p_plan -> 'ultima' ? d.hoja;
  insert into sheet_escritura (accion, resultado, detalle)
  values ('escritura', 'ok', jsonb_build_object('registros', n, 'requests', jsonb_array_length(p_plan -> 'requests'),
                                                'avisos', p_plan -> 'avisos'));
  return n;
end $$;
