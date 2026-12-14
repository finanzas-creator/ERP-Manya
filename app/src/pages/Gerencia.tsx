import { useState, type ReactNode } from 'react'
import { useQuery } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { Bar, BarChart, CartesianGrid, Cell, ComposedChart, LabelList, Legend, Line, LineChart, ReferenceLine, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts'
import { ok, supabase } from '../lib/supabase'
import { entero, MESES, mesActual, mesLargo, pct, sumarMeses, usd } from '../lib/formato'
import { Card, Kpi, Nota, SelectorMes, Tabla, Titulo } from '../components/ui'

/**
 * Tablero de gerencia (R-66): de lo macro a lo micro — alertas y qué hacer, agencia, equipo (R-65),
 * líneas (R-62), clientes (R-63), cobranza por etapa (R-47) y renovaciones (R-53/R-54).
 * Cada sección se despliega; todos los números vienen de vistas (la app no calcula reglas).
 */
export default function Gerencia() {
  const meses = useQuery({ queryKey: ['gerencia-mes'], queryFn: async () => ok(await supabase.from('v_kpi_gerencia_mes').select('*').order('periodo')) })
  const ultimo = meses.data?.filter((m) => (m.planilla_usd ?? 0) > 0 && m.periodo! <= mesActual()).at(-1)?.periodo ?? sumarMeses(mesActual(), -1)
  const [elegido, setMes] = useState<string | null>(null)
  const mes = elegido ?? ultimo
  const hasta = (m: string) => (meses.data ?? []).filter((x) => x.periodo! <= m)
  const serie = hasta(mes).slice(-15)
  const g = serie.at(-1)?.periodo === mes ? serie.at(-1) : undefined
  const g12 = meses.data?.find((x) => x.periodo === sumarMeses(mes, -12))

  const metas = useQuery({ queryKey: ['gerencia-metas'], queryFn: async () => (ok(await supabase.rpc('kpi_metas_gerencia')) as Metas[])[0] })
  const alertas = useQuery({ queryKey: ['gerencia-alertas', mes], queryFn: async () => ok(await supabase.rpc('kpi_alertas_gerencia', { p_periodo: mes })) as Alerta[] })
  const equipo = useQuery({ queryKey: ['gerencia-equipo'], queryFn: async () => ok(await supabase.from('v_kpi_equipo_mes').select('*').order('periodo')) })
  const lineas = useQuery({
    queryKey: ['gerencia-lineas', mes],
    queryFn: async () => ok(await supabase.from('v_kpi_linea_mes').select('*').gte('periodo', sumarMeses(mes, -2)).lte('periodo', mes)),
  })
  const clientes = useQuery({
    queryKey: ['gerencia-clientes', mes],
    queryFn: async () => ok(await supabase.rpc('kpi_gp_cliente', { p_desde: sumarMeses(mes, -2), p_hasta: mes })) as ClienteGp[],
  })
  const cobranza = useQuery({ queryKey: ['gerencia-cobranza'], queryFn: async () => ok(await supabase.from('v_kpi_cobranza_etapa').select('*').order('etapa_orden', { ascending: false }).order('vencido_usd', { ascending: false })) })
  const etapas = useQuery({ queryKey: ['etapas-cobranza'], staleTime: Infinity, queryFn: async () => ok(await supabase.from('etapa_cobranza').select('*').order('orden')) })
  const retencion = useQuery({ queryKey: ['gerencia-retencion'], queryFn: async () => ok(await supabase.from('v_kpi_retencion_mes').select('*').order('periodo')) })
  const caidos = useQuery({
    queryKey: ['gerencia-caidos', mes],
    queryFn: async () => ok(await supabase.from('v_kpi_cliente_caido').select('*').gte('caido_desde', sumarMeses(mes, -5)).lte('caido_desde', mes).order('caido_desde', { ascending: false })),
  })
  const hoy = useQuery({ queryKey: ['kpi-hoy'], queryFn: async () => ok(await supabase.from('v_kpi_hoy').select('*').single()) })

  const eqMes = (equipo.data ?? []).filter((e) => e.periodo === mes)
  const eqTotal = eqMes.find((e) => e.modalidad === null)
  const eq12 = (equipo.data ?? []).find((e) => e.periodo === sumarMeses(mes, -12) && e.modalidad === null)
  const linMes = (lineas.data ?? []).filter((l) => l.periodo === mes)
  const cob = cobranza.data ?? []
  const m = metas.data
  const ultimos12 = hasta(mes).slice(-12)
  const margen12 = sum(ultimos12, (x) => x.gp_usd) / (sum(ultimos12, (x) => x.ingresos_usd) || 1)
  const al = alertas.data ?? []
  const cuenta = (n: string) => al.filter((a) => a.nivel === n).length

  return (
    <>
      <Titulo accion={<SelectorMes mes={mes} onCambio={setMes} />}>Gerencia</Titulo>
      <p className="-mt-3 mb-4 text-sm text-t2">{mesLargo(mes)} · sin pauta de clientes · de lo macro a lo micro</p>

      <Seccion n="!" titulo="Alertas y qué hacer" abierta={false}
        resumen={al.length ? <span className="flex flex-wrap gap-1.5">
          {cuenta('critico') > 0 && <Chip tono="critical">{cuenta('critico')} críticas</Chip>}
          {cuenta('atencion') > 0 && <Chip tono="serious">{cuenta('atencion')} de atención</Chip>}
          {cuenta('revisar') > 0 && <Chip tono="warning">{cuenta('revisar')} para revisar</Chip>}
        </span> : <span className="text-good">Sin alertas este mes</span>}>
        <div className="flex flex-col gap-2">
          {al.map((a) => { const t = textoAlerta(a, m); return (
            <div key={a.codigo + JSON.stringify(a.datos)} className={`rounded-lg border border-line border-l-4 bg-s1 px-4 py-3 ${BORDE[a.nivel]}`}>
              <div className="flex flex-wrap items-center gap-2 text-[11px] font-semibold tracking-wide text-t3 uppercase">
                <span aria-hidden>{ICONO[a.nivel]}</span>{NIVEL[a.nivel]} · {AMBITO[a.ambito] ?? a.ambito}
              </div>
              <div className="mt-0.5 text-sm">{t.dato}</div>
              {t.meta && <div className="text-xs text-t3">{t.meta}</div>}
              {t.hacer && <div className="mt-1.5 text-sm"><b>Qué hacer:</b> {t.hacer}</div>}
            </div>
          ) })}
        </div>
        <Nota>Cada alerta compara el mes contra una meta de Configuración (R-66). Son sugerencias; la decisión es de dirección.</Nota>
      </Seccion>

      <Liquidez />

      <Seccion n="1" titulo="Agencia · ¿ganamos o perdemos plata?" abierta
        resumen={g && <span>Resultado <b className={(g.gp_usd ?? 0) < 0 ? 'text-critical' : 'text-good'}>{usd(g.gp_usd, mes)}</b> · margen {pct(g.margen)}</span>}>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-6">
          <Kpi label="Ingresos sin pauta" valor={usd(g?.ingresos_usd, mes)} detalle={`ventas nuevas ${usd(g?.ventas_usd, mes)}`} />
          <Kpi label="Costos del mes" valor={usd(g?.costos_usd, mes)} detalle={`planilla ${usd(g?.planilla_usd, mes)}`} />
          <Kpi label="Resultado (GP)" valor={usd(g?.gp_usd, mes)} tono={(g?.gp_usd ?? 0) < 0 ? 'critical' : 'good'} detalle={`margen ${pct(g?.margen)} · meta ≥ ${pct(m?.meta_margen)}`} />
          <Kpi label="Planilla / ingresos" valor={pct(g?.planilla_pct)} tono={(g?.planilla_pct ?? 0) > (m?.meta_planilla_pct ?? 1) ? 'critical' : undefined} detalle={`meta ≤ ${pct(m?.meta_planilla_pct)} · hace 12 meses ${pct(g12?.planilla_pct)}`} />
          <Kpi label="Punto de equilibrio" valor={usd(g?.costos_usd, mes)} detalle={(g?.gp_usd ?? 0) < 0 ? `faltaron ${usd(-(g?.gp_usd ?? 0))}` : `sobraron ${usd(g?.gp_usd, mes)}`} />
          <Kpi label="Margen 12 meses" valor={pct(margen12)} detalle={`cobrado del mes ${usd(g?.cobrado_usd, mes)}`} />
        </div>
        <div className="mt-4 grid gap-4 lg:grid-cols-3">
          <Card titulo={`De los ingresos al resultado · ${mesLargo(mes)}`} className="lg:col-span-2"><Cascada g={g} /></Card>
          <Card titulo="¿Tenemos mucho personal? · planilla / ingresos"><PlanillaPct serie={serie} meta={m?.meta_planilla_pct} /></Card>
        </div>
        <Card titulo="¿Estamos encima o debajo de los costos? · ingresos (línea) vs costos (barras)" className="mt-4"><IngresosCostos serie={serie} /></Card>
      </Seccion>

      <Seccion n="1b" titulo="Equipo y costos promedio"
        resumen={eqTotal && <span>{entero(eqTotal.personas)} personas · {usd(eqTotal.costo_promedio_usd, mes)} promedio por persona</span>}>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-5">
          <Kpi label="N° de trabajadores" valor={entero(eqTotal?.personas)} detalle={eqMes.filter((e) => e.modalidad).sort((a, b) => (b.personas ?? 0) - (a.personas ?? 0)).map((e) => `${e.personas} ${e.modalidad}`).join(' · ')} />
          <Kpi label="Costo promedio por persona" valor={usd(eqTotal?.costo_promedio_usd, mes)} detalle={`hace 12 meses ${usd(eq12?.costo_promedio_usd, sumarMeses(mes, -12))}`} />
          <Kpi label="Ingreso por persona" valor={usd(eqTotal?.ingreso_por_persona_usd, mes)} detalle={`hace 12 meses ${usd(eq12?.ingreso_por_persona_usd, sumarMeses(mes, -12))}`} />
          <Kpi label="Herramientas" valor={usd(g?.herramientas_usd, mes)} detalle={`promedio 12 meses ${usd(sum(ultimos12, (x) => x.herramientas_usd) / Math.max(ultimos12.length, 1))}`} />
          <Kpi label="Comisiones" valor={usd(g?.comisiones_usd, mes)} detalle={`${pct((g?.comisiones_usd ?? 0) / (g?.ingresos_usd || 1))} de los ingresos`} />
        </div>
        <div className="mt-4 grid gap-4 lg:grid-cols-3">
          <Card titulo="N° de trabajadores por modalidad" className="lg:col-span-2"><EquipoModalidad filas={(equipo.data ?? []).filter((e) => e.periodo! <= mes)} /></Card>
          <Card titulo="Costo promedio por persona"><CostoPromedio filas={(equipo.data ?? []).filter((e) => e.periodo! <= mes && e.modalidad === null)} /></Card>
        </div>
        <Card titulo={`Por modalidad · ${mesLargo(mes)}`} className="mt-4">
          <Tabla filas={eqMes.slice().sort((a, b) => (a.modalidad === null ? 1 : 0) - (b.modalidad === null ? 1 : 0) || (b.costo_usd ?? 0) - (a.costo_usd ?? 0))} clave={(e) => e.modalidad ?? 'total'} columnas={[
            { titulo: 'Modalidad', celda: (e) => e.modalidad ?? <b>Total</b> },
            { titulo: 'Personas', derecha: true, celda: (e) => entero(e.personas) },
            { titulo: 'Costo del mes', derecha: true, celda: (e) => usd(e.costo_usd, e.periodo) },
            { titulo: 'Promedio por persona', derecha: true, celda: (e) => usd(e.costo_promedio_usd, e.periodo) },
          ]} />
          <Nota>Cada persona cuenta una vez al mes, en la modalidad por la que más cobra (R-65): quien tiene sueldo en planilla y un bono por honorarios cuenta en planilla.</Nota>
        </Card>
      </Seccion>

      <Seccion n="2" titulo="Líneas de negocio · ¿qué línea gana y cuál pierde?"
        resumen={<span>{linMes.filter((l) => l.linea !== 'Overhead').sort((a, b) => (b.gp_usd ?? 0) - (a.gp_usd ?? 0)).map((l) =>
          <span key={l.linea} className="mr-3">{l.linea} <b className={(l.gp_usd ?? 0) < 0 ? 'text-critical' : ''}>{usd(l.gp_usd)}</b></span>)}</span>}>
        <div className="grid gap-4 lg:grid-cols-3">
          <Card titulo={`Resultado por línea · ${mesLargo(mes)}`} className="lg:col-span-2"><ResultadoLineas filas={linMes} /></Card>
          <Card titulo="Margen por línea">
            <Tabla filas={['Performance', 'Proyectos', 'Inbound', 'Overhead'].filter((n) => linMes.some((l) => l.linea === n)).concat(linMes.map((l) => l.linea!).filter((n) => !['Performance', 'Proyectos', 'Inbound', 'Overhead'].includes(n)))}
              clave={(n) => n} columnas={[
                { titulo: 'Línea', celda: (n) => n },
                { titulo: MESES[Number(mes.slice(5, 7)) - 1], derecha: true, celda: (n) => margenTxt(linMes.filter((l) => l.linea === n)) },
                { titulo: '3 meses', derecha: true, celda: (n) => margenTxt((lineas.data ?? []).filter((l) => l.linea === n)) },
              ]} />
            <Nota>Overhead = Administración, Comercial y RR.HH.: no se asigna a una línea (R-62).</Nota>
          </Card>
        </div>
      </Seccion>

      <Seccion n="3" titulo={`Clientes · ¿quién deja y quién no? (${mesLargo(sumarMeses(mes, -2))} – ${mesLargo(mes)})`}
        resumen={clientes.data?.length ? <span>Más rentable: <b>{maxPor(clientes.data, (c) => c.gp_usd)?.cliente}</b></span> : null}>
        <div className="grid gap-4 lg:grid-cols-2">
          <Card titulo="Los que más dejan"><TablaClientes filas={(clientes.data ?? []).slice().sort((a, b) => b.gp_usd - a.gp_usd).slice(0, 8)} /></Card>
          <Card titulo="Los que menos dejan"><TablaClientes filas={(clientes.data ?? []).slice().sort((a, b) => a.gp_usd - b.gp_usd).slice(0, 8)} /></Card>
        </div>
        <Nota>Hoy el costo de cada línea se reparte entre sus clientes según cuánto factura cada uno (R-63), por eso los clientes de una misma línea tienen márgenes parecidos. Para ver qué cliente consume más equipo hay que repartir por equipo u horas.</Nota>
      </Seccion>

      <Seccion n="4" titulo="Cobranza · quién está en mora y qué hacer"
        resumen={<span>{usd(sum(cob, (c) => c.vencido_usd))} vencido · {cob.filter((c) => (c.etapa_orden ?? 0) >= 4).length} clientes para carta notarial, demanda o castigo</span>}>
        <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-6">
          {(etapas.data ?? []).map((e) => { const xs = cob.filter((c) => c.etapa === e.codigo); return (
            <Kpi key={e.codigo} label={e.nombre} valor={usd(sum(xs, (c) => c.vencido_usd))} tono={e.orden >= 4 && xs.length ? 'critical' : undefined}
              detalle={`${xs.length} ${xs.length === 1 ? 'cliente' : 'clientes'} · ${rango(e.codigo, m)}`} />) })}
        </div>
        <Card titulo="Clientes en mora (más de 60 días), del más crítico al menos" className="mt-4">
          <Tabla filas={cob.filter((c) => (c.etapa_orden ?? 0) >= 3)} clave={(c) => c.cliente_id!} vacio="Ningún cliente en mora" columnas={[
            { titulo: 'Cliente', celda: (c) => <Link to={`/clientes/${c.cliente_id}`} className="font-medium hover:underline">{c.cliente}</Link> },
            { titulo: 'Vencido', derecha: true, celda: (c) => usd(c.vencido_usd) },
            { titulo: 'Atraso', derecha: true, celda: (c) => `${entero(c.dias_atraso)} días` },
            { titulo: 'Etapa', celda: (c) => <Chip tono={(c.etapa_orden ?? 0) >= 4 ? 'critical' : 'serious'}>{c.etapa_nombre}</Chip> },
            { titulo: 'Qué hacer', celda: (c) => <span className="text-t2">{c.accion}</span> },
            { titulo: 'Última gestión', celda: (c) => <span className="text-t3">{c.ultima_gestion ?? 'sin gestión'}</span> },
          ]} />
          <Nota>Etapa según el mayor atraso del cliente (R-47); los días se cambian en Configuración. El detalle de la deuda está en Cobranza.</Nota>
        </Card>
      </Seccion>

      <Seccion n="5" titulo="Renovaciones · clientes que no renuevan"
        resumen={<span>{(retencion.data ?? []).find((r) => r.periodo === mes)?.perdidos ?? 0} recurrentes perdidos en {MESES[Number(mes.slice(5, 7)) - 1]} · {hoy.data?.renovaciones_30d ?? 0} servicios vencen en 30 días</span>}>
        <div className="grid gap-4 lg:grid-cols-3">
          <Card titulo="Clientes recurrentes: nuevos vs perdidos" className="lg:col-span-2"><Retencion filas={(retencion.data ?? []).filter((r) => r.periodo! <= mes).slice(-12)} /></Card>
          <div className="flex flex-col gap-3">
            <Kpi label="Retención del mes" valor={pct(retencionMes((retencion.data ?? []).find((r) => r.periodo === mes)))} detalle="de los recurrentes del mes anterior, cuántos siguen (R-54)" />
            <Kpi label="Servicios que vencen en 30 días" valor={entero(hoy.data?.renovaciones_30d)} detalle={`${entero(hoy.data?.renovaciones_vencidas)} ya vencidos sin renovar`} />
          </div>
        </div>
        <Card titulo="Clientes que se fueron (últimos 6 meses)" className="mt-4">
          <Tabla filas={caidos.data} clave={(c) => c.cliente_id!} vacio="Ningún cliente caído" columnas={[
            { titulo: 'Cliente', celda: (c) => <Link to={`/clientes/${c.cliente_id}`} className="font-medium hover:underline">{c.cliente}</Link> },
            { titulo: 'Tipo', celda: (c) => c.tipo },
            { titulo: 'Desde', celda: (c) => mesLargo(c.caido_desde!) },
            { titulo: 'Ingreso mensual perdido', derecha: true, celda: (c) => usd(c.ingreso_mensual_usd) },
            { titulo: 'Servicios', celda: (c) => <span className="text-t2">{c.servicios}</span> },
          ]} />
          <Nota>Cliente caído: tuvo ingresos en los últimos 12 meses y hoy no tiene servicios vigentes ni proyectos en curso (R-53).</Nota>
        </Card>
      </Seccion>

      <Seccion n="·" titulo="Detalle mes a mes">
        <Tabla filas={serie.slice().reverse()} clave={(x) => x.periodo!} compacta columnas={[
          { titulo: 'Mes', celda: (x) => mesCorto(x.periodo!) },
          { titulo: 'Ventas', derecha: true, celda: (x) => usd(x.ventas_usd) },
          { titulo: 'Ingresos', derecha: true, celda: (x) => usd(x.ingresos_usd) },
          { titulo: 'Cobrado', derecha: true, celda: (x) => usd(x.cobrado_usd) },
          { titulo: 'Planilla', derecha: true, celda: (x) => usd(x.planilla_usd) },
          { titulo: 'Herram.', derecha: true, celda: (x) => usd(x.herramientas_usd) },
          { titulo: 'Comisiones', derecha: true, celda: (x) => usd(x.comisiones_usd) },
          { titulo: 'Proveed.', derecha: true, celda: (x) => usd(x.costos_directos_usd) },
          { titulo: 'Resultado', derecha: true, celda: (x) => <b className={(x.gp_usd ?? 0) < 0 ? 'text-critical' : ''}>{usd(x.gp_usd)}</b> },
          { titulo: 'Margen', derecha: true, celda: (x) => pct(x.margen) },
          { titulo: 'Planilla %', derecha: true, celda: (x) => pct(x.planilla_pct) },
        ]} />
      </Seccion>
    </>
  )
}

// ---------------------------------------------------------------- tipos y textos
type Metas = { meta_margen: number; meta_planilla_pct: number; meta_caida_ventas: number; meta_cobrado_pct: number; morosidad_dias: number
  cobranza_recordatorio_dias: number; cobranza_carta_dias: number; cobranza_demanda_dias: number; cobranza_castigo_dias: number }
type Alerta = { orden: number; nivel: 'critico' | 'atencion' | 'revisar'; ambito: string; codigo: string; valor: number; meta: number | null; datos: Record<string, number | string | null> }
type ClienteGp = { cliente_id: string; cliente: string; linea: string; ingreso_usd: number; costo_usd: number; gp_usd: number; margen: number | null }

const NIVEL = { critico: 'Crítico', atencion: 'Atención', revisar: 'Revisar' }
const ICONO = { critico: '●', atencion: '▲', revisar: '◆' }
const BORDE = { critico: 'border-l-critical', atencion: 'border-l-[#f18a59]', revisar: 'border-l-[#fbb315]' }
const AMBITO: Record<string, string> = { agencia: 'Agencia', linea: 'Línea', ventas: 'Ventas', cobranza: 'Cobranza', clientes: 'Clientes' }
const n = (v: unknown) => Number(v ?? 0)

/** Texto de cada alerta: el dato, la meta y qué hacer (los números vienen de alertas_gerencia, R-66). */
function textoAlerta(a: Alerta, m?: Metas): { dato: ReactNode; meta?: string; hacer?: ReactNode } {
  const d = a.datos
  switch (a.codigo) {
    case 'resultado_negativo': return { dato: <><b>El mes cierra en pérdida:</b> ingresos {usd(n(d.ingresos))} y costos {usd(n(d.costos))} → resultado <b className="text-critical">{usd(a.valor)}</b>.</>,
      meta: 'Meta: resultado mayor que 0.', hacer: <>se necesitan <b>{usd(-a.valor)}</b> más de ingresos o menos de costos para no perder.</> }
    case 'planilla_alta': return { dato: <><b>La planilla se come el {pct(a.valor)} de los ingresos</b> ({usd(n(d.planilla))} de {usd(n(d.ingresos))}).</>,
      meta: `Meta: ≤ ${pct(a.meta)}.${d.antes != null ? ` Hace 12 meses era ${pct(n(d.antes))}.` : ''}`,
      hacer: <>para volver a la meta: <b>+{usd(n(d.ingreso_faltante))}/mes de ingresos</b> o <b>−{usd(n(d.planilla_sobrante))}/mes de planilla</b>. Revisar primero la línea cuyo equipo más creció.</> }
    case 'margen_bajo': return { dato: <><b>Margen de {pct(a.valor)}</b>, bajo la meta.</>, meta: `Meta: ≥ ${pct(a.meta)}.`,
      hacer: <>con los costos actuales, la meta pide ingresos de <b>{usd(n(d.ingreso_meta))}</b>; con los ingresos actuales, costos de hasta <b>{usd(n(d.costo_meta))}</b>.</> }
    case 'planilla_crece': return { dato: <><b>En 12 meses la planilla {cambio(a.valor)} y los ingresos {cambio(n(a.meta), true)}.</b></>,
      meta: `Planilla ${usd(n(d.planilla_antes))} → ${usd(n(d.planilla))} · ingresos ${usd(n(d.ingresos_antes))} → ${usd(n(d.ingresos))}. Meta: la planilla no crece más rápido que los ingresos.`,
      hacer: <>congelar nuevas contrataciones hasta que los ingresos alcancen a la planilla; revisar la carga del equipo en el bloque Equipo.</> }
    case 'linea_negativa': return { dato: <><b>{String(d.linea)} pierde {usd(-a.valor)}</b>: ingresos {usd(n(d.ingresos))}, costos {usd(n(d.costos))}.</>,
      meta: 'Meta: cada línea con resultado mayor que 0.', hacer: <>revisar precios y equipo de {String(d.linea)}, y su venta del mes (bloque Líneas).</> }
    case 'ventas_caen': return { dato: <><b>Ventas nuevas {cambio(a.valor, true)} vs el promedio de 6 meses</b> ({usd(n(d.ventas))} vs {usd(n(d.promedio))}).</>,
      meta: `Meta: no caer más de ${pct(m?.meta_caida_ventas)}.`, hacer: <>reforzar la venta comercial y priorizar las renovaciones del mes.</> }
    case 'cobrado_bajo': return { dato: <><b>Se cobró el {pct(a.valor)} de lo devengado</b> ({usd(n(d.cobrado))} de {usd(n(d.ingresos))}).</>,
      meta: `Meta: ≥ ${pct(a.meta)}.`, hacer: <>gestionar los vencidos del bloque Cobranza.</> }
    case 'cobranza_demanda': return { dato: <><b>{n(d.clientes)} clientes para cobranza judicial</b> por {usd(a.valor)} (más de {m?.cobranza_demanda_dias} días).</>,
      hacer: <>evaluar demanda con el abogado; ver la lista en el bloque Cobranza.</> }
    case 'cobranza_carta_notarial': return { dato: <><b>{n(d.clientes)} clientes para carta notarial</b> por {usd(a.valor)} (más de {m?.cobranza_carta_dias} días).</>,
      hacer: <>enviar carta notarial de requerimiento de pago.</> }
    case 'clientes_perdidos': return { dato: <><b>Se perdieron {a.valor} clientes recurrentes</b> (de {n(d.activos_antes)} del mes anterior; entraron {n(d.nuevos)}).</>,
      meta: n(d.caidos) ? `${n(d.caidos)} quedaron caídos este mes: ${usd(n(d.ingreso_mensual))}/mes de ingreso perdido.` : undefined,
      hacer: <>llamar a los que se fueron (bloque Renovaciones) y anticipar las renovaciones que vencen.</> }
    default: return { dato: a.codigo }
  }
}

// ---------------------------------------------------------------- piezas
/** R-79: plan de liquidez por quincena, del mes actual y los dos siguientes, desde el disponible de hoy (Xero). */
function Liquidez() {
  const [abierto, setAbierto] = useState<number | null>(null)
  const { data } = useQuery({ queryKey: ['liquidez'], queryFn: async () => ok(await supabase.from('v_liquidez').select('*').order('tramo')) })
  const mov = useQuery({ queryKey: ['liquidez-mov'], queryFn: async () => ok(await supabase.from('v_liquidez_movimiento').select('*').order('fecha')) })
  const cfg = useQuery({ queryKey: ['cfg-liquidez'], queryFn: async () => ok(await supabase.from('config').select('liquidez_planilla_quincena').single()) })
  if (!data?.length) return null
  const ultimo = data.at(-1)!
  const etiqueta = (d: string, h: string) => `${Number(d.slice(8))}–${Number(h.slice(8))} ${MESES[Number(d.slice(5, 7)) - 1]}`
  const conceptos = (tramo: number) => Object.entries((mov.data ?? []).filter((m) => m.tramo === tramo)
    .reduce<Record<string, { monto: number; n: number; est: boolean }>>((a, m) => {
      const k = m.concepto!; a[k] = { monto: (a[k]?.monto ?? 0) + (m.monto_usd ?? 0), n: (a[k]?.n ?? 0) + 1, est: !!m.estimado }; return a }, {}))
  return (
    <Seccion n="$" titulo="Liquidez · ¿nos alcanza la caja?" abierta
      resumen={<span>Disponible hoy <b>{usd(data[0].saldo_inicial_hoy)}</b> · a fines de {etiqueta(ultimo.desde!, ultimo.hasta!).split(' ').at(-1)}: firme{' '}
        <b className={(ultimo.saldo_final_firme ?? 0) < 0 ? 'text-critical' : 'text-good'}>{usd(ultimo.saldo_final_firme)}</b>
        {' '}· con lo estimado <b className={(ultimo.saldo_final ?? 0) < 0 ? 'text-critical' : 'text-good'}>{usd(ultimo.saldo_final)}</b></span>}>
      <Card>
        <Tabla filas={data} clave={(t) => String(t.tramo)} onFila={(t) => setAbierto(abierto === t.tramo ? null : t.tramo!)} columnas={[
          { titulo: 'Quincena', celda: (t) => <span className="whitespace-nowrap font-medium">{etiqueta(t.desde!, t.hasta!)}</span> },
          // lo firme y lo estimado por separado: "Entra" es lo firme; debajo, lo que se estima cobrar además
          { titulo: 'Entra (firme)', derecha: true, celda: (t) => <><div>{usd((t.entradas ?? 0) - (t.entradas_estimadas ?? 0))}</div>{(t.entradas_estimadas ?? 0) > 0 && <div className="text-xs text-t3">+ {usd(t.entradas_estimadas)} estimado</div>}</> },
          { titulo: 'Sale', derecha: true, celda: (t) => usd(t.salidas) },
          { titulo: 'Saldo firme', derecha: true, celda: (t) => <span className={(t.saldo_final_firme ?? 0) < 0 ? 'text-critical' : ''}>{usd(t.saldo_final_firme)}</span> },
          { titulo: 'Saldo con lo estimado', derecha: true, celda: (t) => <span className={(t.saldo_final ?? 0) < 0 ? 'text-critical' : ''}>{usd(t.saldo_final)}</span> },
        ]} />
        {abierto != null && <div className="border-t border-line px-4 py-3 text-sm">
          {conceptos(abierto).map(([k, v]) => <div key={k} className="flex justify-between py-0.5">
            <span>{k}{v.n > 1 ? ` (${v.n})` : ''}{v.est ? <span className="text-t3"> · estimado</span> : null}</span>
            <span className={`num ${v.monto < 0 ? 'text-critical' : ''}`}>{usd(v.monto)}</span></div>)}
        </div>}
        <Nota>Disponible de hoy = bancos operativos y caja según Xero (R-76). Firme: cobros facturados en plazo y todos los pagos. Estimado: cobranza vencida, cuotas por facturar, y mensualidades de los próximos meses (ingreso recurrente promedio de 3 meses, con IGV y sin detracción). Planilla: la del último mes, {Math.round((cfg.data?.liquidez_planilla_quincena ?? 0.5) * 100)}% a la quincena y el resto a fin de mes; herramientas y comisiones: promedio de 3 meses a fin de mes; proveedores: lo registrado en Por pagar. Haz clic en una quincena para ver el detalle.</Nota>
      </Card>
    </Seccion>
  )
}

function Seccion({ n: num, titulo, resumen, abierta = false, children }: { n: string; titulo: string; resumen?: ReactNode; abierta?: boolean; children: ReactNode }) {
  return (
    <details open={abierta} className="group mb-3 rounded-xl border border-line bg-s1 open:bg-transparent open:border-transparent">
      <summary className="flex cursor-pointer list-none flex-wrap items-center gap-x-3 gap-y-1 rounded-xl px-4 py-3 group-open:mb-2 group-open:border group-open:border-line group-open:bg-s1 [&::-webkit-details-marker]:hidden">
        <span className="grid size-6 shrink-0 place-items-center rounded-full bg-t1 text-[11px] font-bold text-s1">{num}</span>
        <span className="font-semibold">{titulo}</span>
        <span className="order-last min-w-0 basis-full text-sm text-t2 sm:order-none sm:basis-0 sm:flex-1">{resumen}</span>
        <span className="text-xs text-t3 group-open:hidden">Ver ▾</span><span className="hidden text-xs text-t3 group-open:inline">Ocultar ▴</span>
      </summary>
      {children}
    </details>
  )
}

function Chip({ tono, children }: { tono: 'critical' | 'serious' | 'warning'; children: ReactNode }) {
  const c = { critical: 'bg-critical-bg text-critical', serious: 'bg-[#fdebe1] text-[#a4471a]', warning: 'bg-warning-bg text-warning' }[tono]
  return <span className={`inline-flex rounded-full px-2 py-0.5 text-xs font-medium whitespace-nowrap ${c}`}>{children}</span>
}

const ITEM = { color: 'var(--text-1)' }
const LEY = (v: string) => <span style={{ color: 'var(--text-2)' }}>{v}</span>
const TIP = { background: 'var(--surface-1)', border: '1px solid var(--line)', borderRadius: 8, color: 'var(--text-1)', fontSize: 12 }
const EJE = { fill: 'var(--text-2)', fontSize: 11 }
const kUsd = (v: number) => `${v < 0 ? '−' : ''}$${Math.abs(v / 1000).toFixed(Math.abs(v) < 10000 ? 1 : 0)}k`
const mesCorto = (p: string) => `${MESES[Number(p.slice(5, 7)) - 1]} ${p.slice(2, 4)}`

type Mes = { periodo: string | null; ingresos_usd: number | null; planilla_usd: number | null; herramientas_usd: number | null; comisiones_usd: number | null
  costos_directos_usd: number | null; costos_usd: number | null; gp_usd: number | null; planilla_pct: number | null }

function Cascada({ g }: { g?: Mes }) {
  if (!g) return <div className="p-6 text-sm text-t3">Sin datos del mes.</div>
  let acc = n(g.ingresos_usd)
  const pasos: { nombre: string; base: number; valor: number; color: string; etiqueta: number; txt?: string }[] = [{ nombre: 'Ingresos', base: 0, valor: acc, color: 'var(--text-3)', etiqueta: acc }]
  for (const [nombre, v, color] of [['Planilla', n(g.planilla_usd), 'var(--series-1)'], ['Herramientas', n(g.herramientas_usd), 'var(--series-2)'],
    ['Comisiones', n(g.comisiones_usd), 'var(--series-3)'], ['Proveedores', n(g.costos_directos_usd), 'var(--series-4)']] as const) {
    acc -= v; pasos.push({ nombre, base: Math.max(acc, 0), valor: v, color, etiqueta: -v })
  }
  const r = n(g.gp_usd)
  pasos.push({ nombre: 'Resultado', base: Math.min(r, 0), valor: Math.abs(r), color: r < 0 ? 'var(--critical)' : 'var(--good)', etiqueta: r })
  pasos.forEach((p) => { p.txt = kUsd(p.etiqueta) })
  return (
    <div className="h-64 p-3">
      <ResponsiveContainer>
        <BarChart data={pasos} margin={{ top: 18 }}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="nombre" tick={EJE} axisLine={false} tickLine={false} />
          <YAxis tickFormatter={kUsd} tick={EJE} axisLine={false} tickLine={false} width={48} />
          <Tooltip formatter={(_v, _n, p) => [usd((p.payload as { etiqueta: number }).etiqueta), (p.payload as { nombre: string }).nombre]} contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Bar dataKey="base" stackId="a" fill="transparent" isAnimationActive={false} />
          <Bar dataKey="valor" stackId="a" radius={[3, 3, 0, 0]} isAnimationActive={false}>
            {pasos.map((p) => <Cell key={p.nombre} fill={p.color} />)}
            <LabelList dataKey="txt" position="top" fill="var(--text-1)" fontSize={11} />
          </Bar>
        </BarChart>
      </ResponsiveContainer>
    </div>
  )
}

function PlanillaPct({ serie, meta }: { serie: Mes[]; meta?: number }) {
  const filas = serie.map((x) => ({ mes: mesCorto(x.periodo!), v: n(x.planilla_pct) }))
  return (
    <div className="h-64 p-3">
      <ResponsiveContainer>
        <BarChart data={filas}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="mes" tick={EJE} axisLine={false} tickLine={false} interval={2} />
          <YAxis tickFormatter={(v) => `${Math.round(v * 100)}%`} tick={EJE} axisLine={false} tickLine={false} width={40} domain={[0, (max: number) => Math.max(1, max)]} />
          <Tooltip formatter={(v: number) => [pct(v), 'Planilla / ingresos']} contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Bar dataKey="v" fill="var(--series-1)" radius={[3, 3, 0, 0]} />
          {meta != null && <ReferenceLine y={meta} stroke="var(--text-1)" strokeDasharray="5 4" label={{ value: `meta ${pct(meta)}`, position: 'insideTopLeft', fill: 'var(--text-1)', fontSize: 11 }} />}
        </BarChart>
      </ResponsiveContainer>
    </div>
  )
}

function IngresosCostos({ serie }: { serie: Mes[] }) {
  const filas = serie.map((x) => ({ mes: mesCorto(x.periodo!), Planilla: n(x.planilla_usd), Herramientas: n(x.herramientas_usd), Comisiones: n(x.comisiones_usd),
    Proveedores: n(x.costos_directos_usd), Ingresos: n(x.ingresos_usd) }))
  return (
    <div className="h-72 p-3">
      <ResponsiveContainer>
        <ComposedChart data={filas}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="mes" tick={EJE} axisLine={false} tickLine={false} />
          <YAxis tickFormatter={kUsd} tick={EJE} axisLine={false} tickLine={false} width={48} />
          <Tooltip formatter={(v: number, name: string) => [usd(v), name]} contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Legend wrapperStyle={{ fontSize: 12 }} formatter={LEY} />
          <Bar dataKey="Planilla" stackId="c" fill="var(--series-1)" />
          <Bar dataKey="Herramientas" stackId="c" fill="var(--series-2)" />
          <Bar dataKey="Comisiones" stackId="c" fill="var(--series-3)" />
          <Bar dataKey="Proveedores" stackId="c" fill="var(--series-4)" radius={[3, 3, 0, 0]} />
          <Line dataKey="Ingresos" stroke="var(--text-1)" strokeWidth={2} dot={{ r: 3 }} />
        </ComposedChart>
      </ResponsiveContainer>
    </div>
  )
}

type Eq = { periodo: string | null; modalidad: string | null; personas: number | null; costo_usd: number | null; costo_promedio_usd: number | null }
const COLORES = ['var(--series-1)', 'var(--series-2)', 'var(--series-3)', 'var(--series-4)']

function EquipoModalidad({ filas }: { filas: Eq[] }) {
  const ult = filas.filter((f) => f.modalidad === null).slice(-15).map((f) => f.periodo!)
  // el color sigue a la modalidad (orden fijo por cantidad total de personas), no a su posición del mes
  const tot = new Map<string, number>()
  filas.forEach((f) => f.modalidad && tot.set(f.modalidad, (tot.get(f.modalidad) ?? 0) + n(f.personas)))
  const mods = [...tot.keys()].sort((a, b) => (tot.get(b) ?? 0) - (tot.get(a) ?? 0)).slice(0, 4)
  const datos = ult.map((p) => Object.fromEntries([['mes', mesCorto(p)], ...mods.map((mo) => [mo, n(filas.find((f) => f.periodo === p && f.modalidad === mo)?.personas)])]))
  return (
    <div className="h-64 p-3">
      <ResponsiveContainer>
        <BarChart data={datos}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="mes" tick={EJE} axisLine={false} tickLine={false} />
          <YAxis tick={EJE} axisLine={false} tickLine={false} width={32} allowDecimals={false} />
          <Tooltip contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Legend wrapperStyle={{ fontSize: 12 }} formatter={LEY} />
          {mods.map((mo, i) => <Bar key={mo} dataKey={mo} stackId="e" fill={COLORES[i]} radius={i === mods.length - 1 ? [3, 3, 0, 0] : undefined} />)}
        </BarChart>
      </ResponsiveContainer>
    </div>
  )
}

function CostoPromedio({ filas }: { filas: Eq[] }) {
  const datos = filas.slice(-15).map((f) => ({ mes: mesCorto(f.periodo!), v: n(f.costo_promedio_usd), personas: n(f.personas) }))
  return (
    <div className="h-64 p-3">
      <ResponsiveContainer>
        <LineChart data={datos}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="mes" tick={EJE} axisLine={false} tickLine={false} interval={2} />
          <YAxis tickFormatter={(v) => `$${v}`} tick={EJE} axisLine={false} tickLine={false} width={48} />
          <Tooltip formatter={(v: number) => [usd(v), 'Costo promedio']} contentStyle={TIP} itemStyle={ITEM} />
          <Line dataKey="v" stroke="var(--series-1)" strokeWidth={2} dot={{ r: 3 }} />
        </LineChart>
      </ResponsiveContainer>
    </div>
  )
}

function ResultadoLineas({ filas }: { filas: { linea: string | null; gp_usd: number | null; ingreso_usd: number | null; costo_usd: number | null }[] }) {
  const datos = filas.slice().sort((a, b) => n(b.gp_usd) - n(a.gp_usd)).map((l) => ({ linea: l.linea, gp: n(l.gp_usd), ingreso: n(l.ingreso_usd), costo: n(l.costo_usd) }))
  return (
    <div className="h-56 p-3">
      <ResponsiveContainer>
        <BarChart data={datos} layout="vertical" margin={{ left: 20, right: 60 }}>
          <CartesianGrid stroke="var(--line)" horizontal={false} />
          <XAxis type="number" tickFormatter={kUsd} tick={EJE} axisLine={false} tickLine={false} />
          <YAxis type="category" dataKey="linea" tick={{ ...EJE, fill: 'var(--text-1)' }} axisLine={false} tickLine={false} width={90} />
          <ReferenceLine x={0} stroke="var(--text-3)" />
          <Tooltip formatter={(v: number) => [usd(v), 'Resultado']} contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Bar dataKey="gp" radius={3} label={{ position: 'right', fill: 'var(--text-1)', fontSize: 11, formatter: (v: number) => usd(v) } as never}>
            {datos.map((d) => <Cell key={d.linea} fill={d.gp < 0 ? 'var(--critical)' : 'var(--series-1)'} />)}
          </Bar>
        </BarChart>
      </ResponsiveContainer>
    </div>
  )
}

function TablaClientes({ filas }: { filas: ClienteGp[] }) {
  return <Tabla filas={filas} clave={(c) => c.cliente_id} compacta columnas={[
    { titulo: 'Cliente', celda: (c) => <><Link to={`/clientes/${c.cliente_id}`} className="font-medium hover:underline">{c.cliente}</Link><div className="text-xs text-t3">{c.linea}</div></> },
    { titulo: 'Ingresos', derecha: true, celda: (c) => usd(c.ingreso_usd) },
    { titulo: 'Resultado', derecha: true, celda: (c) => <b className={c.gp_usd < 0 ? 'text-critical' : ''}>{usd(c.gp_usd)}</b> },
    { titulo: 'Margen', derecha: true, celda: (c) => pct(c.margen) },
  ]} />
}

function Retencion({ filas }: { filas: { periodo: string | null; nuevos: number | null; perdidos: number | null; activos: number | null }[] }) {
  const datos = filas.map((r) => ({ mes: mesCorto(r.periodo!), Nuevos: n(r.nuevos), Perdidos: n(r.perdidos), Activos: n(r.activos) }))
  return (
    <div className="h-64 p-3">
      <ResponsiveContainer>
        <BarChart data={datos}>
          <CartesianGrid stroke="var(--line)" vertical={false} />
          <XAxis dataKey="mes" tick={EJE} axisLine={false} tickLine={false} />
          <YAxis tick={EJE} axisLine={false} tickLine={false} width={32} allowDecimals={false} />
          <Tooltip contentStyle={TIP} itemStyle={ITEM} cursor={{ fill: 'var(--surface-2)' }} />
          <Legend wrapperStyle={{ fontSize: 12 }} formatter={LEY} />
          <Bar dataKey="Nuevos" fill="var(--series-1)" radius={[3, 3, 0, 0]} />
          <Bar dataKey="Perdidos" fill="var(--series-2)" radius={[3, 3, 0, 0]} />
        </BarChart>
      </ResponsiveContainer>
    </div>
  )
}

// ---------------------------------------------------------------- utilidades de presentación
function sum<T>(xs: T[], f: (x: T) => number | null | undefined) { return xs.reduce((s, x) => s + n(f(x)), 0) }
function maxPor<T>(xs: T[], f: (x: T) => number) { return xs.reduce<T | undefined>((m, x) => (m === undefined || f(x) > f(m) ? x : m), undefined) }
function margenTxt(xs: { gp_usd: number | null; ingreso_usd: number | null }[]) {
  const ing = sum(xs, (x) => x.ingreso_usd), gp = sum(xs, (x) => x.gp_usd)
  return ing ? <span className={gp < 0 ? 'text-critical' : ''}>{pct(gp / ing)}</span> : <span className="text-critical">{usd(gp)}</span>
}
const cambio = (v: number, plural = false) => `${v < 0 ? (plural ? 'bajaron' : 'bajó') : (plural ? 'subieron' : 'subió')} ${pct(Math.abs(v))}`
const retencionMes = (r?: { activos_mes_anterior: number | null; perdidos: number | null }) =>
  r && r.activos_mes_anterior ? (n(r.activos_mes_anterior) - n(r.perdidos)) / n(r.activos_mes_anterior) : null
function rango(codigo: string, m?: Metas) {
  if (!m) return ''
  const t: Record<string, string> = {
    recordatorio: `1–${m.cobranza_recordatorio_dias} días`, gestion: `${m.cobranza_recordatorio_dias + 1}–${m.morosidad_dias} días`,
    moroso: `${m.morosidad_dias + 1}–${m.cobranza_carta_dias} días`, carta_notarial: `${m.cobranza_carta_dias + 1}–${m.cobranza_demanda_dias} días`,
    demanda: `${m.cobranza_demanda_dias + 1}–${m.cobranza_castigo_dias} días`, castigo: `más de ${m.cobranza_castigo_dias} días`,
  }
  return t[codigo] ?? ''
}
