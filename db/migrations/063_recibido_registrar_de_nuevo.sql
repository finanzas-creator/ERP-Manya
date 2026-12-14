-- 063 · Un comprobante recibido anulado no impide registrarlo de nuevo (R-77).
-- Antes la unicidad (empresa, proveedor, tipo, número) contaba también los anulados.
alter table documento_recibido drop constraint documento_recibido_empresa_id_proveedor_id_tipo_serie_numer_key;
create unique index documento_recibido_vigente_unico on documento_recibido (empresa_id, proveedor_id, tipo, serie_numero)
  where anulado_en is null;  -- R-77
