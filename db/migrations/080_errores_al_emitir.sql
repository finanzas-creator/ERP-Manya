-- 080 · Prevención de errores humanos al registrar o emitir un comprobante (R-87).
-- (b) un comprobante ya emitido en SUNAT no usa una serie electrónica (solo Nubefact la asigna: nubefact_preparar
--     marca la transacción); (c) número normalizado con forma SERIE-NÚMERO; (d) fecha de emisión no futura.
create function normalizar_serie_numero(p text) returns text language sql immutable as $$
  select case when m is null then upper(regexp_replace(coalesce(p, ''), '\s', '', 'g'))
              else m[1] || '-' || (m[2]::bigint)::text end
  from (select regexp_match(upper(regexp_replace(coalesce(p, ''), '\s', '', 'g')), '^([A-Z0-9]{4})-0*([0-9]{1,8})$') m) x
$$;

create or replace function emitir_comprobante_montos(
  p_empresa smallint, p_tipo tipo_comprobante, p_serie_numero text, p_fecha_emision date,
  p_cuotas uuid[], p_montos numeric[], p_fecha_limite date default null, p_pct_detraccion numeric default null,
  p_razon_social uuid default null
) returns uuid language plpgsql as $$
declare q cuota; m numeric; cid uuid; excede text; sn text := normalizar_serie_numero(p_serie_numero);
begin
  if p_tipo <> 'comanda' then
    -- R-87 (c): forma SERIE-NÚMERO
    if sn !~ '^[A-Z0-9]{4}-[1-9][0-9]{0,7}$' then
      raise exception 'R-87: el número debe tener la forma SERIE-NÚMERO, por ejemplo E001-4424 (escribiste "%")', p_serie_numero;
    end if;
    -- R-87 (b): las series electrónicas solo las asigna Nubefact
    if coalesce(current_setting('manya.nubefact', true), '') <> '1' and exists (
         select 1 from serie_comprobante s where s.empresa_id = p_empresa and s.tipo = p_tipo and s.electronica
           and s.serie = split_part(sn, '-', 1)) then
      raise exception 'R-87: % es una serie de Nubefact: un comprobante ya emitido en SUNAT no puede usarla (revisa el número o elige "Emitir ahora en Nubefact")', split_part(sn, '-', 1);
    end if;
  end if;
  -- R-87 (d): no hay comprobantes del futuro
  if p_fecha_emision > (now() at time zone 'America/Lima')::date then
    raise exception 'R-87: la fecha de emisión no puede ser futura';
  end if;
  -- R-24: se emite a una razón social del cliente; obligatoria si el cliente tiene alguna registrada
  if p_tipo <> 'comanda' and p_razon_social is null and exists (
       select 1 from razon_social r
       where r.anulado_en is null and r.cliente_id in (
         select sc.cliente_id from cuota c join venta v on v.id = c.venta_id
         join servicio_contratado sc on sc.id = v.servicio_contratado_id where c.id = any(p_cuotas))) then
    raise exception 'R-24: elige la razón social a la que se emite el comprobante';
  end if;
  if p_montos is not null and coalesce(array_length(p_montos, 1), 0) <> coalesce(array_length(p_cuotas, 1), 0) then
    raise exception 'R-85: cada cuota necesita su monto a facturar';
  end if;
  for i in 1 .. coalesce(array_length(p_cuotas, 1), 0) loop
    m := p_montos[i];
    continue when m is null;
    select * into q from cuota where id = p_cuotas[i] and anulado_en is null for update;
    if q.id is null then raise exception 'R-85: la cuota no existe o está anulada'; end if;
    if m <= 0 then raise exception 'R-85: el monto a facturar debe ser mayor que cero'; end if;
    if m > q.monto_neto + 0.005 then
      raise exception 'R-85: no se puede facturar más que la cuota (% sin IGV)', q.monto_neto;
    end if;
    if m < q.monto_neto - 0.005 then
      if exists (select 1 from pago where cuota_id = q.id and anulado_en is null) then
        raise exception 'R-85: la cuota "%" tiene pagos; no se divide', q.concepto;
      end if;
      update cuota set monto_neto = m where id = q.id;
      insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite)
      values (q.venta_id, (select max(orden) + 1 from cuota where venta_id = q.venta_id),
              case when q.concepto like '% (saldo)' then q.concepto else q.concepto || ' (saldo)' end,
              q.monto_neto - m, q.fecha_limite);
    end if;
  end loop;

  cid := emitir_comprobante(p_empresa, p_tipo, case when p_tipo = 'comanda' then p_serie_numero else sn end,
                            p_fecha_emision, p_cuotas, p_fecha_limite, p_pct_detraccion);
  if p_razon_social is not null then
    update comprobante set razon_social_id = p_razon_social where id = cid;   -- R-24
  end if;

  -- R-85: lo facturado de una venta nunca supera su monto neto (tolerancia de redondeo de R-33)
  select v.codigo into excede
  from venta v
  join lateral (select coalesce(sum(c.monto_neto), 0) as facturado from cuota c
                where c.venta_id = v.id and c.anulado_en is null and comprobante_vigente(c.comprobante_id)) f on true
  where v.id in (select venta_id from cuota where id = any(p_cuotas))
    and a_usd(f.facturado - v.monto_neto, v.moneda, v.fecha_contrato) > tolerancia_usd(a_usd(v.monto_neto, v.moneda, v.fecha_contrato))
  limit 1;
  if excede is not null then
    raise exception 'R-85: con este comprobante lo facturado de la venta % supera el monto del contrato', excede;
  end if;
  return cid;
end $$;

-- nubefact_preparar marca su transacción para poder usar la serie electrónica (R-87 b)
create or replace function nubefact_preparar(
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

  perform set_config('manya.nubefact', '1', true);   -- R-87 (b): la serie electrónica la asigna Nubefact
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

  perform set_config('manya.nubefact', '', true);
  update comprobante set nubefact_estado = 'pendiente', nubefact_envio = txt where id = cid;
  select e.ruc into v_ruc from empresa e where id = p_empresa;
  return jsonb_build_object('comprobante', cid, 'ruc', v_ruc, 'serie_numero', v_serie_numero, 'txt', txt);
end $$;

