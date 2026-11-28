-- R-24: un cliente puede facturarse a varias razones sociales; cada comprobante lleva la suya.
do $$
declare rs1 uuid; rs2 uuid; rs3 uuid;
begin
  insert into razon_social (cliente_id, numero, nombre) values
    ('00000000-0000-0000-0000-0000000000c1', '20601716977', 'Uno Country Club SAC') returning id into rs1;
  insert into razon_social (cliente_id, numero, nombre, direccion_fiscal) values
    ('00000000-0000-0000-0000-0000000000c1', '20556009881', 'Uno Beach Club SAC', 'Av. Playa 1') returning id into rs2;
  insert into razon_social (cliente_id, numero, nombre) values
    ('00000000-0000-0000-0000-0000000000c2', '20538211380', 'Dos SAC') returning id into rs3;

  -- un documento pertenece a un solo cliente
  begin
    insert into razon_social (cliente_id, numero, nombre) values ('00000000-0000-0000-0000-0000000000c2', '20601716977', 'Copia');
    raise exception 'R-24 debió rechazar el RUC repetido';
  exception when unique_violation then null;
  end;
  -- un RUC tiene 11 dígitos; sin documento no lleva número
  begin
    insert into razon_social (cliente_id, numero, nombre) values ('00000000-0000-0000-0000-0000000000c2', '123', 'Corto');
    raise exception 'R-24 debió rechazar el RUC mal escrito';
  exception when check_violation then null;
  end;
  insert into razon_social (cliente_id, tipo_documento, nombre) values ('00000000-0000-0000-0000-0000000000c2', 'SIN_DOCUMENTO', 'Foreign LLC');

  -- la razón social del comprobante es una del cliente de sus cuotas
  begin
    update comprobante set razon_social_id = rs3 where id = '00000000-0000-0000-0000-0000000000f1';
    raise exception 'R-24 debió rechazar la razón social de otro cliente';
  exception when others then assert sqlerrm like 'R-24%', sqlerrm;
  end;
  assert (select cliente_ruc from v_facturacion where id = '00000000-0000-0000-0000-0000000000f1') is null,
    'R-24 sin razón social asignada el RUC no se deduce';
  update comprobante set razon_social_id = rs2 where id = '00000000-0000-0000-0000-0000000000f1';
  assert (select cliente_ruc || ' ' || receptor from v_facturacion where id = '00000000-0000-0000-0000-0000000000f1')
    = '20556009881 Uno Beach Club SAC', 'R-24 el comprobante muestra la razón social a la que se emitió';
  assert (select ruc from v_cliente where id = '00000000-0000-0000-0000-0000000000c1') = '20556009881, 20601716977',
    'R-24 la ficha del cliente lista sus documentos';

  -- R-81: se anula, no se borra; anulada no se lista ni se asigna
  perform anular('razon_social', rs1, 'Ya no factura');
  assert (select ruc from v_cliente where id = '00000000-0000-0000-0000-0000000000c1') = '20556009881', 'R-81 anulada no se lista';
  begin
    update comprobante set razon_social_id = rs1 where id = '00000000-0000-0000-0000-0000000000f1';
    raise exception 'R-24 debió rechazar una razón social anulada';
  exception when others then assert sqlerrm like 'R-24%', sqlerrm;
  end;
end $$;
