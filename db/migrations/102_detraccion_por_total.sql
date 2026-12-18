-- 102 · La detracción sugerida (R-22) también para lo que aún no tiene cuota (lo que falta facturar de un contrato,
-- que se elige al emitir): una sola regla, por total del comprobante. detraccion_sugerida la usa para sus cuotas.
create function detraccion_por_total(p_tipo tipo_comprobante, p_total numeric, p_moneda moneda, p_con_igv boolean, p_fecha date)
returns numeric language sql stable as $$
  select case when p_tipo = 'factura' and p_con_igv
               and case when p_moneda = 'PEN' then p_total else p_total * tc_de(p_fecha) end > (cfg()).detraccion_umbral_pen
              then (cfg()).detraccion_pct else 0 end
$$;
grant execute on function detraccion_por_total(tipo_comprobante, numeric, moneda, boolean, date) to authenticated;

create or replace function detraccion_sugerida(p_tipo tipo_comprobante, p_cuotas uuid[], p_fecha date) returns numeric
language sql stable as $$
  select detraccion_por_total(p_tipo, sum(case when q.moneda = 'PEN' then q.total else q.total * tc_de(p_fecha) end),
                              'PEN', sum(q.igv) > 0, p_fecha)
  from v_cuota q where q.id = any(p_cuotas)
$$;
