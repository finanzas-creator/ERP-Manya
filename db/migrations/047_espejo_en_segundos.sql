-- 047 · Espejo en el sheet en segundos (R-72): el plan de escritura vive en la base.
-- Lo que antes armaba etl/hacia_sheet.py (qué celdas, en qué fila, qué se espera leer) ahora lo arma la base,
-- así la función del servidor (sheet-sync, con la cuenta de servicio de Google) y el script del conector
-- usan la misma regla. La función se dispara sola cuando hay algo pendiente.

-- ---------------------------------------------------------------- columnas que se escriben (catálogo)
-- Columna (0 = A) de cada pestaña: el campo de la vista que la llena y si se reescribe en una fila que ya
-- existía (el ID del contrato —fecha, cliente, marca, tipo y servicio— no: de él dependen las fórmulas); las de fórmula por fila se copian de la fila modelo (las ArrayFormula de columna no se tocan).
-- Plan: F total, N pago al banco, O pago de detracción (pagos a cuentas BN), S estado de detracción, U estado.
create table sheet_columna (
  hoja          text not null check (hoja in ('Contratos', 'Plan de facturacion', 'Pagos de facturas')),
  columna       smallint not null,
  campo         text,                 -- null = fórmula por fila
  en_existente  boolean not null default true,
  primary key (hoja, columna),
  check ((campo is null) = (not en_existente) or campo is not null)
);
insert into sheet_columna (hoja, columna, campo, en_existente) values
  ('Contratos', 2, 'c_fecha', false), ('Contratos', 3, 'd_razon_social', false), ('Contratos', 4, 'e_marca', false),
  ('Contratos', 5, 'f_tipo', false), ('Contratos', 6, 'g_servicio', false), ('Contratos', 7, 'h_detalle', true),
  ('Contratos', 9, 'j_siguiente_ciclo', true), ('Contratos', 12, 'm_entrega_final', true), ('Contratos', 13, 'n_monto', true),
  ('Contratos', 14, 'o_proveedores', true), ('Contratos', 16, 'q_pct_igv', true), ('Contratos', 24, 'y_partner', true),
  ('Contratos', 25, 'z_pct_partner', true), ('Contratos', 27, 'ab_equipo', true), ('Contratos', 28, 'ac_consumo_pauta', true),
  ('Contratos', 8, null, false), ('Contratos', 10, null, false), ('Contratos', 23, null, false),
  ('Plan de facturacion', 1, 'b_contrato', true), ('Plan de facturacion', 2, 'c_concepto', true),
  ('Plan de facturacion', 3, 'd_monto', true), ('Plan de facturacion', 4, 'e_igv', true),
  ('Plan de facturacion', 6, 'g_emision', true), ('Plan de facturacion', 7, 'h_tipo', true),
  ('Plan de facturacion', 8, 'i_numero', true), ('Plan de facturacion', 9, 'j_limite_contrato', true),
  ('Plan de facturacion', 10, 'k_limite_cliente', true), ('Plan de facturacion', 11, 'l_pct_detraccion', true),
  ('Plan de facturacion', 19, 't_detraccion_ingresada', false), ('Plan de facturacion', 26, 'aa_ultimo_pago', true),
  ('Plan de facturacion', 5, null, false), ('Plan de facturacion', 13, null, false), ('Plan de facturacion', 14, null, false),
  ('Plan de facturacion', 18, null, false),
  ('Plan de facturacion', 20, null, false),
  ('Pagos de facturas', 0, 'a_codigo', true), ('Pagos de facturas', 1, 'b_fecha', true), ('Pagos de facturas', 2, 'c_monto', true),
  ('Pagos de facturas', 3, 'd_tc', true), ('Pagos de facturas', 5, 'f_banco', true),
  ('Pagos de facturas', 4, null, false);

-- ---------------------------------------------------------------- cola con versión
-- Si un registro cambia mientras se escribe, sube su versión y sigue en cola: al confirmar solo sale la
-- versión que se escribió (antes un cambio a mitad de escritura podía perderse).
alter table sheet_pendiente add column version int not null default 1;

-- Filas que creó el sistema (las que venían del sheet no se vacían por una regla nueva del espejo).
alter table fila_sheet add column creada_por_sistema boolean not null default false;

create or replace function sheet_encolar(p_tabla text, p_id uuid) returns void language sql as $$
  insert into sheet_pendiente (tabla, registro_id) values (p_tabla, p_id)
  on conflict (tabla, registro_id) do update set version = sheet_pendiente.version + 1, desde = now()
$$;

-- Un solo escritor a la vez (las filas libres no se pueden repartir dos veces). Se suelta al terminar; si
-- el escritor se cae, a los 3 minutos otro puede tomar el turno.
create table sheet_turno (
  id     smallint primary key default 1 check (id = 1),
  desde  timestamptz
);
insert into sheet_turno (id) values (1);

create function sheet_tomar_turno() returns boolean language sql as $$
  with t as (update sheet_turno set desde = clock_timestamp()
             where id = 1 and (desde is null or desde < clock_timestamp() - interval '3 minutes') returning 1)
  select exists (select 1 from t)
$$;
create function sheet_soltar_turno() returns void language sql as $$
  update sheet_turno set desde = null where id = 1
$$;

-- ---------------------------------------------------------------- celdas
create function sheet_letra(c int) returns text language sql immutable as $$
  select case when c < 26 then chr(65 + c) else 'A' || chr(65 + c - 26) end
$$;

create function sheet_indice(letra text) returns int language sql immutable as $$
  select case when length(letra) = 1 then ascii(letra) - 65 else 26 + ascii(substr(letra, 2, 1)) - 65 end
$$;

-- Celda de spreadsheets.batchUpdate: vacía, booleano, número, fórmula o texto.
create function sheet_celda(v jsonb) returns jsonb language sql immutable as $$
  select case
    when v is null or v = 'null'::jsonb or v = '""'::jsonb then '{}'::jsonb
    when jsonb_typeof(v) = 'boolean' then jsonb_build_object('userEnteredValue', jsonb_build_object('boolValue', v))
    when jsonb_typeof(v) = 'number' then jsonb_build_object('userEnteredValue', jsonb_build_object('numberValue', v))
    when v #>> '{}' like '=%' then jsonb_build_object('userEnteredValue', jsonb_build_object('formulaValue', v #>> '{}'))
    else jsonb_build_object('userEnteredValue', jsonb_build_object('stringValue', v #>> '{}'))
  end
$$;

create function sheet_numero(v jsonb) returns numeric language sql immutable as $$
  select case
    when v is null then null
    when jsonb_typeof(v) = 'number' then (v #>> '{}')::numeric
    when jsonb_typeof(v) = 'boolean' then case when (v #>> '{}')::boolean then 1 else 0 end
    when jsonb_typeof(v) = 'string' and v #>> '{}' ~ '^\s*-?\d+(\.\d+)?([eE][-+]?\d+)?\s*$' then trim(v #>> '{}')::numeric
  end
$$;

-- Lo escrito y lo leído son lo mismo: ambos vacíos, fórmula (su resultado lo revisa la verificación completa),
-- números iguales, o el mismo texto sin importar mayúsculas ("BCP: SOLES" = "BCP: Soles").
create function sheet_igual(a jsonb, b jsonb) returns boolean language sql immutable as $$
  select case
    when coalesce(a, 'null') in ('null', '""') and coalesce(b, 'null') in ('null', '""') then true
    when jsonb_typeof(a) = 'string' and a #>> '{}' like '=%' then true
    when sheet_numero(a) is not null and sheet_numero(b) is not null then abs(sheet_numero(a) - sheet_numero(b)) < 0.000001
    else lower(trim(coalesce(a #>> '{}', ''))) = lower(trim(coalesce(b #>> '{}', '')))
  end
$$;

-- Lo que dice cada registro pendiente, con su fila (si ya tiene) y el código que lleva en el sheet.
create function sheet_datos(p_tabla text, p_ids uuid[]) returns setof jsonb language sql stable as $$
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
$$;

-- ---------------------------------------------------------------- plan de escritura (R-72)
-- Devuelve el pedido a spreadsheets.batchUpdate y lo que se espera leer después, o null si no hay nada.
create function sheet_planear(p_limite int default 40) returns jsonb language plpgsql as $$
declare
  v_creado    timestamptz := clock_timestamp();
  v_ultima    jsonb;
  v_libres    jsonb;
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
  -- R-72: filas libres (vaciadas por una anulación) entre la fila modelo y la última; se ocupan primero
  select jsonb_object_agg(x.hoja, coalesce(x.filas, '[]')) into v_libres
  from (select sd.hoja, (select jsonb_agg(gs order by gs) from generate_series(sd.fila_modelo + 1, sd.ultima_fila) gs
                         where not exists (select 1 from fila_sheet f where f.hoja = sd.hoja and f.fila = gs)) filas
        from sheet_destino sd) x;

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
      if t = 'venta' and v_nueva and (lower(r ->> 'codigo') = any(v_nuevos)
           or exists (select 1 from venta where lower(codigo_legacy) = lower(r ->> 'codigo'))) then
        v_avisos := v_avisos || to_jsonb(format('venta %s: el ID ''%s'' ya existe en el sheet; no se escribe (revisar)',
                                                 r ->> 'rid', r ->> 'codigo'));
        continue;
      end if;
      if v_nueva then
        if jsonb_array_length(v_libres -> v_hoja) > 0 then
          v_fila := (v_libres -> v_hoja ->> 0)::int;
          v_libres := jsonb_set(v_libres, array[v_hoja], (v_libres -> v_hoja) - 0);
        else
          v_fila := (v_ultima ->> v_hoja)::int + 1;
          v_ultima := jsonb_set(v_ultima, array[v_hoja], to_jsonb(v_fila));
        end if;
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

  return jsonb_build_object(
    'creado', v_creado, 'spreadsheet_id', (select spreadsheet_id from sheet_destino limit 1),
    'requests', v_requests, 'asignaciones', v_asign, 'sin_cambio', v_sin, 'ultima', v_ultima, 'avisos', v_avisos,
    'rangos', coalesce((select jsonb_agg(distinct format('''%s''!A%s:AC%s', a ->> 'hoja', a ->> 'fila', a ->> 'fila'))
                        from jsonb_array_elements(v_asign) a), '[]'));
end $$;

-- ---------------------------------------------------------------- confirmar lo escrito
-- Registra la fila de cada registro nuevo, los códigos del sheet, libera las filas de lo anulado y saca de la
-- cola solo la versión que se escribió.
create function sheet_confirmar(p_plan jsonb) returns int language plpgsql as $$
declare
  a jsonb;
  n int := 0;
begin
  perform set_config('manya.escritor_sheet', 'si', true);
  for a in select * from jsonb_array_elements(p_plan -> 'asignaciones') loop
    n := n + 1;
    if (a ->> 'anulado')::boolean then
      -- R-72: la fila ya quedó vacía en el sheet; se libera para el siguiente registro
      delete from fila_sheet where tabla = a ->> 'tabla' and registro_id = (a ->> 'id')::uuid;
    elsif (a ->> 'nueva')::boolean then
      insert into fila_sheet (tabla, registro_id, hoja, fila, escrito_en, creada_por_sistema)
      values (a ->> 'tabla', (a ->> 'id')::uuid, a ->> 'hoja', (a ->> 'fila')::int, now(), true)
      on conflict (tabla, registro_id) do update set hoja = excluded.hoja, fila = excluded.fila, escrito_en = now(),
        creada_por_sistema = true;
    else
      update fila_sheet set escrito_en = now() where tabla = a ->> 'tabla' and registro_id = (a ->> 'id')::uuid;
    end if;
    if a ->> 'tabla' in ('venta', 'cuota') and a ->> 'codigo' is not null and not (a ->> 'anulado')::boolean then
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
  update sheet_destino d set ultima_fila = greatest(d.ultima_fila, (p_plan -> 'ultima' ->> d.hoja)::int)
  where p_plan -> 'ultima' ? d.hoja;
  insert into sheet_escritura (accion, resultado, detalle)
  values ('escritura', 'ok', jsonb_build_object('registros', n, 'requests', jsonb_array_length(p_plan -> 'requests'),
                                                'avisos', p_plan -> 'avisos'));
  return n;
end $$;

-- ---------------------------------------------------------------- verificar releyendo el sheet
-- p_filas: {"<hoja>!<fila>": [valor de A, valor de B, ...]} tal como lo devuelve el sheet.
create function sheet_verificar(p_plan jsonb, p_filas jsonb) returns jsonb language plpgsql as $$
declare
  v_errores jsonb;
  v_res     text;
begin
  select coalesce(jsonb_agg(format('%s %s%s: se escribió %s y el sheet dice %s', a ->> 'hoja', e.key, a ->> 'fila',
                                   e.value, coalesce(p_filas -> ((a ->> 'hoja') || '!' || (a ->> 'fila')) -> sheet_indice(e.key), 'null'))), '[]')
    into v_errores
  from jsonb_array_elements(p_plan -> 'asignaciones') a, jsonb_each(a -> 'esperado') e
  where not sheet_igual(e.value, p_filas -> ((a ->> 'hoja') || '!' || (a ->> 'fila')) -> sheet_indice(e.key));
  v_res := case when jsonb_array_length(v_errores) = 0 then 'ok' else 'error' end;
  insert into sheet_escritura (accion, resultado, detalle)
  values ('verificacion', v_res, jsonb_build_object('filas', jsonb_array_length(p_plan -> 'asignaciones'),
                                                    'errores', (select coalesce(jsonb_agg(x), '[]') from (
                                                       select x from jsonb_array_elements(v_errores) x limit 50) y)));
  return jsonb_build_object('ok', v_res = 'ok', 'filas', jsonb_array_length(p_plan -> 'asignaciones'), 'errores', v_errores);
end $$;

-- Un fallo al escribir (Google rechazó el pedido, sin permiso, etc.) queda en la bitácora.
create function sheet_registrar_error(p_detalle jsonb) returns void language sql as $$
  insert into sheet_escritura (accion, resultado, detalle) values ('escritura', 'error', p_detalle)
$$;

-- ---------------------------------------------------------------- disparo automático
-- Con la cuenta de servicio de Google configurada (config.sheet_en_segundos = sí) la base llama a la
-- función sheet-sync en cuanto algo entra a la cola, y cada minuto si quedó algo pendiente.
alter table config add column sheet_en_segundos boolean not null default false;

create function sheet_disparar() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (cfg()).sheet_en_segundos and to_regnamespace('net') is not null
     and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token') then
    execute $q$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/sheet-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)$q$;
  end if;
  return null;
end $$;
create trigger sheet_pendiente_disparo after insert or update on sheet_pendiente
  for each statement execute function sheet_disparar();

do $$
declare f text;
begin
  foreach f in array array['sheet_tomar_turno()', 'sheet_soltar_turno()', 'sheet_planear(int)', 'sheet_confirmar(jsonb)',
    'sheet_verificar(jsonb,jsonb)', 'sheet_registrar_error(jsonb)', 'sheet_datos(text,uuid[])'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;
alter table sheet_columna enable row level security;
alter table sheet_turno enable row level security;
revoke all on sheet_columna, sheet_turno from anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and to_regnamespace('net') is not null then
    perform cron.schedule('sheet-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/sheet-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)
      where (select sheet_en_segundos from public.config) and exists (select 1 from public.sheet_pendiente)
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;

-- ---------------------------------------------------------------- verificación ida y vuelta (R-72)
-- El sistema no cuenta las cuotas sin factura que no están en el sheet (el plan del sheet lleva lo facturado).
create or replace function comparar_espejo() returns jsonb language plpgsql as $$
declare r jsonb := '{}';
begin
  with s as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n,
                    sum(a_usd(monto_neto, moneda, fecha_contrato)) m
             from public.venta where anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from carga.venta group by 1)
  select r || jsonb_build_object('ventas', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where s.n is distinct from h.n or abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;

  with s as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n,
                    sum(a_usd(q.monto_neto, v.moneda, v.fecha_contrato)) m
             from public.cuota q join public.venta v on v.id = q.venta_id
             where q.anulado_en is null and v.anulado_en is null
               -- R-72: una cuota sin factura vigente solo está en el sheet si ya venía de él
               and (exists (select 1 from public.comprobante cp where cp.id = q.comprobante_id and cp.anulado_en is null)
                    or exists (select 1 from public.fila_sheet f where f.tabla = 'cuota' and f.registro_id = q.id))
             group by 1),
       h as (select coalesce(lower(regexp_replace(codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(monto_neto) m
             from carga.cuota group by 1)
  select r || jsonb_build_object('cuotas', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where s.n is distinct from h.n or abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;

  with s as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(p.monto) m
             from public.pago p join public.cuota q on q.id = p.cuota_id join public.venta v on v.id = q.venta_id
             where p.anulado_en is null and q.anulado_en is null and v.anulado_en is null group by 1),
       h as (select coalesce(lower(regexp_replace(q.codigo_legacy, '\s', '', 'g')), '') k, count(*) n, sum(p.monto) m
             from carga.pago p join carga.cuota q on q.id = p.cuota_id group by 1)
  select r || jsonb_build_object('pagos', coalesce(jsonb_agg(jsonb_build_object('codigo', coalesce(s.k, h.k),
           'sistema', jsonb_build_object('n', s.n, 'monto', s.m), 'sheet', jsonb_build_object('n', h.n, 'monto', h.m)))
           filter (where abs(coalesce(s.m, 0) - coalesce(h.m, 0)) > 0.01), '[]'))
  into r from s full join h on h.k = s.k;
  return r;
end $$;
