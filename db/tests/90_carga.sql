-- R-71: la recarga desde el sheet conserva lo que solo vive en el ERP y rechaza cargas incompletas

do $$
declare t text; r jsonb;
begin
  -- "el sheet": copia de los datos actuales en el esquema de carga
  perform preparar_carga();
  foreach t in array tablas_carga() loop
    execute format('insert into carga.%I overriding system value select * from public.%I', t, t);
  end loop;
  -- lo que se registra solo en el ERP
  update empresa set direccion_fiscal = 'Av. Uno 123' where id = 1;
  -- R-72: códigos del sheet y servicios desactivados viven solo en el ERP (el sheet no los trae)
  update categoria set codigo_sheet = 'UX_UI' where nombre = 'UX/UI';
  update empresa set prefijo_sheet = 'MM ' where id = 2;
  update servicio set activo = false where id = (select min(id) from servicio);
  update carga.categoria set codigo_sheet = null;
  update carga.empresa set prefijo_sheet = '';
  update carga.servicio set activo = true;
  update cuenta_bancaria set numero = '193-1', cci = '002193' where nombre = 'BCP USD';
  -- una cuenta que solo vive en el ERP (no está en el sheet), con su banco de Xero y un pago a proveedor
  insert into cuenta_bancaria (nombre, empresa_id, moneda, recibe_cobros) values ('Caja chica prueba', null, 'PEN', false);
  insert into xero_banco (account_id, nombre, moneda, cuenta_id)
  values ('acc-caja', 'Caja Chica', 'PEN', (select id from cuenta_bancaria where nombre = 'Caja chica prueba'));
  update cuenta_bancaria set recibe_cobros = false where nombre = 'BCP USD';
  -- el sheet trae sus cuentas en otro orden: el número interno de cada una cambia
  create temp table _c on commit drop as select * from carga.cuenta_bancaria;
  delete from carga.cuenta_bancaria;
  insert into carga.cuenta_bancaria overriding system value
  select (jsonb_populate_record(null::carga.cuenta_bancaria, to_jsonb(c) || jsonb_build_object('id', c.id + 100))).* from _c c;
  update carga.pago set cuenta_id = cuenta_id + 100;
  insert into razon_social (id, cliente_id, numero, nombre, correo_facturacion) values
    ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000c1', '20123456789', 'Cliente Uno SAC', 'pagos@uno.pe');
  update comprobante set razon_social_id = '00000000-0000-0000-0000-0000000000d1' where id = '00000000-0000-0000-0000-0000000000f1';
  insert into gestion_cobranza (cliente_id, fecha, tipo_id, detalle) values ('00000000-0000-0000-0000-0000000000c1', '2026-02-01', 1, 'Llamada');
  update comprobante set autodetraccion_operacion = 'OP-9' where id = '00000000-0000-0000-0000-0000000000f1';
  insert into tipo_cambio_mensual (periodo, tc, fuente) values ('2026-04-01', 3.6, 'sunat'), ('2026-05-01', 3.9, null);
  insert into tipo_cambio_sunat (fecha, compra, venta) values ('2026-05-10', 3.68, 3.70), ('2026-05-20', 3.69, 3.71);

  -- una carga con muchas menos ventas que hoy se rechaza y no cambia nada
  begin
    delete from carga.cuota; delete from carga.venta;
    perform aplicar_carga('incompleta');
    raise exception 'debió rechazar';
  exception when others then assert sqlerrm like 'R-71%', sqlerrm;
  end;
  assert (select count(*) from venta) = 4, 'R-71 una carga rechazada no toca nada';

  r := aplicar_carga('prueba');
  assert (r ->> 'venta')::int = 4, format('R-71 resumen: %s', r);
  assert (select direccion_fiscal from empresa where id = 1) = 'Av. Uno 123', 'R-71 datos fiscales de la empresa';
  assert (select cci from cuenta_bancaria where nombre = 'BCP USD') = '002193', 'R-71 N° de cuenta y CCI';
  assert (select codigo_sheet from categoria where nombre = 'UX/UI') = 'UX_UI', 'R-72 el código del tipo de servicio en el sheet se conserva';
  assert (select prefijo_sheet from empresa where id = 2) = 'MM ', 'R-72 el prefijo MM de Manya Media se conserva';
  assert not (select activo from servicio where id = (select min(id) from servicio)), 'R-71 un servicio desactivado sigue desactivado';
  assert (select count(*) from cuenta_bancaria where nombre = 'Caja chica prueba' and not recibe_cobros) = 1, 'R-71 la cuenta que solo vive en el ERP se conserva';
  assert not (select recibe_cobros from cuenta_bancaria where nombre = 'BCP USD'), 'R-71 "recibe cobros" se conserva';
  assert (select c.nombre from xero_banco x join cuenta_bancaria c on c.id = x.cuenta_id where x.account_id = 'acc-caja') = 'Caja chica prueba',
    'R-71 el banco de Xero sigue a su cuenta';
  assert not exists (select 1 from xero_banco x left join cuenta_bancaria c on c.id = x.cuenta_id where x.cuenta_id is not null and c.id is null),
    'R-71 ningún banco de Xero queda apuntando a una cuenta que no existe';
  assert (select ruc from v_cliente where id = '00000000-0000-0000-0000-0000000000c1') = '20123456789', 'R-71 razones sociales del cliente';
  assert (select cliente_ruc from v_facturacion where id = '00000000-0000-0000-0000-0000000000f1') = '20123456789', 'R-71 razón social del comprobante';
  assert (select count(*) from gestion_cobranza) = 1, 'R-71 gestiones de cobranza';
  assert (select autodetraccion_operacion from comprobante where id = '00000000-0000-0000-0000-0000000000f1') = 'OP-9', 'R-71 autodetracción';
  assert (select tc from tipo_cambio_mensual where periodo = '2026-04-01') = 3.6, 'R-71 TC que el sheet no tiene';
  assert (select tc || fuente from tipo_cambio_mensual where periodo = '2026-05-01') = '3.710000sunat', 'D-14 mes sin TC del sheet: último TC SUNAT del mes';
  assert to_regnamespace('carga') is null, 'R-71 el esquema de carga se borra';
  assert (select resultado from carga_sheet order by id desc limit 1) = 'ok', 'R-71 bitácora de cargas';
end $$;
