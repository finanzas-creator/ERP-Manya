-- R-74: en la organización de Xero (Templates) se llevan las dos empresas: Templates y Manya Media. La conexión
-- cubre una lista de empresas (las marca el Administrador) y el número va con el prefijo de su empresa ("MM ").
alter table xero_conexion add column empresas smallint[] not null default '{}';   -- empresa.id
update xero_conexion set empresas = array[empresa_id] where empresa_id is not null;

drop view v_xero_conexion;
drop function xero_asignar_empresa(smallint);
alter table xero_conexion drop column empresa_id;
create view v_xero_conexion with (security_invoker = false) as
select c.organizacion, c.conectado_en, u.email as conectado_por, c.renovado_en, c.scopes,
       case when c.caida_en is not null and c.caida_en > coalesce(c.renovado_en, c.conectado_en)
            then 'caida' else 'activa' end as estado,
       c.caida_en, c.caida_error, c.empresas
from xero_conexion c left join usuario u on u.id = c.conectado_por
where (select app_rol()) = 'admin';
revoke all on v_xero_conexion from anon;
grant select on v_xero_conexion to authenticated;

create function xero_asignar_empresas(p_empresas smallint[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if (select app_rol()) is distinct from 'admin' then raise exception 'R-80: solo el Administrador'; end if;
  update xero_conexion set empresas = coalesce(p_empresas, '{}') where id = 1;
end $$;
revoke all on function xero_asignar_empresas(smallint[]) from public, anon;
grant execute on function xero_asignar_empresas(smallint[]) to authenticated;

create or replace function xero_encolar_comprobante() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not (cfg()).datos_desde_sheet                                    -- R-72: solo con el sistema como fuente
     and new.tipo in ('factura', 'boleta')
     and exists (select 1 from xero_conexion x where x.id = 1 and new.empresa_id = any(x.empresas)) then
    insert into xero_documento (comprobante_id) values (new.id) on conflict do nothing;
  end if;
  return null;
end $$;

-- El número lleva el prefijo de la empresa (R-74).
create or replace function xero_facturas_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(f order by f->>'documento'), '[]'::jsonb) from (
    select jsonb_build_object(
      'documento', d.id,
      'ruc', rs.numero,
      'contacto', coalesce(rs.nombre, cl.razon_social),
      'factura', jsonb_build_object(
        'Type', 'ACCREC',
        'Status', case when cfg.xero_modo_prueba then 'DRAFT' else 'AUTHORISED' end,
        'InvoiceNumber', case when cfg.xero_modo_prueba then 'PRUEBA-' else '' end || coalesce(em.prefijo_sheet, '') || c.serie_numero,
        'Reference', case when cfg.xero_modo_prueba then 'PRUEBA ERP · ' else 'ERP · ' end || coalesce(v1.codigo_legacy, v1.codigo),
        'Date', c.fecha_emision,
        'DueDate', coalesce(c.fecha_limite, c.fecha_emision),
        'CurrencyCode', v1.moneda,
        'LineAmountTypes', 'Exclusive',
        'LineItems', (select jsonb_agg(jsonb_build_object(
            'Description', s.nombre || coalesce(' · ' || q.concepto, '') || ' · ' || coalesce(v.codigo_legacy, v.codigo),
            'Quantity', 1,
            'UnitAmount', round(q.monto_neto, 2),
            'AccountCode', coalesce(xs.cuenta, xc.cuenta),
            'TaxType', case when v.pct_igv > 0 then cfg.xero_impuesto_igv else cfg.xero_impuesto_sin_igv end)
            order by v.fecha_contrato, q.orden)
          from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          left join xero_cuenta_venta xs on xs.servicio_id = s.id
          left join xero_cuenta_venta xc on xc.categoria_id = s.categoria_id
          where q.comprobante_id = c.id and q.anulado_en is null)),
      'sin_cuenta', (select string_agg(distinct s.nombre, ', ') from cuota q join venta v on v.id = q.venta_id
          join servicio_contratado sc on sc.id = v.servicio_contratado_id join servicio s on s.id = sc.servicio_id
          where q.comprobante_id = c.id and q.anulado_en is null
            and not exists (select 1 from xero_cuenta_venta x where x.servicio_id = s.id or x.categoria_id = s.categoria_id))
    ) f
    from xero_documento d join comprobante c on c.id = d.comprobante_id
    left join empresa em on em.id = c.empresa_id
    cross join config cfg
    left join razon_social rs on rs.id = c.razon_social_id
    cross join lateral (select v.* from cuota q join venta v on v.id = q.venta_id
                        where q.comprobante_id = c.id order by q.orden limit 1) v1
    join servicio_contratado sc1 on sc1.id = v1.servicio_contratado_id join cliente cl on cl.id = sc1.cliente_id
    where d.estado in ('pendiente', 'error') and d.intentos < 5 and c.anulado_en is null
    order by d.id limit p_limite
  ) x(f);
$$;
