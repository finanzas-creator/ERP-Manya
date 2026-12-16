-- 075 · Facturar por partes (R-85): montos libres por factura; la cuota se divide al emitir y lo facturado de una
-- venta nunca supera su monto. Todo en una sola transacción: si la emisión falla, nada queda dividido.
create function emitir_comprobante_montos(
  p_empresa smallint, p_tipo tipo_comprobante, p_serie_numero text, p_fecha_emision date,
  p_cuotas uuid[], p_montos numeric[], p_fecha_limite date default null, p_pct_detraccion numeric default null
) returns uuid language plpgsql as $$
declare q cuota; m numeric; cid uuid; excede text;
begin
  if p_montos is not null and coalesce(array_length(p_montos, 1), 0) <> coalesce(array_length(p_cuotas, 1), 0) then
    raise exception 'R-85: cada cuota necesita su monto a facturar';
  end if;
  for i in 1 .. coalesce(array_length(p_cuotas, 1), 0) loop
    m := p_montos[i];
    continue when m is null;
    select * into q from cuota where id = p_cuotas[i] and anulado_en is null for update;
    if q.id is null then raise exception 'R-85: la cuota no existe o está anulada'; end if;
    if m <= 0 then raise exception 'R-85: el monto a facturar debe ser mayor que cero'; end if;
    if m > q.monto_neto + 0.005 then
      raise exception 'R-85: no se puede facturar más que la cuota (% sin IGV)', q.monto_neto;
    end if;
    if m < q.monto_neto - 0.005 then
      if exists (select 1 from pago where cuota_id = q.id and anulado_en is null) then
        raise exception 'R-85: la cuota "%" tiene pagos; no se divide', q.concepto;
      end if;
      -- la parte facturada se queda en la cuota; el saldo por facturar pasa a una cuota nueva del plan (R-10)
      update cuota set monto_neto = m where id = q.id;
      insert into cuota (venta_id, orden, concepto, monto_neto, fecha_limite)
      values (q.venta_id, (select max(orden) + 1 from cuota where venta_id = q.venta_id),
              case when q.concepto like '% (saldo)' then q.concepto else q.concepto || ' (saldo)' end,
              q.monto_neto - m, q.fecha_limite);
    end if;
  end loop;

  cid := emitir_comprobante(p_empresa, p_tipo, p_serie_numero, p_fecha_emision, p_cuotas, p_fecha_limite, p_pct_detraccion);

  -- R-85: lo facturado de una venta nunca supera su monto neto (tolerancia de redondeo de R-33)
  select v.codigo into excede
  from venta v
  join lateral (select coalesce(sum(c.monto_neto), 0) as facturado from cuota c
                where c.venta_id = v.id and c.anulado_en is null and comprobante_vigente(c.comprobante_id)) f on true
  where v.id in (select venta_id from cuota where id = any(p_cuotas))
    and a_usd(f.facturado - v.monto_neto, v.moneda, v.fecha_contrato) > tolerancia_usd(a_usd(v.monto_neto, v.moneda, v.fecha_contrato))
  limit 1;
  if excede is not null then
    raise exception 'R-85: con este comprobante lo facturado de la venta % supera el monto del contrato', excede;
  end if;
  return cid;
end $$;
grant execute on function emitir_comprobante_montos(smallint, tipo_comprobante, text, date, uuid[], numeric[], date, numeric) to authenticated;
