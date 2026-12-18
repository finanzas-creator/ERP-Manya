-- 090 · Comisiones de Christian Quispe (R-40, R-41), confirmadas por Gerencia el 18/12/2026: Technology Bit
-- (V-013459 a V-013463) y Teffisalud / Centro Pélvico Integral (V-013468), de octubre, son suyos al 4%.
-- Estaban a nombre de "Cristian B" (Cristian Bernal, otra persona).
update venta set partner_id = (select id from persona where nombre = 'Crhristian Quispe'), pct_comision = 0.04
where codigo in ('V-013459', 'V-013460', 'V-013461', 'V-013462', 'V-013463', 'V-013468') and anulado_en is null;
