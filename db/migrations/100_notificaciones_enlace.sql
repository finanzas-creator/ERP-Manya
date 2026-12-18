-- 100 · Notificaciones (R-89, R-91): "comisiones por aprobar" abre directo la pestaña Comisiones de ese mes.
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
    union all
    -- R-91: del 1 al 5, registrar los cobros y costos de proveedor del mes anterior antes del cierre de comisiones
    select 'comisiones_cobros', 'Antes del 5: registra los cobros de ' || mes_nombre(m.anterior),
           'El día 5 se calculan las comisiones de ' || mes_nombre(m.anterior) || ' con lo que esté registrado: '
             || 'todos los cobros (con su fecha real de pago) y los costos de proveedor de cada venta.', '/cobranza'
    from (select (date_trunc('month', (now() at time zone 'America/Lima')::date) - interval '1 month')::date as anterior,
                 extract(day from (now() at time zone 'America/Lima'))::int as dia) m
    where m.dia <= 5
    union all
    -- R-91: cierres por aprobar (Gerencia)
    select 'comisiones_aprobar', 'Comisiones de ' || mes_nombre(u.periodo) || ' por aprobar',
           count(*) || ' persona(s) · USD ' || to_char(sum(u.monto_usd), 'FM999G990D00'),
           '/costos?pestana=comisiones&mes=' || u.periodo
    from v_comision_pago_usd u where u.estado = 'por_aprobar'
    group by u.periodo
  ) a
  where (select app_rol()) in ('admin', 'tesoreria')
$$;
