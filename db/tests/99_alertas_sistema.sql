-- R-89: alertas del sistema para Administrador y Tesorería
insert into usuario (id, email, rol) values ('00000000-0000-0000-0000-0000000000eb', 'teso-alertas@manya.pe', 'tesoreria'),
                                            ('00000000-0000-0000-0000-0000000000ec', 'lector-alertas@manya.pe', 'lector');
insert into comprobante (id, empresa_id, tipo, serie_numero, fecha_emision)
values ('00000000-0000-0000-0000-00000000a89a', 1, 'factura', 'E001-8989', '2026-12-10');
insert into xero_documento (comprobante_id, estado, intentos, ultimo_error)
values ('00000000-0000-0000-0000-00000000a89a', 'error', 5, 'Xero Invoices: Invoice # must be unique.')
on conflict (comprobante_id) do update set estado = 'error', intentos = 5, ultimo_error = excluded.ultimo_error;
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000eb","role":"authenticated"}', false);
do $$
begin
  assert exists (select 1 from alertas_sistema() where titulo = 'No llegó a Xero: factura E001-8989'
                   and detalle = 'Xero ya tiene una factura con ese número.'), 'R-89 Tesorería ve la factura que no llegó a Xero';
end $$;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000ec","role":"authenticated"}', false);
do $$
begin
  assert not exists (select 1 from alertas_sistema()), 'R-89 el Lector no ve alertas técnicas';
end $$;
reset role;
