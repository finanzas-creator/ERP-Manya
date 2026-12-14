-- 056 · Caja chica: cuenta solo para pagos a proveedores y compras, de las dos empresas (sin empresa: la usan Templates
-- y Manya Media); nunca recibe cobros (R-31, R-78).
alter table cuenta_bancaria add column recibe_cobros boolean not null default true;   -- R-31: atributo de la cuenta

insert into cuenta_bancaria (nombre, empresa_id, moneda, es_detraccion, activo, recibe_cobros)
select 'Caja chica', null, 'PEN', false, true, false               -- compartida: la usan las dos empresas
where exists (select 1 from cuenta_bancaria)                      -- una base con sus cuentas (no una base vacía)
  and not exists (select 1 from cuenta_bancaria where nombre = 'Caja chica');

-- Su banco en Xero (R-78): la cuenta "Caja Chica" de la organización (si ya se trajeron los bancos de Xero).
update xero_banco set cuenta_id = (select id from cuenta_bancaria where nombre = 'Caja chica')
where account_id = 'a87c782d-de6b-4a04-8304-07f548d7f26e' and cuenta_id is null;

-- R-31: un cobro (o una devolución, que sale de donde entró el cobro) no va a una cuenta solo para pagos.
create function chk_cuenta_recibe_cobros() returns trigger language plpgsql as $$
begin
  if not (select recibe_cobros from cuenta_bancaria where id = new.cuenta_id) then
    raise exception 'R-31: la cuenta % es solo para pagos a proveedores y compras; no recibe cobros',
      (select nombre from cuenta_bancaria where id = new.cuenta_id);
  end if;
  return new;
end $$;
create trigger pago_cuenta_recibe_cobros before insert or update of cuenta_id on pago
  for each row execute function chk_cuenta_recibe_cobros();
