-- R-65 equipo sin duplicados · R-47 etapa de cobranza · R-66 tablero y alertas coherentes con los números
do $$
declare r record; n int;
begin
  -- R-65: una persona con sueldo en planilla y un bono por honorarios cuenta una vez, en planilla
  update planilla set tipo_recibo = 'Planilla' where persona_id = 2 and periodo = '2026-01-01';
  insert into planilla (periodo, persona_id, sub_area_id, moneda, costo_total, tipo_recibo) values ('2026-01-01', 2, 1, 'PEN', 375, 'RH');
  select * into r from v_equipo_mes where periodo = '2026-01-01' and modalidad is null;
  assert r.personas = 3, format('R-65 personas únicas: %s', r.personas);
  assert round(r.costo_usd) = 1800 and round(r.costo_promedio_usd) = 600, format('R-65 costo y promedio: %s', r);
  assert (select personas from v_equipo_mes where periodo = '2026-01-01' and modalidad = 'Planilla') = 1, 'R-65 modalidad principal';
  assert not exists (select 1 from v_equipo_mes where periodo = '2026-01-01' and modalidad = 'RH'), 'R-65 el bono no suma una persona';
  assert (select sum(personas) from v_equipo_mes where periodo = '2026-01-01' and modalidad is not null) = 3, 'R-65 las modalidades suman el total';

  -- R-47: etapas por días de atraso (umbrales de config)
  assert etapa_cobranza(0) is null and etapa_cobranza(10) = 'recordatorio' and etapa_cobranza(45) = 'gestion'
     and etapa_cobranza(75) = 'moroso' and etapa_cobranza(120) = 'carta_notarial' and etapa_cobranza(200) = 'demanda'
     and etapa_cobranza(400) = 'castigo', 'R-47 etapas';
  update config set cobranza_carta_dias = 70;
  assert etapa_cobranza(75) = 'carta_notarial', 'R-47 los días se configuran';
  update config set cobranza_carta_dias = 90;

  -- R-66: el tablero suma lo mismo que la rentabilidad
  assert not exists (select 1 from v_gerencia_mes m join v_gp_agencia_mes g using (periodo)
                     where abs(m.gp_usd - g.gp_usd) > 0.01 or abs(m.ingresos_usd - m.costos_usd - m.gp_usd) > 0.01), 'R-66 GP del tablero';
  -- R-63: los clientes de cada mes suman las líneas con ingresos (el costo de una línea sin ingresos ese mes
  -- y el overhead quedan a nivel línea y agencia)
  assert not exists (
    select 1 from (select periodo, sum(gp_usd) gp from v_gp_cliente_mes group by 1) c
    full join (select periodo, sum(gp_usd) gp from v_gp_linea_mes where linea_id is not null and ingreso_usd > 0 group by 1) l using (periodo)
    where abs(coalesce(c.gp, 0) - coalesce(l.gp, 0)) > 0.01), 'R-63 clientes = líneas';

  -- R-66: alertas coherentes con los números del mes
  for r in select * from v_gerencia_mes loop
    assert (r.gp_usd < 0) = exists (select 1 from alertas_gerencia(r.periodo) a where a.codigo = 'resultado_negativo'),
      format('R-66 resultado negativo %s', r.periodo);
    assert coalesce(r.planilla_pct > (cfg()).meta_planilla_pct, false) = exists (select 1 from alertas_gerencia(r.periodo) a where a.codigo = 'planilla_alta'),
      format('R-66 planilla alta %s', r.periodo);
  end loop;
  -- se devuelven ordenadas de lo macro a lo micro
  for r in select periodo from v_gerencia_mes loop
    assert (select array_agg(orden) from alertas_gerencia(r.periodo)) = (select array_agg(orden order by orden) from alertas_gerencia(r.periodo)),
      'R-66 orden macro a micro';
  end loop;
end $$;
