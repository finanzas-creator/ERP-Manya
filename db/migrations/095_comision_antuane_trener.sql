-- 095 · Colegio Trener (Antuané Churampi): septiembre y octubre 2026 estaban al 0% por error; van al 4% como los
-- demás meses (R-40, R-41). Confirmado por Gerencia el 18/12/2026. La pauta sigue sin comisionar (R-41).
update venta set pct_comision = 0.04
where codigo in ('V-012568', 'V-012538', 'V-012569', 'V-012539') and anulado_en is null;
