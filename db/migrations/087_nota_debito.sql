-- 087 · Nota de débito (R-90): comprobante propio (serie y correlativo) que factura un cargo adicional de la venta de
-- la factura que modifica; se cobra como cualquier factura y va a Xero como factura nueva.
alter table comprobante add column modifica_id uuid references comprobante;   -- R-90: la factura que modifica la nota
alter table comprobante add constraint nota_debito_modifica check (tipo <> 'nota_debito' or modifica_id is not null) not valid;
-- emitir_nota_debito deja en la transacción qué factura modifica; así toda nota de débito nace con su referencia
create function nota_debito_referencia() returns trigger language plpgsql as $$
begin
  if new.tipo = 'nota_debito' and new.modifica_id is null then
    new.modifica_id := nullif(current_setting('manya.nota_debito_de', true), '')::uuid;
  end if;
  return new;
end $$;
create trigger comprobante_nota_debito before insert on comprobante for each row execute function nota_debito_referencia();

create or replace function tipo_comprobante_sheet(t tipo_comprobante) returns text language sql immutable as $$
  select case t when 'factura' then 'Factura' when 'boleta' then 'Boleta'
                when 'recibo_honorarios' then 'Recibo' when 'comanda' then 'Comanda' when 'nota_debito' then 'Nota de débito' end
$$;

create function emitir_nota_debito(p_comprobante uuid, p_serie_numero text, p_fecha date, p_concepto text,
                                   p_monto_neto numeric, p_fecha_limite date default null, p_pct_detraccion numeric default null)
returns uuid language plpgsql as $$
declare c comprobante; v venta; q uuid; nid uuid;
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then
    raise exception 'R-90: solo Administrador o Tesorería emiten notas de débito';
  end if;
  select * into c from comprobante where id = p_comprobante and anulado_en is null;
  if c.id is null or c.tipo not in ('factura', 'boleta') then raise exception 'R-90: la nota de débito modifica una factura o boleta vigente'; end if;
  if coalesce(trim(p_concepto), '') = '' then raise exception 'R-90: indica el concepto (mora, aumento…)'; end if;
  if p_monto_neto is null or p_monto_neto <= 0 then raise exception 'R-90: el monto (sin IGV) debe ser mayor que cero'; end if;
  select v2.* into v from cuota cq join venta v2 on v2.id = cq.venta_id
  where cq.comprobante_id = c.id and cq.anulado_en is null order by cq.orden limit 1;
  -- el cargo se suma a la venta y queda como una cuota más del plan (R-10)
  update venta set monto_neto = monto_neto + p_monto_neto where id = v.id;
  insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite)
  values (v.id, (select max(orden) + 1 from cuota where venta_id = v.id), 'Nota de débito: ' || trim(p_concepto), p_monto_neto,
          coalesce(p_fecha_limite, p_fecha))
  returning id into q;
  perform set_config('manya.nota_debito_de', c.id::text, true);
  nid := emitir_comprobante_montos(c.empresa_id, 'nota_debito', p_serie_numero, p_fecha, array[q], null, p_fecha_limite,
                                   coalesce(p_pct_detraccion, detraccion_sugerida('factura', array[q], p_fecha)), c.razon_social_id);
  perform set_config('manya.nota_debito_de', '', true);
  return nid;
end $$;
grant execute on function emitir_nota_debito(uuid, text, date, text, numeric, date, numeric) to authenticated;

-- R-90: a Xero como factura nueva (mismo envío que facturas y boletas)
create or replace function xero_encolar_comprobante() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not (cfg()).datos_desde_sheet                                    -- R-72: solo con el sistema como fuente
     and new.tipo in ('factura', 'boleta', 'nota_debito')
     and exists (select 1 from xero_conexion x where x.id = 1 and new.empresa_id = any(x.empresas)) then
    insert into xero_documento (comprobante_id) values (new.id) on conflict do nothing;
  end if;
  return null;
end $$;
