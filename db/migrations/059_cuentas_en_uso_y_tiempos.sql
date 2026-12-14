-- 059 · Cuentas en uso y tiempo de consulta de la app.
-- R-31/R-80: para cobros y pagos nuevos solo se ofrecen las cuentas que se usan (decisión del dueño de producto,
-- 9/12 y 14/12): Templates BCP soles/USD y BN; Manya Media BCP soles/USD y BN; caja chica. Las demás quedan
-- inactivas: lo ya registrado con ellas se conserva, pero no se ofrecen para registrar.
update cuenta_bancaria set activo = false
-- NC Soles/USD: en el sheet marcaban un cobro con nota de crédito; en el sistema y en Xero la nota de crédito es su propio
-- documento (R-27), así que tampoco se ofrecen.
where nombre in ('Roy: Soles', 'Roy: USD', 'Banco F: Soles', 'Banco Y: USD', 'BBVA: Soles', 'BBVA: USD', 'NC Soles', 'NC USD')
  and activo;

-- Los indicadores del Resumen se calculan al vuelo (SSOT); con la base ocupada pueden pasar de 8 s, el límite por
-- defecto de la app, y la pantalla quedaba en cero. Se da más margen a las consultas de la app.
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'alter role authenticated set statement_timeout = ''20s''';
  end if;
end $$;
notify pgrst, 'reload config';
