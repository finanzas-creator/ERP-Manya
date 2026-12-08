-- R-14: una venta con cobros en alguna de sus cuotas no se anula (igual que una cuota): primero se anulan
-- los pagos o se registra la devolución. Antes se podía anular la venta y su pago seguía vigente.
create function chk_anular_venta() returns trigger language plpgsql as $$
begin
  if new.anulado_en is not null and old.anulado_en is null
     and abs(coalesce((select sum(p.monto_usd) from v_pago p join cuota q on q.id = p.cuota_id
                       where q.venta_id = new.id), 0)) > 0.01 then
    raise exception 'R-14: la venta tiene cobros; anula los pagos o registra la devolución primero';
  end if;
  return new;
end $$;
create trigger venta_r14 before update of anulado_en on venta for each row execute function chk_anular_venta();

-- R-72: la fila de un registro anulado, ya vaciada en el sheet, queda libre para el siguiente registro.
-- (De aquí en adelante lo hace el escritor al confirmar; esto libera las que ya estaban vaciadas.)
delete from fila_sheet f
where f.escrito_en is not null and (
  (f.tabla = 'venta' and exists (select 1 from v_sheet_contrato v where v.venta_id = f.registro_id and v.anulado)) or
  (f.tabla = 'cuota' and exists (select 1 from v_sheet_cuota c where c.cuota_id = f.registro_id and c.anulado)) or
  (f.tabla = 'pago' and exists (select 1 from v_sheet_pago p join v_sheet_cuota c on c.cuota_id = p.cuota_id
                                where p.pago_id = f.registro_id and (p.anulado or c.anulado))));
