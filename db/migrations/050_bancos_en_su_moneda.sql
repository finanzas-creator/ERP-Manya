-- 050 · Saldo de cada banco: reflejo de Xero, sin ajustes manuales (R-76, D-38).
-- El informe de bancos de Xero da el saldo de cada cuenta en la moneda base (soles); una cuenta en dólares viene
-- convertida al tipo de cambio de Xero. Ese monto en soles es el exacto. El saldo en dólares de una cuenta en
-- dólares se muestra aproximado (≈): saldo en soles de Xero ÷ TC del mes del sistema (R-06); puede diferir unos
-- décimos de punto del que muestra Xero por la diferencia de tipo de cambio (aceptado por el dueño de producto).

alter table xero_banco rename column saldo to saldo_base;       -- lo que dice el informe de Xero, en moneda base
alter table xero_conexion add column moneda_base text not null default 'PEN';

create or replace function xero_bancos_guardar(p_bancos jsonb, p_al date) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into xero_banco (account_id, nombre, codigo, moneda, saldo_base, saldo_al, actualizado_en)
  select b ->> 'account_id', b ->> 'nombre', nullif(b ->> 'codigo', ''), b ->> 'moneda', (b ->> 'saldo')::numeric, p_al, now()
  from jsonb_array_elements(p_bancos) b
  on conflict (account_id) do update set nombre = excluded.nombre, codigo = excluded.codigo, moneda = excluded.moneda,
    saldo_base = excluded.saldo_base, saldo_al = excluded.saldo_al, actualizado_en = excluded.actualizado_en;
  get diagnostics n = row_count;
  return n;
end $$;

-- Saldo de cada cuenta: en moneda base, el de Xero; en otra moneda, aproximado con el TC del mes.
create view v_xero_banco with (security_invoker = true) as
select b.account_id, b.nombre, b.codigo, b.moneda, b.empresa_id, b.uso, b.mostrar, b.saldo_al, b.actualizado_en,
       b.saldo_base, coalesce(x.moneda_base, 'PEN') as moneda_base,
       b.moneda is distinct from coalesce(x.moneda_base, 'PEN') as aproximado,
       case when b.moneda is not distinct from coalesce(x.moneda_base, 'PEN') then b.saldo_base
            when b.moneda = 'USD' and coalesce(x.moneda_base, 'PEN') = 'PEN'
              then round(a_usd(b.saldo_base, 'PEN', coalesce(b.saldo_al, current_date)), 2)
       end as saldo
from xero_banco b left join xero_conexion x on x.id = 1;
grant select on v_xero_banco to authenticated;

drop view v_banco_saldo;
create view v_banco_saldo with (security_invoker = true) as
select b.account_id, b.nombre, b.empresa_id, e.nombre as empresa, b.uso, b.moneda, b.saldo, b.aproximado,
       b.saldo_base, b.moneda_base,
       a_usd(b.saldo_base, b.moneda_base::moneda, coalesce(b.saldo_al, current_date)) as saldo_usd,
       b.uso in ('operativo', 'caja') as disponible, b.saldo_al, b.actualizado_en
from v_xero_banco b join empresa e on e.id = b.empresa_id
where b.mostrar and b.moneda in ('PEN', 'USD');
grant select on v_banco_saldo to authenticated;
