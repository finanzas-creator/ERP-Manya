-- 099 · La pestaña "Comision de venta" la arma una fórmula en A1 (no son valores escritos): escribir en sus filas
-- rompió la fórmula (#REF!) el 18/12/2026 y se corrigió a mano borrando lo escrito. El sistema deja de escribir ahí
-- (R-72, R-91) hasta definir dónde va el cierre; los cierres siguen en el sistema.
drop trigger if exists comision_pago_r72 on comision_pago;
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'comisiones-sheet';
  end if;
end $$;
delete from sheet_pendiente where tabla = 'comision_pago';
delete from fila_sheet where tabla = 'comision_pago';
delete from sheet_destino where hoja = 'Comision de venta';
