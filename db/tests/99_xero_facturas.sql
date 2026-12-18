-- R-74: facturas emitidas → Xero (lo que se envía lo arma la base).
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000f9', 'admin-xf@manya.pe', 'admin');
select xero_guardar_conexion('t-1', 'Templates', '00000000-0000-0000-0000-0000000000f9', 'r-1', 'offline_access');
update xero_conexion set empresas = array[(select id from empresa where nombre = 'Templates')];
do $$
declare q uuid; c1 uuid; c2 uuid; c3 uuid; c0 uuid; p jsonb;
begin
  -- mientras el sheet sea la fuente (cargas R-71) no se encola nada
  update config set datos_desde_sheet = true;
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Templates'), 'factura', 'E001-9000', '2026-12-08') returning id into c0;
  assert not exists (select 1 from xero_documento where comprobante_id = c0), 'R-74 con el sheet como fuente no se envía';
  update config set datos_desde_sheet = false;
  select id into q from cuota where comprobante_id is null and anulado_en is null limit 1;
  -- factura de la empresa conectada: se encola
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Templates'), 'factura', 'E001-9001', '2026-12-08') returning id into c1;
  update cuota set comprobante_id = c1 where id = q;
  -- otra empresa y comanda: no se encolan
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Manya Media'), 'factura', 'E001-9002', '2026-12-08') returning id into c2;
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Templates'), 'comanda', 'C-1', '2026-12-08') returning id into c3;
  assert exists (select 1 from xero_documento where comprobante_id = c1), 'R-74 la factura se encola';
  assert not exists (select 1 from xero_documento where comprobante_id in (c2, c3)), 'R-74 otra empresa o comanda no';

  -- modo prueba: borrador con número PRUEBA-
  insert into xero_cuenta_venta (categoria_id, cuenta)
  select s.categoria_id, '704114' from cuota cq join venta v on v.id = cq.venta_id
  join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
  where cq.id = q on conflict do nothing;
  select f into p from jsonb_array_elements(xero_facturas_pendientes()) f where (f->>'documento')::bigint =
    (select id from xero_documento where comprobante_id = c1);
  assert p #>> '{factura,Status}' = 'DRAFT', 'R-74 en prueba va como borrador';
  assert p #>> '{factura,InvoiceNumber}' = 'PRUEBA-E001-9001', 'R-74 número de prueba';
  assert jsonb_array_length(p #> '{factura,LineItems}') = 1, 'R-74 una línea por cuota';
  assert p #>> '{factura,LineItems,0,AccountCode}' = '704114', 'R-74 cuenta de la categoría';
  assert (p #>> '{factura,LineItems,0,UnitAmount}')::numeric = (select round(monto_neto, 2) from cuota where id = q), 'R-74 neto de la cuota';

  -- fuera de prueba: aprobada con su número real
  update config set xero_modo_prueba = false;
  select f into p from jsonb_array_elements(xero_facturas_pendientes()) f where (f->>'documento')::bigint =
    (select id from xero_documento where comprobante_id = c1);
  assert p #>> '{factura,Status}' = 'AUTHORISED' and p #>> '{factura,InvoiceNumber}' = 'E001-9001', 'R-74 aprobada';
  assert p #>> '{factura,Reference}' = 'E001-9001', 'R-74 la referencia es el número de la factura';

  -- enviado no se vuelve a enviar
  perform xero_documento_resultado((select id from xero_documento where comprobante_id = c1), true, 'x-1', 'E001-9001', 'AUTHORISED', null);
  assert not exists (select 1 from jsonb_array_elements(xero_facturas_pendientes()) f
                     where (f->>'documento')::bigint = (select id from xero_documento where comprobante_id = c1)), 'R-74 nada se envía dos veces';

  -- anulada y registrada de nuevo con el mismo número: en Xero va como E001-9001-1, con la referencia legal
  q := (select id from cuota where comprobante_id = c1 limit 1);
  update comprobante set creado_en = now() - interval '1 hour' where id = c1;
  perform anular('comprobante', c1, 'registrada incompleta');
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Templates'), 'factura', 'E001-9001', '2026-12-08') returning id into c2;
  update cuota set comprobante_id = c2 where id = q;
  select f into p from jsonb_array_elements(xero_facturas_pendientes(100000)) f where (f->>'documento')::bigint =
    (select id from xero_documento where comprobante_id = c2);
  assert p #>> '{factura,InvoiceNumber}' = 'E001-9001-1', format('R-74 versión en Xero: %s', p #>> '{factura,InvoiceNumber}');
  assert p #>> '{factura,Reference}' = 'E001-9001', 'R-74 la referencia es el número legal';
end $$;

-- Templates y Manya Media en la misma organización: Manya Media se envía con el prefijo "MM "
update config set xero_modo_prueba = true;
update empresa set prefijo_sheet = 'MM ' where nombre = 'Manya Media';
update xero_conexion set empresas = (select array_agg(id) from empresa);
do $$
declare q uuid; c uuid; p jsonb;
begin
  select id into q from cuota where comprobante_id is null and anulado_en is null limit 1;
  insert into comprobante (empresa_id, tipo, serie_numero, fecha_emision) values
    ((select id from empresa where nombre = 'Manya Media'), 'factura', 'E001-9003', '2026-12-08') returning id into c;
  update cuota set comprobante_id = c where id = q;
  select f into p from jsonb_array_elements(xero_facturas_pendientes(50)) f
  where (f->>'documento')::bigint = (select id from xero_documento where comprobante_id = c);
  assert p is not null, 'R-74 Manya Media se encola cuando está en la organización';
  assert p #>> '{factura,InvoiceNumber}' = 'PRUEBA-MM E001-9003', format('R-74 prefijo MM: %s', p #>> '{factura,InvoiceNumber}');
end $$;
