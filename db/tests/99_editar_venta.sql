-- R-84: editar una venta (partner, equipo, detalle, entrega, modalidad siempre; monto/IGV/moneda sin comprobantes)
insert into plantilla_pago (nombre) values ('100% R-84');
insert into plantilla_pago_item select id, 1, '100% al inicio', 1, 'inicio'::momento_cuota from plantilla_pago where nombre = '100% R-84';
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000e8', 'teso-editar@manya.pe', 'tesoreria'),
                                            ('00000000-0000-0000-0000-0000000000e9', 'lector-editar@manya.pe', 'lector');
insert into persona (nombre) values ('Partner Dos');
create temp table t_venta as
  select registrar_venta(p_cliente => (select id from cliente limit 1), p_servicio => (select min(id) from servicio),
    p_fecha_contrato => '2026-12-16', p_monto_neto => 1000, p_plantilla => (select id from plantilla_pago where nombre = '100% R-84'),
    p_equipo => 1::smallint, p_partner => 1, p_empresa => 1::smallint) as id;
grant select on t_venta to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e9","role":"authenticated"}', false);
do $$
declare v uuid := (select id from t_venta); fallo boolean := false;
begin
  begin
    perform editar_venta(v, 1::smallint, 1, 0, null, null, 'mensual', 1000, 0.18, 'USD');
  exception when others then fallo := sqlerrm like 'R-84%';
  end;
  assert fallo, 'R-84 el Lector no edita ventas';
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e8","role":"authenticated"}', false);
do $$
declare v uuid := (select id from t_venta); p2 int := (select id from persona where nombre = 'Partner Dos');
        cu uuid; fallo boolean := false; x venta;
begin
  -- sin comprobantes: se puede todo lo editable
  perform editar_venta(v, 1::smallint, p2, 0.10, '  Detalle nuevo ', '2027-01-31', 'proyecto', 1200, 0, 'PEN');
  select * into x from venta where id = v;
  assert x.partner_id = p2 and x.pct_comision = 0.10, 'R-84 cambia partner y % de comisión';
  assert x.descripcion = 'Detalle nuevo' and x.fecha_fin = '2027-01-31', 'R-84 cambia detalle y entrega';
  assert x.monto_neto = 1200 and x.pct_igv = 0 and x.moneda = 'PEN', 'R-84 sin comprobantes cambia monto, IGV y moneda';
  assert (select modalidad from v_venta where id = v) = 'proyecto', 'R-84 cambia la modalidad';
  assert (select estado_plan from v_venta where id = v) <> 'cuadra', 'R-84 si el plan deja de cuadrar, queda por revisar (R-75)';
  -- no se quita el partner (R-40)
  begin
    perform editar_venta(v, 1::smallint, null, 0, null, null, 'proyecto', 1200, 0, 'PEN');
  exception when others then fallo := sqlerrm like 'R-40%';
  end;
  assert fallo, 'R-40 no se quita el partner de una venta';
end $$;
reset role;

-- con comprobante vigente: monto/IGV/moneda bloqueados; partner sí
do $$
declare v uuid := (select id from t_venta); cu uuid; fallo boolean := false;
begin
  update cuota set monto_neto = 1200 where venta_id = v;
  select id into cu from cuota where venta_id = v and anulado_en is null limit 1;
  perform emitir_comprobante(p_empresa => 1::smallint, p_tipo => 'factura', p_serie_numero => 'F001-984',
                             p_fecha_emision => '2026-12-16', p_cuotas => array[cu]);
end $$;
set role authenticated;
do $$
declare v uuid := (select id from t_venta); fallo boolean := false;
begin
  begin
    perform editar_venta(v, 1::smallint, 1, 0.10, null, '2027-01-31', 'proyecto', 1500, 0, 'PEN');
  exception when others then fallo := sqlerrm like 'R-84%comprobantes%';
  end;
  assert fallo, 'R-84 con comprobante vigente no cambia el monto';
  perform editar_venta(v, 1::smallint, 1, 0.05, 'Otro detalle', '2027-02-28', 'proyecto', 1200, 0, 'PEN');
  assert (select partner_id from venta where id = v) = 1, 'R-84 con comprobante sí cambia el partner';
end $$;
reset role;
do $$
begin
  assert (select count(*) from auditoria where tabla = 'venta' and registro_id = (select id from t_venta)::text and accion = 'UPDATE') >= 2,
    'R-82 cada edición queda en la bitácora';
end $$;

-- R-84: corregir cliente/servicio/fecha de una venta sin movimientos = anularla y registrar la corregida
create temp table t_corr as
  select registrar_venta(p_cliente => (select id from cliente order by razon_social limit 1), p_servicio => (select min(id) from servicio),
    p_fecha_contrato => '2026-12-10', p_monto_neto => 500, p_plantilla => (select id from plantilla_pago where nombre = '100% R-84'),
    p_equipo => 1::smallint, p_partner => 1, p_empresa => 2::smallint) as id;
grant select on t_corr to authenticated;
set role authenticated;
do $$
declare v uuid := (select id from t_corr); otro uuid := (select id from cliente order by razon_social desc limit 1);
        srv int := (select max(id) from servicio); nueva uuid; fallo boolean := false;
begin
  -- sin enviar cliente/marca/servicio/fecha: edición normal en la misma venta
  assert editar_venta(v, 1::smallint, 1, 0, 'x', null, 'mensual', 500, 0.18, 'USD') = v, 'R-84 edición simple: misma venta';
  nueva := editar_venta(v, 1::smallint, 1, 0, 'corregida', null, 'mensual', 500, 0.18, 'USD', otro, null, srv, '2026-12-12');
  assert nueva <> v, 'R-84 la corrección crea la venta corregida';
  assert (select anulado_en is not null and anulado_motivo like 'R-84%' from venta where id = v), 'R-84 la venta original queda anulada con motivo';
  assert (select cliente_id = otro and servicio_id = srv and fecha_contrato = '2026-12-12' and empresa_id = 2 from v_venta where id = nueva),
    'R-84 la venta corregida lleva cliente, servicio, fecha y empresa';
  assert (select count(*) from cuota where venta_id = nueva) = (select count(*) from cuota where venta_id = v), 'R-84 mismas cuotas';
  assert (select min(fecha_limite) from cuota where venta_id = nueva) = (select min(fecha_limite) + 2 from cuota where venta_id = v),
    'R-84 las fechas de las cuotas se mueven con la fecha del contrato';
  assert not exists (select 1 from v_renovacion where ultima_venta_id = v), 'R-84 la venta anulada no queda en renovaciones';
  -- con pago: ya no se corrige el contrato
end $$;
reset role;
do $$
declare v uuid := (select v2.id from venta v2 join t_corr t on true where v2.anulado_en is null and v2.descripcion = 'corregida');
        cu uuid; fallo boolean := false;
begin
  select id into cu from cuota where venta_id = v limit 1;
  insert into pago (cuota_id, fecha, cuenta_id, monto, tc) values (cu, '2026-12-12', (select min(id) from cuenta_bancaria), 10, 1);
  begin
    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e8","role":"authenticated"}', false);
    perform editar_venta(v, 1::smallint, 1, 0, 'corregida', null, 'mensual', 500, 0.18, 'USD',
                         (select id from cliente order by razon_social limit 1), null, (select min(id) from servicio), '2026-12-12');
  exception when others then fallo := sqlerrm like 'R-84%pagos%';
  end;
  assert fallo, 'R-84 con pagos no se cambia cliente, servicio ni fecha';
end $$;
