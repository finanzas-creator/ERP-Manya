-- 067 · Constancia también en los cobros de clientes (como en los pagos a proveedores): se sube al registrar el
-- cobro o después, y se adjunta a su factura en Xero. También se puede subir después la de un pago a proveedor. R-43, R-78.
alter table pago add column constancia text;   -- constancia del depósito (carpeta 'constancias'); la misma en toda la operación

create or replace view v_pago with (security_invoker = true) as
select pg.id, pg.cuota_id, pg.fecha, pg.cuenta_id, cb.nombre as cuenta, cb.es_detraccion, pg.monto,
       cb.moneda as moneda_cuenta, pg.tc,
       s.signo * case when cb.moneda = 'USD' then pg.monto else pg.monto / pg.tc end as monto_usd,
       s.signo * case when cb.moneda = v.moneda then pg.monto
                      when v.moneda = 'USD' then pg.monto / pg.tc
                      else pg.monto * pg.tc end as monto_moneda_venta,
       c.venta_id, pg.operacion, pg.numero_operacion, pg.es_devolucion, pg.detalle, pg.constancia
from pago pg
join cuenta_bancaria cb on cb.id = pg.cuenta_id
join cuota c on c.id = pg.cuota_id
join venta v on v.id = c.venta_id
cross join lateral (select case when pg.es_devolucion then -1 else 1 end as signo) s
where pg.anulado_en is null;

create or replace view v_operacion_pago with (security_invoker = true) as
select operacion, min(fecha) as fecha, min(cuenta) as cuenta, bool_or(es_detraccion) as es_detraccion,
       bool_or(es_devolucion) as es_devolucion, min(moneda_cuenta::text)::moneda as moneda_cuenta, min(tc) as tc,
       sum(monto) as monto, sum(monto_usd) as monto_usd, count(*) as cuotas, min(numero_operacion) as numero_operacion,
       min(detalle) as detalle, array_agg(distinct venta_id) as ventas, array_agg(cuota_id) as cuotas_ids,
       min(constancia) as constancia
from v_pago group by operacion;

-- R-32 con la constancia del depósito.
drop function registrar_pago_comprobante(uuid, date, smallint, numeric, numeric, text);
create function registrar_pago_comprobante(
  p_comprobante uuid, p_fecha date, p_cuenta smallint, p_monto numeric, p_tc numeric default 1,
  p_numero_operacion text default null, p_constancia text default null
) returns int language plpgsql as $$
declare q record; total_saldo numeric; n int; i int := 0; asignado numeric := 0; parte numeric; op uuid := gen_random_uuid();
begin
  select sum(saldo), count(*) into total_saldo, n from v_cuota where comprobante_id = p_comprobante and saldo > 0;
  if coalesce(n, 0) = 0 then raise exception 'R-32: el comprobante no tiene saldo pendiente'; end if;
  for q in select id, saldo from v_cuota where comprobante_id = p_comprobante and saldo > 0 order by orden, id loop
    i := i + 1;
    parte := case when i = n then p_monto - asignado else round(p_monto * q.saldo / total_saldo, 2) end;
    asignado := asignado + parte;
    if parte > 0 then
      insert into pago (cuota_id, fecha, cuenta_id, monto, tc, operacion, numero_operacion, constancia)
      values (q.id, p_fecha, p_cuenta, parte, p_tc, op, nullif(trim(p_numero_operacion), ''), p_constancia);
    end if;
  end loop;
  return n;
end $$;

-- R-43: subir (o reemplazar) después la constancia de un cobro: va a toda la operación.
create function adjuntar_constancia_cobro(p_operacion uuid, p_ruta text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then raise exception 'R-43: solo Administrador o tesorería suben constancias'; end if;
  if coalesce(trim(p_ruta), '') = '' then raise exception 'R-43: falta el archivo de la constancia'; end if;
  update pago set constancia = p_ruta where operacion = p_operacion and anulado_en is null;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'R-43: la operación no existe o está anulada'; end if;
  return n;
end $$;

-- R-77: subir (o reemplazar) después la constancia de un pago a proveedor.
create function adjuntar_constancia_pago_recibido(p_pago uuid, p_ruta text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(app_rol()::text, '') not in ('admin', 'tesoreria') then raise exception 'R-77: solo Administrador o tesorería suben constancias'; end if;
  if coalesce(trim(p_ruta), '') = '' then raise exception 'R-77: falta el archivo de la constancia'; end if;
  update pago_recibido set constancia = p_ruta where id = p_pago and anulado_en is null;
  if not found then raise exception 'R-77: el pago no existe o está anulado'; end if;
end $$;

revoke execute on function registrar_pago_comprobante(uuid, date, smallint, numeric, numeric, text, text),
  adjuntar_constancia_cobro(uuid, text), adjuntar_constancia_pago_recibido(uuid, text) from public, anon;
grant execute on function registrar_pago_comprobante(uuid, date, smallint, numeric, numeric, text, text),
  adjuntar_constancia_cobro(uuid, text), adjuntar_constancia_pago_recibido(uuid, text) to authenticated;

-- R-78: constancias por adjuntar en Xero: la del pago a proveedor a su bill y la del cobro a su factura.
create or replace function xero_pago_adjuntos_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'pago', a.id, 'xero_id', a.documento_xero, 'ruta', a.ruta, 'carpeta', 'constancias',
           'nombre', regexp_replace('Constancia ' || coalesce('Op ' || a.numero_operacion, to_char(a.fecha, 'YYYY-MM-DD')) || ' ' || coalesce(a.xero_numero, ''),
                                    '[^A-Za-z0-9._-]+', '_', 'g')
                     || coalesce(substring(a.ruta from '(\.[A-Za-z0-9]{2,4})$'), '.pdf'))), '[]')
  from (select * from (
          select x.id, d.xero_id as documento_xero, d.xero_numero, pr.constancia as ruta,
                 nullif(trim(pr.numero_operacion), '') as numero_operacion, pr.fecha
          from xero_pago x
          join pago_recibido pr on pr.id = x.pago_recibido_id
          join xero_documento d on d.documento_recibido_id = pr.documento_id and d.estado = 'enviado' and d.xero_id is not null
          where x.estado = 'enviado' and x.adjunto_intentos < 5 and pr.anulado_en is null
            and pr.constancia is not null and pr.constancia is distinct from x.adjunto_ruta
          union all
          select x.id, d.xero_id, d.xero_numero, c.constancia, c.numero_operacion, c.fecha
          from xero_pago x
          join lateral (select min(p.constancia) as constancia, nullif(trim(min(p.numero_operacion)), '') as numero_operacion,
                               min(p.fecha) as fecha
                        from pago p join cuota q on q.id = p.cuota_id
                        where p.operacion = x.operacion and q.comprobante_id is not distinct from x.comprobante_id
                          and p.anulado_en is null) c on true
          join xero_documento d on d.comprobante_id = x.comprobante_id and d.estado = 'enviado' and d.xero_id is not null
          where x.operacion is not null and x.estado = 'enviado' and x.adjunto_intentos < 5
            and c.constancia is not null and c.constancia is distinct from x.adjunto_ruta) t
        order by id limit p_limite) a
$$;

notify pgrst, 'reload schema';
