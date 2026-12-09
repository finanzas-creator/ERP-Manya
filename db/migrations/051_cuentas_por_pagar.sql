-- 051 · Cuentas por pagar: comprobantes recibidos, su aprobación, su pago y su bill en Xero (R-77, D-35, D-36).
-- Sin claves foráneas a empresa ni cuenta_bancaria: la carga desde el sheet (R-71) vacía y recarga esas tablas.

-- ---------------------------------------------------------------- catálogos
create type tipo_recibido as enum ('factura', 'boleta', 'recibo_honorarios', 'otro');

-- Plan de cuentas de Xero (lo trae la función xero-sync junto con los bancos): la cuenta de cada gasto se elige de aquí.
create table xero_cuenta (
  codigo          text primary key,
  nombre          text not null,
  tipo            text,                -- tipo de Xero (EXPENSE, DIRECTCOSTS, CURRENT…)
  clase           text,                -- ASSET, LIABILITY, EXPENSE, REVENUE, EQUITY
  impuesto        text,                -- impuesto por defecto en Xero (INPUT, NONE…)
  actualizado_en  timestamptz not null default now()
);
alter table xero_cuenta enable row level security;
create policy lectura on xero_cuenta for select to authenticated using ((select app_rol()) in ('admin', 'tesoreria'));
grant select on xero_cuenta to authenticated;

create function xero_cuentas_guardar(p_cuentas jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into xero_cuenta (codigo, nombre, tipo, clase, impuesto, actualizado_en)
  select c ->> 'codigo', c ->> 'nombre', c ->> 'tipo', c ->> 'clase', c ->> 'impuesto', now()
  from jsonb_array_elements(p_cuentas) c where coalesce(c ->> 'codigo', '') <> ''
  on conflict (codigo) do update set nombre = excluded.nombre, tipo = excluded.tipo, clase = excluded.clase,
    impuesto = excluded.impuesto, actualizado_en = now();
  get diagnostics n = row_count;
  return n;
end $$;

-- Impuesto de compras en Xero y cuenta de la retención de 4ta categoría de un recibo por honorarios.
alter table config add column xero_impuesto_compra text not null default 'INPUT',
                   add column xero_cuenta_retencion text not null default '40172';

-- ---------------------------------------------------------------- proveedores y comprobantes recibidos (R-77)
create table proveedor (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null,
  ruc        text unique,               -- RUC (o DNI de quien emite un recibo por honorarios)
  creado_en  timestamptz not null default now()
);

create table documento_recibido (
  id                 uuid primary key default gen_random_uuid(),
  empresa_id         smallint not null,               -- empresa.id: la que recibe el comprobante
  proveedor_id       uuid not null references proveedor,
  tipo               tipo_recibido not null,
  serie_numero       text not null,
  fecha_emision      date not null,
  fecha_vencimiento  date,
  moneda             moneda not null,
  base               numeric(16, 2) not null check (base >= 0),             -- importe sin IGV
  igv                numeric(16, 2) not null default 0 check (igv >= 0),     -- impreso en el documento (dato legal)
  retencion          numeric(16, 2) not null default 0 check (retencion >= 0), -- retención de 4ta categoría impresa
  descripcion        text not null,
  cuenta             text not null,                   -- código de la cuenta de Xero (decisión humana)
  cuenta_sugerida    text,                            -- la que propuso el sistema al registrarlo
  archivo            text,                            -- PDF o imagen del comprobante (carpeta 'recibidos')
  aprobado_en        timestamptz,
  aprobado_por       uuid,
  registrado_por     uuid default auth.uid(),
  creado_en          timestamptz not null default now(),
  anulado_en         timestamptz,
  anulado_motivo     text,
  unique (empresa_id, proveedor_id, tipo, serie_numero),
  check ((anulado_en is null) = (anulado_motivo is null)),
  check (fecha_vencimiento is null or fecha_vencimiento >= fecha_emision)
);

create table pago_recibido (
  id                uuid primary key default gen_random_uuid(),
  documento_id      uuid not null references documento_recibido,
  fecha             date not null,
  cuenta_id         smallint not null,               -- cuenta_bancaria.id de donde salió el dinero
  monto             numeric(16, 2) not null check (monto > 0),   -- en la moneda de la cuenta
  tc                numeric(10, 6) not null default 1 check (tc > 0),
  numero_operacion  text,
  constancia        text,                            -- constancia de pago (carpeta 'constancias')
  registrado_por    uuid default auth.uid(),
  creado_en         timestamptz not null default now(),
  anulado_en        timestamptz,
  anulado_motivo    text,
  check ((anulado_en is null) = (anulado_motivo is null))
);
create index on pago_recibido (documento_id);

-- R-77: un comprobante aprobado es un hecho: no cambian su proveedor, número, montos, moneda ni cuenta
-- (si algo está mal se anula y se registra de nuevo); el archivo sí se puede reemplazar.
create function chk_documento_aprobado() returns trigger language plpgsql as $$
begin
  if old.aprobado_en is not null and new.anulado_en is null and (
       new.empresa_id, new.proveedor_id, new.tipo, new.serie_numero, new.fecha_emision, new.moneda,
       new.base, new.igv, new.retencion, new.cuenta)
     is distinct from (old.empresa_id, old.proveedor_id, old.tipo, old.serie_numero, old.fecha_emision, old.moneda,
       old.base, old.igv, old.retencion, old.cuenta) then
    raise exception 'R-77: el comprobante ya está aprobado; para corregirlo, anúlalo y regístralo de nuevo';
  end if;
  if (new.aprobado_en is distinct from old.aprobado_en) and coalesce(current_setting('manya.aprobando', true), '') <> 'si' then
    raise exception 'R-77: la aprobación se hace con aprobar_documento_recibido';
  end if;
  if new.anulado_en is not null and old.anulado_en is null
     and exists (select 1 from pago_recibido p where p.documento_id = new.id and p.anulado_en is null) then
    raise exception 'R-14: el comprobante tiene pagos; anula primero los pagos';
  end if;
  return new;
end $$;
create trigger documento_recibido_r77 before update on documento_recibido
  for each row execute function chk_documento_aprobado();

-- Solo el Administrador (el financista) aprueba; hace falta el archivo del comprobante.
create function aprobar_documento_recibido(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if app_rol() is distinct from 'admin' then raise exception 'R-77: solo el Administrador aprueba un comprobante'; end if;
  if not exists (select 1 from documento_recibido where id = p_id and archivo is not null and anulado_en is null) then
    raise exception 'R-77: falta el archivo del comprobante (o está anulado)';
  end if;
  perform set_config('manya.aprobando', 'si', true);
  update documento_recibido set aprobado_en = now(), aprobado_por = auth.uid() where id = p_id and aprobado_en is null;
end $$;

-- Cuenta sugerida para un proveedor: la de su último comprobante aprobado (no se guarda: se calcula).
create view v_proveedor with (security_invoker = true) as
select p.*, (select d.cuenta from documento_recibido d where d.proveedor_id = p.id and d.aprobado_en is not null
                and d.anulado_en is null order by d.aprobado_en desc limit 1) as cuenta_sugerida
from proveedor p;

-- Estado de cada comprobante recibido (R-77): total = base + IGV − retención; lo pagado en la moneda del documento.
create view v_documento_recibido with (security_invoker = true) as
with p as (
  select pg.documento_id, sum(case when cb.moneda = d.moneda then pg.monto
                                   when d.moneda = 'USD' then pg.monto / pg.tc else pg.monto * pg.tc end) as pagado,
         max(pg.fecha) as ultimo_pago
  from pago_recibido pg join documento_recibido d on d.id = pg.documento_id join cuenta_bancaria cb on cb.id = pg.cuenta_id
  where pg.anulado_en is null group by 1)
select d.id, d.empresa_id, em.nombre as empresa, coalesce(em.prefijo_sheet, '') || d.serie_numero as numero,
       d.proveedor_id, pr.nombre as proveedor, pr.ruc, d.tipo, d.serie_numero, d.fecha_emision, d.fecha_vencimiento,
       d.moneda, d.base, d.igv, d.retencion, d.base + d.igv - d.retencion as total,
       coalesce(p.pagado, 0) as pagado, d.base + d.igv - d.retencion - coalesce(p.pagado, 0) as saldo, p.ultimo_pago,
       d.descripcion, d.cuenta, xc.nombre as cuenta_nombre, d.cuenta_sugerida,
       d.cuenta_sugerida is not null and d.cuenta is distinct from d.cuenta_sugerida as cambio_cuenta,
       d.archivo, d.aprobado_en, d.creado_en, d.anulado_motivo,
       case when d.anulado_en is not null then 'anulado'
            when d.aprobado_en is null then 'por_aprobar'
            when d.base + d.igv - d.retencion - coalesce(p.pagado, 0) <= 0.01 then 'pagado'
            when coalesce(d.fecha_vencimiento, d.fecha_emision) < current_date then 'vencido'
            when coalesce(p.pagado, 0) > 0 then 'pago_parcial'
            else 'por_pagar' end as estado
from documento_recibido d
join proveedor pr on pr.id = d.proveedor_id
left join empresa em on em.id = d.empresa_id
left join xero_cuenta xc on xc.codigo = d.cuenta
left join p on p.documento_id = d.id;

create view v_pago_recibido with (security_invoker = true) as
select pg.id, pg.documento_id, pg.fecha, pg.cuenta_id, cb.nombre as cuenta, cb.moneda as moneda_cuenta, pg.monto, pg.tc,
       pg.numero_operacion, pg.constancia, pg.anulado_en is not null as anulado
from pago_recibido pg join cuenta_bancaria cb on cb.id = pg.cuenta_id;

alter table proveedor enable row level security;
alter table documento_recibido enable row level security;
alter table pago_recibido enable row level security;
create policy opera on proveedor for all to authenticated
  using ((select app_rol()) in ('admin', 'tesoreria')) with check ((select app_rol()) in ('admin', 'tesoreria'));
create policy opera on documento_recibido for all to authenticated
  using ((select app_rol()) in ('admin', 'tesoreria')) with check ((select app_rol()) in ('admin', 'tesoreria'));
create policy opera on pago_recibido for all to authenticated
  using ((select app_rol()) in ('admin', 'tesoreria')) with check ((select app_rol()) in ('admin', 'tesoreria'));
grant select, insert, update on proveedor, documento_recibido, pago_recibido to authenticated;
grant select on v_proveedor, v_documento_recibido, v_pago_recibido to authenticated;
revoke all on function aprobar_documento_recibido(uuid) from public, anon;
grant execute on function aprobar_documento_recibido(uuid) to authenticated;

-- ---------------------------------------------------------------- bill en Xero (R-77)
-- La misma cola de envíos de las facturas emitidas: cada fila es un comprobante emitido o uno recibido.
alter table xero_documento alter column comprobante_id drop not null,
  add column documento_recibido_id uuid unique,
  add constraint xero_documento_origen check ((comprobante_id is null) <> (documento_recibido_id is null));

-- Al aprobarse un comprobante de una empresa que se lleva en la organización conectada, se encola su bill.
create function xero_encolar_bill() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.aprobado_en is not null and old.aprobado_en is null
     and exists (select 1 from xero_conexion x where x.id = 1 and new.empresa_id = any(x.empresas)) then
    insert into xero_documento (documento_recibido_id) values (new.id) on conflict (documento_recibido_id) do nothing;
  end if;
  return null;
end $$;
create trigger documento_recibido_xero after update of aprobado_en on documento_recibido
  for each row execute function xero_encolar_bill();

-- Lo que se envía a Xero: bill (ACCPAY) con el número con el prefijo de su empresa ("MM " para Manya Media, como en
-- los emitidos), una línea con su base y la cuenta elegida, IGV de compras si lo tiene, y la retención de 4ta
-- categoría como línea negativa. En modo prueba entra como borrador "PRUEBA-…".
create function xero_bills_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(f order by f ->> 'documento'), '[]'::jsonb) from (
    select jsonb_build_object(
      'documento', x.id,
      'ruc', pr.ruc,
      'contacto', pr.nombre,
      'factura', jsonb_build_object(
        'Type', 'ACCPAY',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'InvoiceNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || coalesce(em.prefijo_sheet, '') || d.serie_numero,
        'Reference', case when cfg.xero_modo_prueba then 'PRUEBA ERP · ' else 'ERP · ' end || d.tipo::text,
        'Date', d.fecha_emision,
        'DueDate', coalesce(d.fecha_vencimiento, d.fecha_emision),
        'CurrencyCode', d.moneda,
        'LineAmountTypes', 'Exclusive',
        'LineItems', jsonb_build_array(jsonb_build_object(
            'Description', d.descripcion, 'Quantity', 1, 'UnitAmount', d.base, 'AccountCode', d.cuenta,
            'TaxType', case when d.igv > 0 then cfg.xero_impuesto_compra else cfg.xero_impuesto_sin_igv end))
          || case when d.retencion > 0 then jsonb_build_array(jsonb_build_object(
            'Description', 'Retención de 4ta categoría', 'Quantity', 1, 'UnitAmount', -d.retencion,
            'AccountCode', cfg.xero_cuenta_retencion, 'TaxType', cfg.xero_impuesto_sin_igv)) else '[]'::jsonb end)
    ) f
    from xero_documento x join documento_recibido d on d.id = x.documento_recibido_id
    join proveedor pr on pr.id = d.proveedor_id
    left join empresa em on em.id = d.empresa_id
    cross join config cfg
    where x.estado in ('pendiente', 'error') and x.intentos < 5 and d.anulado_en is null
    order by x.id limit p_limite
  ) y(f);
$$;

-- Adjuntos pendientes: el PDF de un comprobante emitido (carpeta 'comprobantes') o el archivo de uno recibido
-- (carpeta 'recibidos').
create or replace function xero_adjuntos_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'documento', a.id, 'xero_id', a.xero_id, 'ruta', a.ruta, 'carpeta', a.carpeta,
           'nombre', regexp_replace(coalesce(a.xero_numero, a.numero, 'comprobante'), '[^A-Za-z0-9._-]+', '_', 'g')
                     || coalesce(substring(a.ruta from '(\.[A-Za-z0-9]{2,4})$'), '.pdf'))), '[]')
  from (select d.id, d.xero_id, d.xero_numero, coalesce(c.archivo_pdf, r.archivo) as ruta,
               case when c.id is not null then 'comprobantes' else 'recibidos' end as carpeta,
               coalesce(c.serie_numero, r.serie_numero) as numero
        from xero_documento d
        left join comprobante c on c.id = d.comprobante_id
        left join documento_recibido r on r.id = d.documento_recibido_id
        where d.estado = 'enviado' and d.xero_id is not null and d.adjunto_intentos < 5
          and coalesce(c.archivo_pdf, r.archivo) is not null
          and coalesce(c.archivo_pdf, r.archivo) is distinct from d.adjunto_ruta
        order by d.id limit p_limite) a
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_bills_pendientes(int)', 'xero_cuentas_guardar(jsonb)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- xero-sync cada minuto también si hay un bill pendiente (ya lo cubre: la cola es la misma xero_documento).

-- Carpeta privada para los comprobantes recibidos (solo donde existe Storage).
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public) values ('recibidos', 'recibidos', false) on conflict (id) do nothing;
    execute $p$create policy recibidos_lectura on storage.objects for select to authenticated
             using (bucket_id = 'recibidos' and (select public.app_rol() in ('admin', 'tesoreria')))$p$;
    execute $p$create policy recibidos_alta on storage.objects for insert to authenticated
             with check (bucket_id = 'recibidos' and (select public.app_rol() in ('admin', 'tesoreria')))$p$;
  end if;
end $$;
