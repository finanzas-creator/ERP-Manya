-- 081 · Prevención de errores humanos al registrar (R-88): un bloqueo (cobro/pago con fecha futura) y avisos que la
-- pantalla muestra antes de guardar. Cada aviso vive aquí, una sola vez.

create function r88_fecha_no_futura() returns trigger language plpgsql as $$
begin
  if new.fecha > (now() at time zone 'America/Lima')::date then
    raise exception 'R-88: la fecha del pago no puede ser futura';
  end if;
  return new;
end $$;
create trigger pago_r88 before insert or update of fecha on pago for each row execute function r88_fecha_no_futura();
create trigger pago_recibido_r88 before insert or update of fecha on pago_recibido for each row execute function r88_fecha_no_futura();

-- Cobros: p_tipo 'cuota' o 'comprobante'; monto en la moneda de la cuenta (como se registra).
create function avisos_cobro(p_tipo text, p_id uuid, p_fecha date, p_monto numeric, p_cuenta smallint, p_tc numeric,
                             p_operacion text) returns text[] language plpgsql stable as $$
declare a text[] := '{}'; mon moneda; saldo numeric; emp smallint; cta cuenta_bancaria; m numeric; sunat numeric;
        cuotas uuid[]; op text := nullif(trim(p_operacion), ''); x record;
begin
  if p_tipo = 'cuota' then
    select q.moneda, q.saldo, cp.empresa_id into mon, saldo, emp
    from v_cuota q left join comprobante cp on cp.id = q.comprobante_id where q.id = p_id;
    cuotas := array[p_id];
  else
    select f.moneda, f.saldo, f.empresa_id into mon, saldo, emp from v_facturacion f where f.id = p_id;
    select array_agg(id) into cuotas from cuota where comprobante_id = p_id and anulado_en is null;
  end if;
  select * into cta from cuenta_bancaria where id = p_cuenta;
  m := case when cta.moneda = mon then p_monto when cta.moneda = 'PEN' then p_monto / nullif(p_tc, 0) else p_monto * p_tc end;

  if op is not null then
    select p.fecha, p.monto, c.moneda into x from pago p join cuenta_bancaria c on c.id = p.cuenta_id
    where p.anulado_en is null and lower(trim(p.numero_operacion)) = lower(op) limit 1;
    if found then a := a || format('Ya hay un cobro con la operación %s (%s, %s %s): ¿es el mismo?', op, to_char(x.fecha, 'DD/MM/YYYY'), x.moneda, x.monto); end if;
  end if;
  if exists (select 1 from pago p where p.anulado_en is null and p.cuota_id = any(cuotas) and p.fecha = p_fecha
             and abs(p.monto - p_monto) < 0.01) then
    a := a || 'Ya se registró un cobro de ese monto ese mismo día en esta factura: ¿es el mismo?'::text;
  end if;
  if saldo is not null and m > saldo + 0.01 then
    a := a || format('El monto (%s %s) es mayor que el saldo pendiente (%s %s).', mon, round(m, 2), mon, round(saldo, 2));
  end if;
  if p_fecha < (now() at time zone 'America/Lima')::date - 60 then
    a := a || 'La fecha del cobro tiene más de 60 días: revisa que sea correcta.'::text;
  end if;
  if emp is not null and cta.empresa_id is not null and cta.empresa_id <> emp then
    a := a || 'La cuenta es de la otra empresa: quedará para regularizar entre empresas (R-39).'::text;
  end if;
  if cta.moneda <> mon then
    select venta into sunat from tipo_cambio_sunat where fecha <= p_fecha order by fecha desc limit 1;
    if sunat is not null and abs(p_tc / sunat - 1) > 0.03 then
      a := a || format('El tipo de cambio (%s) se aleja más de 3%% del TC SUNAT de ese día (%s).', p_tc, sunat);
    end if;
  end if;
  return a;
end $$;

create function avisos_venta(p_cliente uuid, p_servicio int, p_fecha date, p_monto numeric, p_moneda moneda)
returns text[] language plpgsql stable as $$
declare a text[] := '{}'; x record; prom numeric; n int; otra int;
begin
  for x in select v.codigo, v.fecha_contrato, v.monto_neto, v.moneda from v_venta v
           where v.cliente_id = p_cliente and v.servicio_id = p_servicio and abs(v.fecha_contrato - p_fecha) <= 7
             and v.moneda = p_moneda and abs(v.monto_neto - p_monto) <= greatest(0.1 * p_monto, 1) limit 3 loop
    a := a || format('Posible duplicado: %s del %s por %s %s (mismo cliente y servicio).', x.codigo, to_char(x.fecha_contrato, 'DD/MM/YYYY'), x.moneda, x.monto_neto);
  end loop;
  select avg(v.monto_neto), count(*) into prom, n from v_venta v
  where v.servicio_id = p_servicio and v.moneda = p_moneda and v.fecha_contrato >= p_fecha - 365
    and (v.cliente_id = p_cliente or not exists (select 1 from v_venta w where w.cliente_id = p_cliente and w.servicio_id = p_servicio
                                                  and w.moneda = p_moneda and w.fecha_contrato >= p_fecha - 365));
  if n >= 3 and prom > 0 and p_monto > 5 * prom then
    a := a || format('El monto es %s veces lo habitual (promedio %s %s): revisa que no tenga un cero de más.', round(p_monto / prom, 1), p_moneda, round(prom, 2));
  end if;
  select count(*), count(*) filter (where v.moneda <> p_moneda) into n, otra from v_venta v
  where v.cliente_id = p_cliente and v.fecha_contrato >= p_fecha - 365;
  if n >= 3 and otra >= 0.8 * n then
    a := a || format('Este cliente suele contratar en %s: revisa la moneda.', case p_moneda when 'USD' then 'soles' else 'dólares' end);
  end if;
  if abs(p_fecha - (now() at time zone 'America/Lima')::date) > 60 then
    a := a || 'La fecha de contrato está a más de 60 días de hoy: revisa que sea correcta.'::text;
  end if;
  return a;
end $$;

create function avisos_planilla(p_periodo date, p_persona int, p_tipo_recibo text, p_excluir uuid default null)
returns text[] language sql stable as $$
  select case when exists (select 1 from planilla p where p.periodo = date_trunc('month', p_periodo)::date and p.persona_id = p_persona
                             and p.anulado_en is null and p.id is distinct from p_excluir
                             and lower(trim(coalesce(p.tipo_recibo, ''))) = lower(trim(coalesce(p_tipo_recibo, ''))))
              then array['Esta persona ya está en la planilla del mes con el mismo tipo de recibo: ¿es un duplicado? (planilla y RH a la vez sí es válido)']
              else '{}'::text[] end
$$;

grant execute on function avisos_cobro(text, uuid, date, numeric, smallint, numeric, text),
  avisos_venta(uuid, int, date, numeric, moneda), avisos_planilla(date, int, text, uuid) to authenticated;
