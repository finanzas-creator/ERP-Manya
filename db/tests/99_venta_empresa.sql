-- R-40: toda venta nueva lleva empresa; la renovación la hereda o se elige; los comprobantes van por esa empresa
insert into plantilla_pago (nombre) values ('100% R-40 empresa');
insert into plantilla_pago_item select id, 1, '100% al inicio', 1, 'inicio'::momento_cuota from plantilla_pago where nombre = '100% R-40 empresa';
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000e7', 'teso-empresa@manya.pe', 'tesoreria');
do $$
declare cli uuid; srv int; pl smallint; v uuid; r uuid; cu uuid; c uuid; fallo boolean;
begin
  update config set datos_desde_sheet = false;
  select id into cli from cliente limit 1;
  select id into srv from servicio limit 1;
  select id into pl from plantilla_pago where nombre = '100% R-40 empresa';

  fallo := false;
  begin
    perform registrar_venta(cli, srv, '2026-12-16', 100, pl, p_equipo := 1::smallint, p_partner := 1);
  exception when others then fallo := sqlerrm like 'R-40%empresa%';
  end;
  assert fallo, 'R-40 una venta nueva sin empresa se rechaza';

  v := registrar_venta(cli, srv, '2026-12-16', 100, pl, p_equipo := 1::smallint, p_partner := 1, p_empresa := 2::smallint);
  assert (select empresa_id from venta where id = v) = 2, 'R-40 la venta guarda su empresa';

  -- renovación: hereda la empresa
  update venta set fecha_fin = '2027-01-16' where id = v;
  r := renovar_venta(v);
  assert (select empresa_id from venta where id = r) = 2, 'R-40 la renovación hereda la empresa';

  -- renovación de una venta antigua sin empresa: hay que elegirla
  update venta set empresa_id = null where id = v;
  fallo := false;
  begin
    perform renovar_venta(v);
  exception when others then fallo := sqlerrm like 'R-40%';
  end;
  assert fallo, 'R-40 renovar una venta sin empresa exige elegirla';
  r := renovar_venta(v, 1::smallint);
  assert (select empresa_id from venta where id = r) = 1, 'R-40 la renovación toma la empresa elegida';
  assert (select empresa_id from venta where id = v) is null, 'R-40 la venta antigua no se toca';

  -- comprobante de la otra empresa: se rechaza; de la misma: pasa
  select id into cu from cuota where venta_id = r and anulado_en is null order by orden limit 1;
  fallo := false;
  begin
    perform emitir_comprobante(p_empresa => 2::smallint, p_tipo => 'factura', p_serie_numero => 'MM01-901',
                               p_fecha_emision => '2026-12-16', p_cuotas => array[cu]);
  exception when others then fallo := sqlerrm like 'R-40%';
  end;
  assert fallo, 'R-40 no se factura una venta con comprobante de la otra empresa';
  c := emitir_comprobante(p_empresa => 1::smallint, p_tipo => 'factura', p_serie_numero => 'F001-901',
                          p_fecha_emision => '2026-12-16', p_cuotas => array[cu]);
  assert (select comprobante_id from cuota where id = cu) = c, 'R-40 se factura con la empresa de la venta';
end $$;

-- cambiar la empresa: solo admin/tesorería y sin comprobantes vigentes de la otra
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e7","role":"authenticated"}', false);
do $$
declare v uuid; r uuid; fallo boolean := false;
begin
  select id into v from venta where empresa_id = 2 and anulado_en is null order by fecha_contrato limit 1;
  perform cambiar_empresa_venta(v, 1::smallint);
  assert (select empresa_id from venta where id = v) = 1, 'R-40 tesorería corrige la empresa de la venta';
  select c.venta_id into r from cuota c join comprobante cp on cp.id = c.comprobante_id
    where cp.serie_numero = 'F001-901' limit 1;
  begin
    perform cambiar_empresa_venta(r, 2::smallint);
  exception when others then fallo := sqlerrm like 'R-40%otra empresa%';
  end;
  assert fallo, 'R-40 no se cambia la empresa si ya hay comprobantes vigentes de la otra';
end $$;
reset role;
