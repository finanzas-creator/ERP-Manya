-- 078 · Facturación electrónica con Nubefact (R-86).
-- La base arma el comprobante y el archivo TXT que pide Nubefact (los montos salen de las cuotas: una sola verdad);
-- la función del servidor `nubefact` lo envía con la ruta y el token de la empresa y devuelve el resultado.

-- ---------------------------------------------------------------- series electrónicas
alter table serie_comprobante add column electronica boolean not null default false;   -- R-86: se emite por Nubefact
alter table serie_comprobante add column inicio int not null default 1 check (inicio >= 1); -- primer número de la serie

create or replace view v_serie_comprobante with (security_invoker = true) as
select s.id, s.empresa_id, e.nombre as empresa, s.tipo, s.serie, s.activo,
       greatest(coalesce(max(substring(c.serie_numero from '-(\d+)$')::int), 0) + 1, s.inicio) as siguiente_numero,
       s.serie || '-' || greatest(coalesce(max(substring(c.serie_numero from '-(\d+)$')::int), 0) + 1, s.inicio) as siguiente,
       s.electronica, s.inicio
from serie_comprobante s
join empresa e on e.id = s.empresa_id
left join comprobante c on c.empresa_id = s.empresa_id and c.tipo = s.tipo
  and c.serie_numero like s.serie || '-%' and c.anulado_en is null
group by s.id, e.nombre;

-- ---------------------------------------------------------------- estado electrónico del comprobante (hechos de Nubefact)
alter table comprobante
  add column nubefact_estado     text check (nubefact_estado in ('pendiente', 'emitido', 'error')),  -- nulo = no electrónico
  add column nubefact_envio      text,          -- el TXT enviado (lo que se imprimió: descripción, montos, detracción)
  add column nubefact_enlace     text,          -- enlace único de Nubefact
  add column nubefact_sunat      boolean,       -- aceptada por SUNAT (según la última respuesta)
  add column nubefact_respuesta  jsonb,         -- respuesta de Nubefact (sin los archivos)
  add column nubefact_error      text;

-- Texto seguro para el TXT: sin palotes ni saltos de línea, recortado.
create function nubefact_texto(t text, largo int default 250) returns text language sql immutable as $$
  select left(regexp_replace(regexp_replace(coalesce(t, ''), '[|\r\n\t]+', ' ', 'g'), '\s+', ' ', 'g'), largo)
$$;
create function nubefact_num(n numeric, decimales int default 2) returns text language sql immutable as $$
  select trim(to_char(round(n, decimales), 'FM999999999990.' || repeat('0', decimales)))
$$;
create function nubefact_fecha(d date) returns text language sql immutable as $$ select to_char(d, 'DD-MM-YYYY') $$;

-- ---------------------------------------------------------------- 1) preparar: crea el comprobante y su TXT
create function nubefact_preparar(
  p_empresa smallint, p_tipo tipo_comprobante, p_serie text, p_cuotas uuid[], p_montos numeric[],
  p_descripciones text[], p_fecha_limite date, p_pct_detraccion numeric, p_razon_social uuid
) returns jsonb language plpgsql as $$
declare s v_serie_comprobante; hoy date := (now() at time zone 'America/Lima')::date; cid uuid; v_serie_numero text;
        rs razon_social; pct_igv numeric; mon moneda; tc numeric; det numeric; lineas text := ''; txt text;
        v_gravada numeric := 0; v_igv numeric := 0; v_total numeric := 0; q record; i int := 0; v_ruc text;
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then
    raise exception 'R-86: solo Administrador o Tesorería emiten comprobantes';
  end if;
  if p_tipo not in ('factura', 'boleta') then raise exception 'R-86: por Nubefact se emiten facturas y boletas'; end if;
  -- el número: el siguiente de la serie, sin saltos ni duplicados aunque emitan dos personas a la vez
  perform pg_advisory_xact_lock(hashtext('nubefact:' || p_empresa || ':' || p_tipo || ':' || p_serie));
  select * into s from v_serie_comprobante where empresa_id = p_empresa and tipo = p_tipo and serie = p_serie and activo;
  if s.id is null or not s.electronica then raise exception 'R-86: la serie % no es electrónica en esta empresa', p_serie; end if;
  if p_tipo = 'factura' and p_serie !~ '^F' then raise exception 'R-86: la serie de facturas debe empezar con F'; end if;
  if p_tipo = 'boleta' and p_serie !~ '^B' then raise exception 'R-86: la serie de boletas debe empezar con B'; end if;
  v_serie_numero := s.siguiente;

  select * into rs from razon_social where id = p_razon_social and anulado_en is null;
  if rs.id is null then raise exception 'R-86: elige la razón social a la que se emite'; end if;
  if p_tipo = 'factura' and (rs.tipo_documento <> 'RUC' or coalesce(trim(rs.direccion_fiscal), '') = '') then
    raise exception 'R-86: una factura necesita RUC y dirección fiscal de la razón social (búscala por RUC)';
  end if;

  select min(v.pct_igv), max(v.pct_igv), min(v.moneda::text)::moneda, count(distinct v.moneda)
    into pct_igv, det, mon, i
  from cuota c join venta v on v.id = c.venta_id where c.id = any(p_cuotas);
  if i <> 1 then raise exception 'R-86: las cuotas deben ser de la misma moneda'; end if;
  if pct_igv <> det or pct_igv <= 0 then
    raise exception 'R-86: por ahora la integración emite solo con IGV 18%%; este comprobante emítelo en Nubefact y regístralo a mano';
  end if;

  cid := emitir_comprobante_montos(p_empresa, p_tipo, v_serie_numero, hoy, p_cuotas, p_montos, p_fecha_limite, p_pct_detraccion,
                                   p_razon_social);

  -- líneas (una por cuota, en el orden elegido) con la descripción que va impresa
  i := 0;
  for q in select c.id, c.monto_neto, s2.nombre as servicio, c.concepto, v.descripcion, v.pct_igv
           from unnest(p_cuotas) with ordinality u(id, n) join cuota c on c.id = u.id join venta v on v.id = c.venta_id
           join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s2 on s2.id = sc.servicio_id
           order by u.n loop
    i := i + 1;
    declare d text := nubefact_texto(coalesce(nullif(trim(p_descripciones[i]), ''),
                                              q.servicio || coalesce(' - ' || nullif(trim(q.descripcion), ''), ' - ' || q.concepto)));
            m numeric := round(q.monto_neto, 2); g numeric := round(q.monto_neto * q.pct_igv, 2);
    begin
      lineas := lineas || format(E'item|ZZ|%s|%s|1|%s|%s||%s|1|%s|%s|false|||%s|\n',
        lpad(i::text, 3, '0'), d, nubefact_num(m), nubefact_num(m + g), nubefact_num(m), nubefact_num(g), nubefact_num(m + g), '');
      v_gravada := v_gravada + m; v_igv := v_igv + g; v_total := v_total + m + g;
    end;
  end loop;

  select pct_detraccion into det from comprobante where id = cid;
  tc := case when mon = 'PEN' then 1 else (select venta from tipo_cambio_sunat where fecha <= hoy order by fecha desc limit 1) end;
  if mon <> 'PEN' and tc is null then raise exception 'R-86: falta el tipo de cambio SUNAT del día'; end if;

  txt := concat_ws(E'\n',
    'operacion|generar_comprobante|',
    'tipo_de_comprobante|' || case p_tipo when 'factura' then 1 else 2 end || '|',
    'serie|' || p_serie || '|',
    'numero|' || substring(v_serie_numero from '-(\d+)$') || '|',
    'sunat_transaction|' || case when det > 0 then 30 else 1 end || '|',
    'cliente_tipo_de_documento|' || case rs.tipo_documento when 'RUC' then '6' when 'DNI' then '1' when 'CE' then '4'
                                         when 'PASAPORTE' then '7' else '0' end || '|',
    'cliente_numero_de_documento|' || coalesce(rs.numero, '-') || '|',
    'cliente_denominacion|' || nubefact_texto(rs.nombre, 100) || '|',
    'cliente_direccion|' || nubefact_texto(rs.direccion_fiscal, 100) || '|',
    'cliente_email||', 'cliente_email_1||', 'cliente_email_2||',
    'fecha_de_emision|' || nubefact_fecha(hoy) || '|',
    'fecha_de_vencimiento|' || coalesce(nubefact_fecha(p_fecha_limite), '') || '|',
    'moneda|' || case mon when 'PEN' then 1 else 2 end || '|',
    'tipo_de_cambio|' || case when mon = 'PEN' then '' else nubefact_num(tc, 3) end || '|',
    'porcentaje_de_igv|' || nubefact_num(pct_igv * 100) || '|',
    'descuento_global||', 'total_descuento||', 'total_anticipo||',
    'total_gravada|' || nubefact_num(v_gravada) || '|',
    'total_inafecta||', 'total_exonerada||',
    'total_igv|' || nubefact_num(v_igv) || '|',
    'total_gratuita||', 'total_otros_cargos||',
    'total|' || nubefact_num(v_total) || '|',
    'percepcion_tipo||', 'percepcion_base_imponible||', 'total_percepcion||', 'total_incluido_percepcion||',
    'detraccion|' || (det > 0)::text || '|',
    case when det > 0 then concat_ws(E'\n',
      'detraccion_tipo|20|',                                                     -- 022 otros servicios empresariales
      'detraccion_total|' || nubefact_num(round(v_total * det * tc, 2)) || '|',   -- en soles (SUNAT)
      'detraccion_porcentaje|' || nubefact_num(det * 100, 5) || '|',
      'medio_de_pago_detraccion|1|') end,                                       -- 001 depósito en cuenta
    'observaciones||',
    'documento_que_se_modifica_tipo||', 'documento_que_se_modifica_serie||', 'documento_que_se_modifica_numero||',
    'tipo_de_nota_de_credito||', 'tipo_de_nota_de_debito||',
    'enviar_automaticamente_a_la_sunat|true|',
    'enviar_automaticamente_al_cliente|false|',                                 -- R-86: nunca correo al cliente
    'condiciones_de_pago|' || case when p_fecha_limite is not null then 'CRÉDITO' else 'CONTADO' end || '|',
    'medio_de_pago||', 'placa_vehiculo||', 'orden_compra_servicio||',
    'formato_de_pdf|A4|',
    'generado_por_contingencia||');
  txt := txt || E'\n' || rtrim(lineas, E'\n');
  if p_fecha_limite is not null then
    txt := txt || E'\n' || 'venta_al_credito|1|' || nubefact_fecha(p_fecha_limite) || '|'
           || nubefact_num(v_total - round(v_total * det, 2)) || '|';
  end if;

  update comprobante set nubefact_estado = 'pendiente', nubefact_envio = txt where id = cid;
  select e.ruc into v_ruc from empresa e where id = p_empresa;
  return jsonb_build_object('comprobante', cid, 'ruc', v_ruc, 'serie_numero', v_serie_numero, 'txt', txt);
end $$;

-- ---------------------------------------------------------------- 2) resultado de Nubefact
create function nubefact_resultado(p_comprobante uuid, p_ok boolean, p_respuesta jsonb, p_error text,
                                   p_pdf text default null, p_xml text default null) returns void
language plpgsql as $$
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then raise exception 'R-86: sin permiso'; end if;
  if p_ok then
    update comprobante set nubefact_estado = 'emitido', nubefact_error = null, nubefact_respuesta = p_respuesta,
           nubefact_enlace = p_respuesta ->> 'enlace',
           nubefact_sunat = (p_respuesta ->> 'aceptada_por_sunat')::boolean,
           archivo_pdf = coalesce(p_pdf, archivo_pdf), archivo_xml = coalesce(p_xml, archivo_xml)
    where id = p_comprobante and nubefact_estado is not null;
  else
    -- R-86: rechazado por Nubefact: el comprobante no existe para SUNAT; se anula y sus cuotas vuelven a por facturar
    update comprobante set nubefact_estado = 'error', nubefact_error = left(p_error, 1000), nubefact_respuesta = p_respuesta
    where id = p_comprobante and nubefact_estado = 'pendiente';
    perform anular('comprobante', p_comprobante, left('R-86: Nubefact no lo emitió: ' || coalesce(p_error, 'sin detalle'), 500));
  end if;
end $$;

grant execute on function nubefact_preparar(smallint, tipo_comprobante, text, uuid[], numeric[], text[], date, numeric, uuid),
  nubefact_resultado(uuid, boolean, jsonb, text, text, text) to authenticated;

-- ---------------------------------------------------------------- Xero: solo lo emitido (R-74, R-86)
create or replace function xero_facturas_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(f order by f->>'documento'), '[]'::jsonb) from (
    select jsonb_build_object(
      'documento', d.id,
      'ruc', rs.numero,
      'contacto', coalesce(rs.nombre, cl.razon_social),
      'factura', jsonb_build_object(
        'Type', 'ACCREC',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'InvoiceNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || coalesce(em.prefijo_sheet, '') || c.serie_numero,
        'Reference', case when cfg.xero_modo_prueba then 'PRUEBA ' else '' end || coalesce(em.prefijo_sheet, '') || c.serie_numero,   -- R-74
        'Date', c.fecha_emision,
        'DueDate', coalesce(c.fecha_limite, c.fecha_emision),
        'CurrencyCode', v1.moneda,
        'LineAmountTypes', 'Exclusive',
        'LineItems', (select jsonb_agg(jsonb_build_object(
            'Description', s.nombre || coalesce(' · ' || q.concepto, '') || ' · ' || coalesce(v.codigo_legacy, v.codigo),
            'Quantity', 1,
            'UnitAmount', round(q.monto_neto, 2),
            'AccountCode', coalesce(xs.cuenta, xc.cuenta),
            'TaxType', case when v.pct_igv > 0 then cfg.xero_impuesto_igv else cfg.xero_impuesto_sin_igv end)
            order by v.fecha_contrato, q.orden)
          from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          left join xero_cuenta_venta xs on xs.servicio_id = s.id
          left join xero_cuenta_venta xc on xc.categoria_id = s.categoria_id
          where q.comprobante_id = c.id and q.anulado_en is null)),
      'sin_cuenta', (select string_agg(distinct s.nombre, ', ') from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          where q.comprobante_id = c.id and q.anulado_en is null
            and not exists (select 1 from xero_cuenta_venta x where x.servicio_id = s.id or x.categoria_id = s.categoria_id))
    ) f
    from xero_documento d join comprobante c on c.id = d.comprobante_id
    left join empresa em on em.id = c.empresa_id
    cross join config cfg
    left join razon_social rs on rs.id = c.razon_social_id
    cross join lateral (select v.* from cuota q join venta v on v.id = q.venta_id
                        where q.comprobante_id = c.id order by q.orden limit 1) v1
    join servicio_contratado sc1 on sc1.id = v1.servicio_contratado_id join cliente cl on cl.id = sc1.cliente_id
    where d.estado in ('pendiente', 'error') and d.intentos < 5 and c.anulado_en is null
      and coalesce(c.nubefact_estado, 'emitido') = 'emitido'   -- R-86: lo electrónico, solo ya emitido
    order by d.id limit p_limite
  ) x(f);
$$;
