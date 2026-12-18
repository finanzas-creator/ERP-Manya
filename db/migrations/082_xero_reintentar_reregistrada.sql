-- 082 · Un comprobante anulado y registrado de nuevo con el mismo número (E001-4422 de Casa Marro, 18/12) no llegó a
-- Xero: Xero tomaba el envío como "modificar la factura anulada" ("Invoice not of valid status for modification").
-- La función xero-sync ahora crea la factura nueva (PUT); aquí se vuelven a poner en cola los que fallaron por eso. R-74.
update xero_documento
set estado = 'pendiente', intentos = 0, ultimo_error = null
where estado = 'error' and ultimo_error like '%Invoice not of valid status for modification%';
