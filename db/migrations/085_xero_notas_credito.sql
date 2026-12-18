-- 085 · Notas de crédito a Xero (R-90): Credit Note aplicada a su factura, con el prefijo de la empresa ("MM ").
create table xero_nota (
  id                 bigint generated always as identity primary key,
  nota_credito_id    uuid not null unique,              -- nota_credito.id (sin FK, como xero_documento: la carga R-71 recrea las notas)
  estado             text not null default 'pendiente'
                     check (estado in ('pendiente', 'enviado', 'error', 'por_anular', 'anulado')),
  xero_id            text,
  xero_numero        text,
  aplicada           boolean not null default false,
  aplicacion_error   text,
  intentos           smallint not null default 0,
  ultimo_error       text,
  creado_en          timestamptz not null default now(),
  enviado_en         timestamptz
);
alter table xero_nota enable row level security;
create policy lectura on xero_nota for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on xero_nota to authenticated;

-- se encola desde ahora: notas a comprobantes de una empresa llevada en Xero (con el sistema como fuente)
create function xero_encolar_nota() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not (cfg()).datos_desde_sheet and exists (
         select 1 from comprobante c join xero_conexion x on x.id = 1 and c.empresa_id = any(x.empresas)
         where c.id = new.comprobante_id and c.tipo in ('factura', 'boleta')) then
      insert into xero_nota (nota_credito_id) values (new.id) on conflict do nothing;
    end if;
  elsif new.anulado_en is not null and old.anulado_en is null then   -- R-90: anular la nota la anula en Xero
    update xero_nota set estado = case when estado = 'enviado' then 'por_anular' else 'anulado' end, intentos = 0, ultimo_error = null
    where nota_credito_id = new.id;
  end if;
  return null;
end $$;
create trigger nota_credito_xero after insert or update of anulado_en on nota_credito
  for each row execute function xero_encolar_nota();

-- notas listas para enviar: su factura ya está en Xero
create function xero_notas_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(f), '[]'::jsonb) from (
    select jsonb_build_object(
      'nota', xn.id,
      'ruc', rs.numero,
      'contacto', coalesce(rs.nombre, cl.razon_social),
      'factura_xero_id', d.xero_id,
      'total', round(n.monto_neto * (1 + v1.pct_igv), 2),
      'credito', jsonb_build_object(
        'Type', 'ACCRECCREDIT',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'CreditNoteNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || coalesce(em.prefijo_sheet, '') || n.serie_numero,
        'Reference', coalesce(em.prefijo_sheet, '') || c.serie_numero,
        'Date', n.fecha_emision,
        'CurrencyCode', v1.moneda,
        'LineAmountTypes', 'Exclusive',
        'LineItems', jsonb_build_array(jsonb_build_object(
          'Description', 'Nota de crédito ' || n.serie_numero || ' a ' || c.serie_numero || ' · ' || m.nombre
                         || coalesce(' · ' || nullif(trim(n.descripcion), ''), ''),
          'Quantity', 1,
          'UnitAmount', round(n.monto_neto, 2),
          'AccountCode', (select coalesce(xs.cuenta, xc.cuenta) from servicio s
                          left join xero_cuenta_venta xs on xs.servicio_id = s.id
                          left join xero_cuenta_venta xc on xc.categoria_id = s.categoria_id
                          where s.id = sc1.servicio_id limit 1),
          'TaxType', case when v1.pct_igv > 0 then cfg.xero_impuesto_igv else cfg.xero_impuesto_sin_igv end))
      )) f
    from xero_nota xn
    join nota_credito n on n.id = xn.nota_credito_id
    join comprobante c on c.id = n.comprobante_id
    join xero_documento d on d.comprobante_id = c.id and d.estado = 'enviado' and d.xero_id is not null
    join motivo_nota_credito m on m.codigo = n.motivo_codigo
    left join empresa em on em.id = c.empresa_id
    left join razon_social rs on rs.id = c.razon_social_id
    cross join config cfg
    cross join lateral (select v.* from cuota q join venta v on v.id = q.venta_id
                        where q.comprobante_id = c.id order by q.orden limit 1) v1
    join servicio_contratado sc1 on sc1.id = v1.servicio_contratado_id join cliente cl on cl.id = sc1.cliente_id
    where xn.estado in ('pendiente', 'error') and xn.intentos < 5 and n.anulado_en is null
    order by xn.id limit p_limite
  ) x
$$;

create function xero_nota_resultado(p_nota bigint, p_ok boolean, p_xero_id text, p_numero text, p_aplicada boolean,
                                    p_aplicacion_error text, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_nota set intentos = intentos + 1,
    estado = case when p_ok then 'enviado' else 'error' end,
    xero_id = coalesce(p_xero_id, xero_id), xero_numero = coalesce(p_numero, xero_numero),
    aplicada = coalesce(p_aplicada, aplicada), aplicacion_error = left(p_aplicacion_error, 500),
    ultimo_error = case when p_ok then null else left(p_error, 500) end,
    enviado_en = case when p_ok then now() else enviado_en end
  where id = p_nota
$$;

create function xero_notas_por_anular(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('nota', id, 'xero_id', xero_id, 'numero', xero_numero)), '[]'::jsonb)
  from (select * from xero_nota where estado = 'por_anular' and intentos < 5 order by id limit p_limite) x
$$;

create function xero_nota_anulada(p_nota bigint, p_ok boolean, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_nota set intentos = case when p_ok then 0 else intentos + 1 end,
    estado = case when p_ok then 'anulado' else estado end,
    ultimo_error = case when p_ok then null else left(p_error, 500) end
  where id = p_nota
$$;

revoke all on function xero_notas_pendientes(int), xero_nota_resultado(bigint, boolean, text, text, boolean, text, text),
  xero_notas_por_anular(int), xero_nota_anulada(bigint, boolean, text) from public, anon, authenticated;

-- R-89: las notas que no llegaron a Xero o no se pudieron aplicar, en las alertas
create or replace function alertas_sistema() returns table (tipo text, titulo text, detalle text, enlace text)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'xero_documento', 'No llegó a Xero: ' || coalesce(case when d.documento_recibido_id is not null then 'bill ' end, 'factura ')
             || coalesce(c.serie_numero, r.serie_numero, ''),
           case when d.ultimo_error ilike '%must be unique%' then 'Xero ya tiene una factura con ese número.'
                when d.ultimo_error ilike '%cuenta de ingreso%' then 'Falta asignar la cuenta contable del servicio en Xero.'
                else coalesce(d.ultimo_error, '') end,
           '/configuracion/integraciones'
    from xero_documento d left join comprobante c on c.id = d.comprobante_id left join documento_recibido r on r.id = d.documento_recibido_id
    where d.estado = 'error' and d.intentos >= 2
    union all
    select 'xero_adjunto', 'El PDF no se adjuntó en Xero: ' || coalesce(c.serie_numero, ''), coalesce(d.adjunto_error, ''), '/facturacion'
    from xero_documento d join comprobante c on c.id = d.comprobante_id
    where d.adjunto_intentos >= 5 and d.adjunto_error is not null
    union all
    select 'xero_pago', 'Un cobro o pago no llegó a Xero', coalesce(x.ultimo_error, ''), '/configuracion/integraciones'
    from xero_pago x where x.estado = 'error' and x.intentos >= 2
    union all
    select 'xero_nota', 'La nota de crédito ' || n.serie_numero || ' no llegó a Xero', coalesce(xn.ultimo_error, ''), '/facturacion'
    from xero_nota xn join nota_credito n on n.id = xn.nota_credito_id where xn.estado = 'error' and xn.intentos >= 2
    union all
    select 'xero_nota_aplicar', 'Aplica en Xero la nota de crédito ' || n.serie_numero,
           'Su factura ya no tenía saldo en Xero: aplícala allá como reembolso o a otra factura.', '/facturacion'
    from xero_nota xn join nota_credito n on n.id = xn.nota_credito_id
    where xn.estado = 'enviado' and not xn.aplicada and xn.aplicacion_error is not null
    union all
    select 'sheet', 'El sheet no se actualizó', coalesce(e.detalle ->> 'error', e.detalle::text), '/configuracion/integraciones'
    from (select distinct on (accion) * from sheet_escritura where en > now() - interval '1 day' order by accion, en desc) e
    where e.resultado <> 'ok'
    union all
    select 'nubefact', 'Nubefact no respondió: ' || c.serie_numero, 'Ábrelo en Facturación y usa "Verificar en Nubefact" (no lo emitas de nuevo).', '/facturacion'
    from comprobante c where c.nubefact_estado = 'pendiente' and c.anulado_en is null and c.creado_en < now() - interval '2 minutes'
  ) a
  where (select app_rol()) in ('admin', 'tesoreria')
$$;

-- R-90: el cron también despierta la sincronización cuando hay notas por enviar o anular
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and to_regnamespace('net') is not null then
    perform cron.schedule('xero-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)
      where (exists (select 1 from public.xero_documento where estado in ('pendiente', 'error', 'por_anular') and intentos < 5)
             or exists (select 1 from public.xero_nota where estado in ('pendiente', 'error', 'por_anular') and intentos < 5)   -- R-90
             or jsonb_array_length(public.xero_adjuntos_pendientes(1)) > 0
             or jsonb_array_length(public.xero_pago_adjuntos_pendientes(1)) > 0   -- R-78: constancias al bill
             or exists (select 1 from public.xero_pago x join public.xero_documento d
                          on d.comprobante_id = x.comprobante_id
                          or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED')))
             -- R-78: cada 5 minutos, si un cobro o pago espera a que aprueben su documento en Xero, se pregunta si ya se aprobó
             or (extract(minute from now())::int % 5 = 0
                 and exists (select 1 from public.xero_pago x join public.xero_documento d
                               on d.comprobante_id = x.comprobante_id
                               or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                             where x.intentos < 5 and x.estado in ('pendiente', 'error') and d.estado = 'enviado'
                               and d.xero_estado in ('DRAFT', 'SUBMITTED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
