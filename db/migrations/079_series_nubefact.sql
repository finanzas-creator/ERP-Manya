-- 079 · Series electrónicas de Nubefact (R-86), iguales para Templates y Manya Media: facturas F001 y boletas B001,
-- correlativas desde el 1 (como pide Nubefact al pasar a producción). Las series de notas (FC01, FD01, BC01, BD01)
-- se usarán cuando se integren las notas de crédito y débito electrónicas.
insert into serie_comprobante (empresa_id, tipo, serie, electronica, inicio)
select e.id, s.tipo::tipo_comprobante, s.serie, true, 1
from empresa e
cross join (values ('factura', 'F001'), ('boleta', 'B001')) s(tipo, serie)
where e.ruc in ('20524981042', '20606381132')
on conflict (empresa_id, tipo, serie) do update set electronica = true, activo = true;
