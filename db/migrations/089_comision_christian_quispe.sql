-- 089 · Comisiones de Christian Quispe (R-40, R-41), confirmadas por Gerencia el 18/12/2026: vendió la Landing Page
-- de Conciliare (V-013480) y el Paquete de Horas de PUCP Posgrado "Actualización de micrositio" (V-013413), al 4%.
-- Estaban a nombre de Maddy con 0%. Los demás contratos de Conciliare no son suyos.
update venta set partner_id = (select id from persona where nombre = 'Crhristian Quispe'), pct_comision = 0.04
where codigo in ('V-013480', 'V-013413') and anulado_en is null;
