-- 050 · Saldo de cada banco en SU moneda (R-76).
-- El informe de bancos de Xero da el saldo en la moneda base (soles): una cuenta en dólares viene convertida al
-- tipo de cambio de Xero. El saldo en dólares se arma con los movimientos de la cuenta, que Xero guarda en la
-- moneda de la cuenta (cobros y pagos de facturas, gastos e ingresos directos, transferencias). La función los
-- trae una vez y luego solo los que cambiaron; el saldo se calcula aquí, no se guarda.

alter table xero_banco rename column saldo to saldo_base;       -- lo que dice el informe de Xero, en moneda base
alter table xero_banco add column mov_desde timestamptz;         -- hasta cuándo se trajeron los movimientos
-- Saldo de apertura de la cuenta en Xero que no viene en sus movimientos (saldos de conversión de cuentas
-- antiguas). Lo fija una persona una vez, con el saldo que muestra Xero (calibrar): es un hecho, no un cálculo.
alter table xero_banco add column apertura numeric(16, 2) not null default 0,
                       add column calibrado_en timestamptz, add column calibrado_por uuid;
alter table xero_conexion add column moneda_base text not null default 'PEN';

create table xero_banco_mov (
  origen      text not null check (origen in ('transaccion', 'pago')),
  xero_id     text not null,
  account_id  text not null,
  fecha       date,
  monto       numeric(16, 2) not null,     -- en la moneda de la cuenta; entra (+) o sale (−)
  vigente     boolean not null,            -- anulado o borrado en Xero = no cuenta
  tipo        text,                        -- tipo en Xero (RECEIVE, SPEND-TRANSFER, ACCRECPAYMENT…)
  moneda_doc  text,                        -- moneda del documento (la factura pagada puede ser en soles)
  monto_doc   numeric(16, 2),              -- monto en la moneda del documento
  primary key (origen, xero_id)
);
create index on xero_banco_mov (account_id) where vigente;
alter table xero_banco_mov enable row level security;
revoke all on xero_banco_mov from anon, authenticated;

-- Cuentas elegidas en otra moneda: desde cuándo pedir sus movimientos.
create function xero_bancos_divisa() returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('account_id', b.account_id, 'desde', b.mov_desde)), '[]')
  from xero_banco b
  where b.mostrar and b.moneda is distinct from coalesce((select moneda_base from xero_conexion where id = 1), 'PEN')
$$;

create function xero_banco_movs_guardar(p_account text, p_movs jsonb, p_hasta timestamptz) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into xero_banco_mov (origen, xero_id, account_id, fecha, monto, vigente, tipo, moneda_doc, monto_doc)
  select m ->> 'origen', m ->> 'xero_id', p_account, (m ->> 'fecha')::date, (m ->> 'monto')::numeric, (m ->> 'vigente')::boolean,
         m ->> 'tipo', m ->> 'moneda_doc', (m ->> 'monto_doc')::numeric
  from jsonb_array_elements(p_movs) m
  on conflict (origen, xero_id) do update set fecha = excluded.fecha, monto = excluded.monto, vigente = excluded.vigente,
    account_id = excluded.account_id, tipo = excluded.tipo, moneda_doc = excluded.moneda_doc, monto_doc = excluded.monto_doc;
  get diagnostics n = row_count;
  -- p_hasta nulo = una página intermedia: el corte se marca recién al terminar la cuenta
  update xero_banco set mov_desde = coalesce(p_hasta, mov_desde) where account_id = p_account;
  return n;
end $$;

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

-- Saldo de cada cuenta en su moneda: en moneda base, el del informe de Xero; en otra moneda, la suma de sus
-- movimientos (sin movimientos traídos aún = sin saldo, nunca el monto en soles con otro símbolo).
create view v_xero_banco with (security_invoker = true) as
select b.account_id, b.nombre, b.codigo, b.moneda, b.empresa_id, b.uso, b.mostrar, b.saldo_al, b.actualizado_en,
       case when b.moneda = coalesce(x.moneda_base, 'PEN') then b.saldo_base
            when b.mov_desde is not null then b.apertura + coalesce((select sum(m.monto) from xero_banco_mov m
                                                        where m.account_id = b.account_id and m.vigente), 0)
       end as saldo,
       b.saldo_base, b.calibrado_en
from xero_banco b left join xero_conexion x on x.id = 1;
grant select on v_xero_banco to authenticated;

-- Control: tipo de cambio que implica cada cuenta en otra moneda (saldo de Xero en soles ÷ saldo en su moneda).
-- Xero convierte todas con el mismo: una cuenta que se aparta más de 0.2% de la mediana se marca para revisar.
create view v_xero_banco_control with (security_invoker = true) as
with t as (select account_id, nombre, saldo, saldo_base, round(saldo_base / nullif(saldo, 0), 4) as tc_implicito
           from v_xero_banco where mostrar and moneda is distinct from coalesce((select moneda_base from xero_conexion where id = 1), 'PEN')),
     m as (select percentile_cont(0.5) within group (order by tc_implicito) as mediana from t where tc_implicito > 0)
select t.*, m.mediana, abs(t.tc_implicito - m.mediana) / nullif(m.mediana, 0) > 0.002 as revisar from t, m;
grant select on v_xero_banco_control to authenticated;

-- Calibrar (solo el Administrador): la apertura es lo que falta para que el saldo sea el que muestra Xero hoy.
create function xero_banco_calibrar(p_account text, p_saldo_xero numeric) returns numeric
language plpgsql security definer set search_path = public as $$
declare v_apertura numeric;
begin
  if app_rol() is distinct from 'admin' then raise exception 'R-80: solo el Administrador calibra un banco'; end if;
  select p_saldo_xero - coalesce((select sum(m.monto) from xero_banco_mov m where m.account_id = p_account and m.vigente), 0)
    into v_apertura;
  update xero_banco set apertura = v_apertura, calibrado_en = now(), calibrado_por = auth.uid() where account_id = p_account;
  return v_apertura;
end $$;
revoke all on function xero_banco_calibrar(text, numeric) from public, anon;
grant execute on function xero_banco_calibrar(text, numeric) to authenticated;

drop view v_banco_saldo;
create view v_banco_saldo with (security_invoker = true) as
select b.account_id, b.nombre, b.empresa_id, e.nombre as empresa, b.uso, b.moneda, b.saldo,
       a_usd(b.saldo, b.moneda::moneda, coalesce(b.saldo_al, current_date)) as saldo_usd,
       b.uso in ('operativo', 'caja') as disponible, b.saldo_al, b.actualizado_en
from v_xero_banco b join empresa e on e.id = b.empresa_id
where b.mostrar and b.moneda in ('PEN', 'USD');
grant select on v_banco_saldo to authenticated;

do $$
declare f text;
begin
  foreach f in array array['xero_bancos_divisa()', 'xero_banco_movs_guardar(text,jsonb,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;
