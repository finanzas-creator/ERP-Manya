import { lazy, Suspense } from 'react'
import { useQuery } from '@tanstack/react-query'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { ok, patronBusqueda, supabase, todasLasFilas } from '../lib/supabase'
import { dinero, fecha, mesActual, rangoPeriodo, usd } from '../lib/formato'
import { useBusqueda } from '../lib/busqueda'
import { Boton, Card, Estado, Input, Select, SelectorPeriodo, Tabla, Titulo } from '../components/ui'
import { Icono } from '../components/iconos'
import { EnSheet } from '../components/EnSheet'
import { useOrigenSheet } from '../lib/origen'

const Evolucion = lazy(() => import('../components/EvolucionVentas'))

const COLS = 'id, codigo, fecha_contrato, cliente, marca, servicio, categoria, modalidad, naturaleza, moneda, monto_neto, monto_neto_usd, estado_plan, estado_cobro, saldo'

export default function Ventas() {
  const { puedeAgregar } = useOrigenSheet()
  const navigate = useNavigate()
  // La búsqueda y los filtros viven en la dirección: al volver de una venta se ve la misma lista.
  const [params, setParams] = useSearchParams()
  const periodo = params.get('mes') ?? mesActual()
  const texto = params.get('q') ?? ''
  const estado = params.get('estado') ?? ''
  const fijar = (k: string, v: string) => setParams((p) => { const n = new URLSearchParams(p); if (v) n.set(k, v); else n.delete(k); return n }, { replace: true })
  const setPeriodo = (v: string) => fijar('mes', v)
  const setTexto = (v: string) => fijar('q', v)
  const setEstado = (v: string) => fijar('estado', v)
  // Con texto, la búsqueda recorre toda la historia, no solo el periodo elegido.
  const busqueda = useBusqueda(texto)
  const rango = busqueda ? null : rangoPeriodo(periodo)

  const { data } = useQuery({
    queryKey: ['ventas', busqueda ? { busqueda } : periodo],
    queryFn: () => todasLasFilas((desde, hasta) => {
      let q = supabase.from('v_venta').select(COLS)
      if (busqueda) {
        const p = patronBusqueda(busqueda)
        q = q.or(`cliente.ilike.${p},marca.ilike.${p},servicio.ilike.${p},codigo.ilike.${p}`)
      }
      if (rango) q = q.gte('fecha_contrato', rango.desde).lte('fecha_contrato', rango.hasta)
      return q.order('fecha_contrato', { ascending: false }).order('id').range(desde, hasta)
    }),
  })
  const t = texto.trim().toLowerCase()
  const filas = data?.filter((v) =>
    (!t || `${v.cliente} ${v.marca} ${v.servicio} ${v.codigo}`.toLowerCase().includes(t)) &&
    (!estado || v.estado_cobro === estado || v.estado_plan === estado))
  // R-04: la venta del mes es la misma del Resumen y de la pestaña Ventas del sheet (venta neta, sin terceros)
  const kpi = useQuery({
    queryKey: ['kpi_mes'],
    queryFn: async () => ok(await supabase.from('v_kpi_mes').select('*').order('periodo')),
  })
  const ventasMes = kpi.data?.find((k) => k.periodo === periodo)?.ventas_usd

  return (
    <>
      <Titulo accion={puedeAgregar('venta') && <Link to="/ventas/nueva"><Boton variante="primario"><Icono nombre="mas" />Nueva venta</Boton></Link>}>Ventas</Titulo>
      <EnSheet que="Cada venta (contrato) con su plan de facturación" />
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <SelectorPeriodo periodo={periodo} onCambio={setPeriodo} />
        <Input placeholder="Buscar cliente, marca, servicio…" value={texto} onChange={(e) => setTexto(e.target.value)} className="min-w-0 flex-1 sm:max-w-xs" />
        <Select value={estado} onChange={(e) => setEstado(e.target.value)} aria-label="Estado">
          <option value="">Todos los estados</option>
          <option value="vencida">Vencidas</option>
          <option value="por_cobrar">Por cobrar</option>
          <option value="pagada">Pagadas</option>
          <option value="falta_planificar">Falta facturar</option>
          <option value="sin_plan">Sin plan de pagos</option>
        </Select>
      </div>
      <Suspense fallback={null}><Evolucion meses={kpi.data} periodo={periodo} onMes={setPeriodo} /></Suspense>
      <Card titulo={<>{filas?.length ?? 0} ventas
        {busqueda && <span className="font-normal text-t3"> · «{busqueda}» en toda la historia</span>}
        {!busqueda && !estado && ventasMes != null && <> · venta neta del mes <span className="num">{usd(ventasMes)}</span> <span className="font-normal text-t3">(sin terceros ni costo de proveedor)</span></>}</>}>
        <Tabla filas={filas} clave={(v) => v.id!} onFila={(v) => navigate(`/ventas/${v.id}`)} columnas={[
          { titulo: 'Fecha', celda: (v) => <span className="whitespace-nowrap">{fecha(v.fecha_contrato)}</span> },
          { titulo: 'Cliente', celda: (v) => <><div className="font-medium">{v.marca ?? v.cliente}</div><div className="text-xs text-t3">{v.cliente}</div></> },
          { titulo: 'Servicio', celda: (v) => <><div>{v.servicio}</div><div className="text-xs text-t3">{v.categoria}{v.naturaleza === 'terceros' ? ' · terceros' : ''}</div></> },
          { titulo: 'Monto neto', derecha: true, celda: (v) => dinero(v.monto_neto, v.moneda) },
          { titulo: 'Por cobrar', derecha: true, celda: (v) => dinero(v.saldo, v.moneda) },
          { titulo: 'Plan', celda: (v) => <Estado valor={v.estado_plan} /> },
          { titulo: 'Cobro', celda: (v) => <Estado valor={v.estado_cobro} /> },
        ]} />
      </Card>
    </>
  )
}
