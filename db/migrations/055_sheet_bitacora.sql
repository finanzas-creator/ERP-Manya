-- 055 · Bitácora del espejo en el sheet a la vista del Administrador (R-72): cada escritura y verificación, sus avisos
-- (por ejemplo, que una pestaña tenía un filtro y se quitó para escribir y se volvió a poner) y sus errores.
create view v_sheet_escritura as
select id, en, accion, resultado, detalle
from sheet_escritura
where (select app_rol()) = 'admin';
grant select on v_sheet_escritura to authenticated;
revoke all on v_sheet_escritura from anon;
