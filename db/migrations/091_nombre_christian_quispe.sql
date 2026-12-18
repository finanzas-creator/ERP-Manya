-- 091 · Corrige el nombre de la persona 'Crhristian Quispe' a 'Christian Quispe' (pedido de Gerencia, 18/12/2026).
-- El sheet muestra el nombre del partner en cada contrato (R-72): se vuelven a escribir sus filas.
update persona set nombre = 'Christian Quispe' where nombre = 'Crhristian Quispe';
select sheet_encolar('venta', v.id) from venta v join persona p on p.id = v.partner_id
where p.nombre = 'Christian Quispe' and v.anulado_en is null;
