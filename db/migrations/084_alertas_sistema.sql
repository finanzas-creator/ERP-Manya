-- 084 · Alertas del sistema (R-89): lo que no llegó a su destino, para que Administración lo vea y lo resuelva.
create function alertas_sistema() returns table (tipo text, titulo text, detalle text, enlace text)
language sql stable security definer set search_path = public as $$
  select * from (
    -- factura o bill que no entró a Xero (agotó sus reintentos o sigue fallando)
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
    select 'sheet', 'El sheet no se actualizó', coalesce(e.detalle ->> 'error', e.detalle::text), '/configuracion/integraciones'
    from (select distinct on (accion) * from sheet_escritura where en > now() - interval '1 day' order by accion, en desc) e
    where e.resultado <> 'ok'
    union all
    select 'nubefact', 'Nubefact no respondió: ' || c.serie_numero, 'Ábrelo en Facturación y usa "Verificar en Nubefact" (no lo emitas de nuevo).', '/facturacion'
    from comprobante c where c.nubefact_estado = 'pendiente' and c.anulado_en is null and c.creado_en < now() - interval '2 minutes'
  ) a
  where (select app_rol()) in ('admin', 'tesoreria')
$$;
grant execute on function alertas_sistema() to authenticated;
