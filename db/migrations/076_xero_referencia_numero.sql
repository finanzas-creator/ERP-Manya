-- 076 · En Xero la referencia de la factura es su número (como se registraban a mano), no "ERP · contrato";
-- el contrato sigue en la descripción de cada línea. R-74.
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
    order by d.id limit p_limite
  ) x(f);
$$;
