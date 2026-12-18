-- 093 · Roy Pessis solo comisiona por Grupo Norte (R-40, R-41), confirmado por Gerencia el 18/12/2026.
-- Equipo Pitágoras (nov y dic 2026) estaba al 6%: queda en 0%. Los contratos antiguos de otros clientes ya están
-- liquidados y no se tocan.
update venta set pct_comision = 0
where codigo in ('V-011801', 'V-011802') and anulado_en is null;
