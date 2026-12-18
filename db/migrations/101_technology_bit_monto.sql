-- 101 · Technology Bit "Revisión y ajuste de las 5 salesbot hijos" (V-013462): el contrato es por USD 340 + IGV,
-- no 467.50 (error de registro). Confirmado por Gerencia el 18/12/2026; la cuota facturada (E001-4171, USD 170) es
-- su 50%. Se corrige por migración porque la venta ya tiene comprobante (R-84); el sheet se actualiza solo (R-72).
update venta set monto_neto = 340 where codigo = 'V-013462' and anulado_en is null and monto_neto = 467.50;
