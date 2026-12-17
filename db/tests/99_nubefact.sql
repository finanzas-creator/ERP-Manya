-- R-86: facturación electrónica con Nubefact: número de la serie, TXT con los montos de las cuotas, resultado
insert into plantilla_pago (nombre) values ('100% R-86');
insert into plantilla_pago_item select id, 1, '100% al inicio', 1, 'inicio'::momento_cuota from plantilla_pago where nombre = '100% R-86';
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000ea', 'teso-nubefact@manya.pe', 'tesoreria');
insert into serie_comprobante (empresa_id, tipo, serie, electronica, inicio) values (2, 'factura', 'F001', true, 5);
insert into tipo_cambio_sunat (fecha, compra, venta) values ((now() at time zone 'America/Lima')::date, 3.470, 3.480)
  on conflict (fecha) do update set venta = 3.480;
update empresa set ruc = '20606381132' where id = 2;
create temp table t_n as select null::uuid v1, null::uuid v2, null::uuid rs, null::uuid c1;
grant select, update on t_n to authenticated;
do $$
declare cli uuid; v_rs uuid;
begin
  update config set datos_desde_sheet = false;
  insert into cliente (razon_social) values ('Cliente R-86') returning id into cli;
  insert into razon_social (cliente_id, tipo_documento, numero, nombre, direccion_fiscal)
    values (cli, 'RUC', '20538211380', 'AUCALLAMA BEACH CLUB S.A.C.', 'CAL. FERMIN TANGUIS 145 | LIMA') returning id into v_rs;
  update t_n set rs = v_rs,
    v1 = registrar_venta(p_cliente => cli, p_servicio => (select min(id) from servicio), p_fecha_contrato => '2026-12-14',
           p_monto_neto => 400, p_plantilla => (select id from plantilla_pago where nombre = '100% R-86'),
           p_equipo => 1::smallint, p_partner => 1, p_empresa => 2::smallint, p_descripcion => 'Pauta 16 al 22'),
    v2 = registrar_venta(p_cliente => cli, p_servicio => (select min(id) from servicio), p_fecha_contrato => '2026-12-14',
           p_monto_neto => 100, p_plantilla => (select id from plantilla_pago where nombre = '100% R-86'),
           p_equipo => 1::smallint, p_partner => 1, p_empresa => 2::smallint);
  -- la conexión con Xero lleva a Manya Media: el comprobante queda en la cola de Xero
  insert into xero_conexion (id, tenant_id, organizacion, token_secreto, empresas)
  values (1, 't-r86', 'Org', gen_random_uuid(), (select array_agg(id) from empresa))
  on conflict (id) do update set empresas = excluded.empresas;
end $$;

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000ea","role":"authenticated"}', false);
do $$
declare t t_n; r jsonb; txt text; cid uuid; q uuid; fallo boolean := false;
begin
  select * into t from t_n;
  select id into q from cuota where venta_id = t.v1;
  -- serie no electrónica: no
  begin
    perform nubefact_preparar(2::smallint, 'factura', 'E001', array[q], array[null::numeric], array[null::text], null, 0.12, t.rs);
  exception when others then fallo := sqlerrm like 'R-86%';
  end;
  assert fallo, 'R-86 solo series electrónicas';

  r := nubefact_preparar(2::smallint, 'factura', 'F001', array[q], array[null::numeric],
                         array['ABONO POR PAUTA DIGITAL - 16 AL 22 DE DICIEMBRE'], '2026-12-31', 0.12, t.rs);
  txt := r ->> 'txt'; cid := (r ->> 'comprobante')::uuid;
  assert r ->> 'serie_numero' = 'F001-5', format('R-86 el número empieza en el inicio de la serie: %s', r);
  assert r ->> 'ruc' = '20606381132', 'R-86 cuenta Nubefact por el RUC de la empresa';
  assert txt like '%tipo_de_comprobante|1|%' and txt like E'%\nserie|F001|%' and txt like E'%\nnumero|5|%', 'R-86 cabecera';
  assert txt like '%cliente_numero_de_documento|20538211380|%' and txt like '%cliente_denominacion|AUCALLAMA BEACH CLUB S.A.C.|%', 'R-86 razón social';
  assert txt like '%cliente_direccion|CAL. FERMIN TANGUIS 145 LIMA|%', 'R-86 sin palotes en los valores';
  assert txt like '%moneda|2|%' and txt like '%tipo_de_cambio|3.480|%', 'R-86 dólares con TC SUNAT';
  assert txt like '%total_gravada|400.00|%' and txt like '%total_igv|72.00|%' and txt like E'%\ntotal|472.00|%', 'R-86 totales de las cuotas';
  assert txt like '%item|ZZ|001|ABONO POR PAUTA DIGITAL - 16 AL 22 DE DICIEMBRE|1|400.00|472.00||400.00|1|72.00|472.00|false||||%', format('R-86 línea: %s', txt);
  assert txt like '%sunat_transaction|30|%' and txt like '%detraccion|true|%' and txt like '%detraccion_tipo|20|%', 'R-86 detracción';
  assert txt like '%detraccion_total|197.11|%', format('R-86 detracción en soles: %s', txt);  -- 472 × 12% × 3.48
  assert txt like '%venta_al_credito|1|31-12-2026|415.36|%', 'R-86 crédito por el total menos la detracción';
  assert txt like '%enviar_automaticamente_al_cliente|false|%', 'R-86 nunca correo al cliente';
  assert (select nubefact_estado from comprobante where id = cid) = 'pendiente', 'R-86 queda pendiente hasta la respuesta';
  update t_n set c1 = cid;
end $$;
reset role;

-- R-86: a Xero no va lo pendiente; lo emitido sí
do $$
declare cid uuid := (select c1 from t_n);
begin
  assert not exists (select 1 from jsonb_array_elements(xero_facturas_pendientes(100000)) f
                     join xero_documento d on d.id = (f ->> 'documento')::bigint where d.comprobante_id = cid),
    'R-86 a Xero no va lo pendiente';
end $$;
set role authenticated;
do $$
declare cid uuid := (select c1 from t_n);
begin
  perform nubefact_resultado(cid, true, '{"enlace":"https://nubefact/x","aceptada_por_sunat":true}', null, 'p/F001-5.pdf', 'p/F001-5.xml');
  assert (select nubefact_estado = 'emitido' and nubefact_sunat and archivo_pdf = 'p/F001-5.pdf' from comprobante where id = cid), 'R-86 emitido';
end $$;
reset role;
do $$
declare cid uuid := (select c1 from t_n);
begin
  assert exists (select 1 from jsonb_array_elements(xero_facturas_pendientes(100000)) f
                 join xero_documento d on d.id = (f ->> 'documento')::bigint where d.comprobante_id = cid),
    'R-86 emitido, va a Xero';
end $$;
set role authenticated;
do $$
declare t t_n; r jsonb; q uuid;
begin
  select * into t from t_n;
  -- segundo: Nubefact lo rechaza → anulado y la cuota vuelve a por facturar; el número no se salta
  select id into q from cuota where venta_id = t.v2;
  r := nubefact_preparar(2::smallint, 'factura', 'F001', array[q], array[null::numeric], array[null::text], null, 0, t.rs);
  assert r ->> 'serie_numero' = 'F001-6', 'R-86 siguiente número';
  assert (r ->> 'txt') like '%detraccion|false|%' and (r ->> 'txt') not like '%venta_al_credito%', 'R-86 sin detracción ni crédito';
  perform nubefact_resultado((r ->> 'comprobante')::uuid, false, '{"codigo":20}', 'El archivo enviado no cumple con el formato');
  assert (select anulado_en is not null and nubefact_estado = 'error' from comprobante where id = (r ->> 'comprobante')::uuid), 'R-86 rechazado: anulado';
  assert (select comprobante_vigente(comprobante_id) from cuota where id = q) is not true, 'R-86 la cuota vuelve a por facturar';
  r := nubefact_preparar(2::smallint, 'factura', 'F001', array[q], array[null::numeric], array[null::text], null, 0, t.rs);
  assert r ->> 'serie_numero' = 'F001-6', 'R-86 un rechazado no consume número';
end $$;
reset role;

-- R-87: errores humanos al registrar un comprobante ya emitido en SUNAT
do $$
declare t t_n; q uuid; fallo boolean; c uuid;
begin
  select * into t from t_n;
  insert into cuota (venta_id, orden, concepto, monto_neto) values (t.v1, 9, 'Extra R-87', 10) returning id into q;
  update venta set monto_neto = monto_neto + 10 where id = t.v1;
  fallo := false;
  begin
    perform emitir_comprobante_montos(2::smallint, 'factura', 'F001-77', '2026-12-01', array[q], null, p_razon_social => t.rs);
  exception when others then fallo := sqlerrm like 'R-87%serie de Nubefact%';
  end;
  assert fallo, 'R-87 un comprobante de SUNAT no usa la serie de Nubefact';
  fallo := false;
  begin
    perform emitir_comprobante_montos(2::smallint, 'factura', 'E0014424', '2026-12-01', array[q], null, p_razon_social => t.rs);
  exception when others then fallo := sqlerrm like 'R-87%SERIE-NÚMERO%';
  end;
  assert fallo, 'R-87 número sin la forma SERIE-NÚMERO';
  fallo := false;
  begin
    perform emitir_comprobante_montos(2::smallint, 'factura', 'E001-9001', (now() at time zone 'America/Lima')::date + 3,
                                      array[q], null, p_razon_social => t.rs);
  exception when others then fallo := sqlerrm like 'R-87%futura%';
  end;
  assert fallo, 'R-87 fecha de emisión futura';
  c := emitir_comprobante_montos(2::smallint, 'factura', ' e001-09001 ', '2026-12-01', array[q], null, p_razon_social => t.rs);
  assert (select serie_numero from comprobante where id = c) = 'E001-9001', 'R-87 número normalizado';
end $$;
