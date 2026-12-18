import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { ok, patronBusqueda, supabase, todasLasFilas } from '../lib/supabase'
import { dinero, fecha, hoyISO, mesActual, pct, rangoPeriodo } from '../lib/formato'
import { useBusqueda } from '../lib/busqueda'
import { useEmpresas } from '../lib/catalogos'
import { subirArchivo, verArchivo } from '../lib/archivos'
import { Boton, Campo, Card, Estado, Input, MensajeError, Modal, Nota, Panel, Renglon, Select, SelectorPeriodo, Tabla, Titulo } from '../components/ui'
import { PagoModal } from '../components/Pago'
import { AnularModal } from '../components/Anular'
import { DevolucionModal, Operaciones } from '../components/Operaciones'
import type { Fila } from '../lib/db'
import { useOrigenSheet } from '../lib/origen'
import { EnSheet } from '../components/EnSheet'
import { MontoDoble, PorMoneda } from '../lib/moneda'
import { useRol } from '../lib/sesion'
import { EmitirComprobante } from '../components/EmitirComprobante'
import { EstadoNubefact } from '../components/EstadoNubefact'
import { TIPO_COMPROBANTE } from '../lib/estados'

type Comprobante = Fila<'v_facturacion'>
const TIPOS = TIPO_COMPROBANTE

/** Todos los comprobantes de las dos empresas, con su estado y sus documentos (R-20 a R-28, R-39). */
export default function Facturacion() {
  const { data: empresas } = useEmpresas()
  const [periodo, setPeriodo] = useState(mesActual())
  const [todos, setTodos] = useState(false)
  const [empresa, setEmpresa] = useState('')
  const [estado, setEstado] = useState('')
  const [moneda, setMoneda] = useState('')   // R-08
  const [texto, setTexto] = useState('')
  const [abierto, setAbierto] = useState<string | null>(null)
  // Con texto, la búsqueda recorre toda la historia (o todos los pendientes), no solo el periodo.
  const busqueda = useBusqueda(texto)
  const rango = todos || busqueda ? null : rangoPeriodo(periodo)
  const { data } = useQuery({
    queryKey: ['facturacion', todos ? 'todos' : periodo, busqueda],
    queryFn: () => todasLasFilas((desde, hasta) => {
      let q = supabase.from('v_facturacion').select('*')
      if (todos) q = q.in('estado', ['por_cobrar', 'vencida'])
      if (rango) q = q.gte('fecha_emision', rango.desde).lte('fecha_emision', rango.hasta)
      if (busqueda) {
        const p = patronBusqueda(busqueda)
        q = q.or(`serie_numero.ilike.${p},cliente.ilike.${p},cliente_ruc.ilike.${p}`)
      }
      return q.order('fecha_emision', { ascending: false }).order('serie_numero', { ascending: false }).order('id').range(desde, hasta)
    }),
  })
  const t = texto.trim().toLowerCase()
  const filas = data?.filter((c) => (!empresa || String(c.empresa_id) === empresa) && (!estado || c.estado === estado) && (!moneda || c.moneda === moneda)
    && (!t || `${c.serie_numero} ${c.cliente} ${c.cliente_ruc}`.toLowerCase().includes(t)))
  const contar = (e: string) => data?.filter((c) => (!empresa || String(c.empresa_id) === empresa) && c.estado === e).length ?? 0

  return (
    <>
      <Titulo accion={<div className="flex items-center gap-2">
        {!todos && <SelectorPeriodo periodo={periodo} onCambio={setPeriodo} />}
        <Boton variante={todos ? 'primario' : 'normal'} onClick={() => setTodos(!todos)}>{todos ? 'Ver por periodo' : 'Pendientes de cobro'}</Boton>
      </div>}>Facturación</Titulo>
      <EnSheet que="Los comprobantes y los pagos" plural />

      <div className="mb-3 flex flex-wrap items-center gap-2">
        <Select value={empresa} onChange={(e) => setEmpresa(e.target.value)} aria-label="Empresa">
          <option value="">Las dos empresas</option>
          {empresas?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
        </Select>
        <Select value={estado} onChange={(e) => setEstado(e.target.value)} aria-label="Estado">
          <option value="">Todos los estados ({filas?.length ?? 0})</option>
          {['por_cobrar', 'vencida', 'pagada', 'sin_efecto', 'anulado'].map((e) => <option key={e} value={e}>{ETIQUETA[e]} ({contar(e)})</option>)}
        </Select>
        <Select value={moneda} onChange={(e) => setMoneda(e.target.value)} aria-label="Moneda">
          <option value="">Soles y dólares</option><option value="PEN">Solo en soles</option><option value="USD">Solo en dólares</option>
        </Select>
        <Input placeholder="Buscar serie, cliente o RUC…" value={texto} onChange={(e) => setTexto(e.target.value)} className="min-w-0 flex-1 sm:max-w-xs" />
      </div>

      {/* con una búsqueda, primero lo encontrado; las alertas de abajo se filtran por el mismo texto */}
      {!texto.trim() && <><PlanPorRevisar busqueda="" /><PorFacturar busqueda="" /></>}
      <Card titulo={<>{filas?.length ?? 0} comprobantes{busqueda && <span className="font-normal text-t3"> · «{busqueda}» en {todos ? 'los pendientes' : 'toda la historia'}</span>}</>}>
        <Tabla filas={filas} clave={(c) => c.id!} onFila={(c) => setAbierto(c.id!)} vacio="No hay comprobantes con estos filtros" columnas={[
          { titulo: 'Comprobante', celda: (c) => <><div className="whitespace-nowrap font-medium">{c.serie_numero ?? 'Comanda'}</div><div className="text-xs text-t3">{c.empresa} · {TIPOS[c.tipo!]}</div></> },
          { titulo: 'Cliente', celda: (c) => <><div>{c.cliente}</div>{c.cliente_ruc && <div className="text-xs text-t3">RUC {c.cliente_ruc}</div>}</> },
          { titulo: 'Emisión · vence', celda: (c) => <><div className="whitespace-nowrap">{fecha(c.fecha_emision)}</div>
            {c.vencimiento && !['pagada', 'anulado', 'sin_efecto'].includes(c.estado ?? '') &&
              <div className={`text-xs whitespace-nowrap ${c.estado === 'vencida' ? 'text-critical' : 'text-t3'}`}>vence {fecha(c.vencimiento)}</div>}</> },
          { titulo: 'Total', derecha: true, celda: (c) => <MontoDoble v={c.total} moneda={c.moneda} /> },
          { titulo: 'Saldo', derecha: true, celda: (c) => c.saldo == null ? '—' : <MontoDoble v={c.saldo} moneda={c.moneda} /> },
          { titulo: 'Estado', celda: (c) => <><Estado valor={c.estado} />{(c.notas_credito ?? 0) > 0 && c.estado !== 'sin_efecto' && <div className="mt-0.5 text-xs text-t3">con nota de crédito</div>}</> },
          { titulo: 'Archivos', celda: (c) => <span className="text-xs text-t3">{[c.archivo_pdf && 'PDF', c.archivo_xml && 'XML'].filter(Boolean).join(' · ') || '—'}</span> },
        ]} />
        {!!filas?.length && <div className="border-t border-line px-4 py-3"><div className="mb-1 text-xs text-t3">Facturado (total) por moneda</div>
          <PorMoneda items={filas.filter((c) => c.estado !== 'anulado' && c.estado !== 'sin_efecto').map((c) => ({ monto: c.total ?? 0, moneda: c.moneda }))} />
          <div className="mt-2 mb-1 text-xs text-t3">Saldo por cobrar por moneda</div>
          <PorMoneda items={filas.filter((c) => c.estado === 'por_cobrar' || c.estado === 'vencida').map((c) => ({ monto: c.saldo ?? 0, moneda: c.moneda }))} /></div>}
        <Nota>Una factura emitida no se borra: se corrige con una nota de crédito (total o parcial). "Anular" es solo para un registro hecho por error en el sistema.</Nota>
      </Card>
      {!!texto.trim() && <><PlanPorRevisar busqueda={texto} /><PorFacturar busqueda={texto} /></>}
      {abierto && <DetalleComprobante id={abierto} onCerrar={() => setAbierto(null)} />}
    </>
  )
}

/** R-75: contratos cuyo plan de pagos no cuadra con el contrato (sin plan, le falta o se pasa). Sin plan una venta no
 *  aparece en "Por facturar", no se puede facturar desde el sistema ni entra en la liquidez: se genera desde la venta. */
const ESTADO_PLAN: Record<string, string> = { sin_plan: 'Sin plan de pagos', falta_planificar: 'Falta facturar una parte', sobre_planificado: 'Planificado de más' }
// Coincide con el texto buscado (sin tildes ni mayúsculas) en cliente, servicio o código
const sinTildes = (t: string | null | undefined) => (t ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
const coincide = (busqueda: string, ...campos: (string | null | undefined)[]) =>
  sinTildes(busqueda).split(/\s+/).filter(Boolean).every((p) => campos.some((c) => sinTildes(c).includes(p)))

function PlanPorRevisar({ busqueda }: { busqueda: string }) {
  const [abierto, setAbierto] = useState(false)
  const lector = useRol() === 'lector'   // R-80
  const { data } = useQuery({
    queryKey: ['plan-por-revisar'],
    queryFn: async () => ok(await supabase.from('v_venta').select('id, codigo, cliente, servicio, fecha_contrato, moneda, total, monto_neto, planificado, falta_planificar, estado_plan')
      .in('estado_plan', Object.keys(ESTADO_PLAN)).order('fecha_contrato', { ascending: false }).limit(500)),
  })
  const filas = data?.filter((v) => coincide(busqueda, v.cliente, v.servicio, v.codigo)) ?? []
  if (!filas.length) return null
  const hoy = hoyISO()
  const dias = (f: string) => Math.round((new Date(hoy).getTime() - new Date(f).getTime()) / 86400000)
  // R-75: la alerta queda arriba con su cantidad; la lista se abre al pedirla (o sola si se está buscando)
  const ver = abierto || !!busqueda.trim()
  return (
    <Card className="mb-4" titulo={<span className="text-critical">Contratos con una parte por facturar o sin plan de pagos: {filas.length}</span>}
      accion={!busqueda.trim() && <Boton onClick={() => setAbierto(!abierto)}>{abierto ? 'Ocultar' : 'Ver lista'}</Boton>}>
      {ver && <Tabla filas={filas} clave={(v) => v.id!} compacta columnas={[
        { titulo: 'Cliente', celda: (v) => <Link className="hover:underline" to={`/ventas/${v.id}`}>{v.cliente}</Link> },
        { titulo: 'Servicio', celda: (v) => <>{v.servicio} <span className="text-t3">· {v.codigo}</span></> },
        { titulo: 'Contrato', celda: (v) => { const d = dias(v.fecha_contrato!); return <><div className="whitespace-nowrap">{fecha(v.fecha_contrato)}</div>
          <div className="text-xs text-t3">{d > 0 ? `hace ${d} días` : d === 0 ? 'hoy' : `en ${-d} días`}</div></> } },
        { titulo: 'Qué falta', celda: (v) => <span className={v.estado_plan === 'sin_plan' ? 'text-critical' : 'text-warning'}>{ESTADO_PLAN[v.estado_plan!]}</span> },
        { titulo: 'Neto del contrato', derecha: true, celda: (v) => <MontoDoble v={v.monto_neto} moneda={v.moneda} /> },
        { titulo: 'Por facturar (sin IGV)', derecha: true, celda: (v) => <MontoDoble v={v.falta_planificar} moneda={v.moneda} /> },
        { titulo: '', celda: (v) => <Link to={`/ventas/${v.id}${!lector && v.estado_plan === 'falta_planificar' ? '?facturar=1' : ''}`}><Boton variante={!lector && v.estado_plan === 'falta_planificar' ? 'primario' : 'normal'}>
            {lector ? 'Ver venta' : v.estado_plan === 'sin_plan' ? 'Generar plan' : v.estado_plan === 'falta_planificar' ? 'Facturar lo que falta' : 'Revisar plan'}</Boton></Link> },
      ]} />}
    </Card>
  )
}

/** R-75: cuotas por facturar cuya fecha prevista ya llegó o llega hasta la fecha que elige quien mira (por defecto,
 *  los próximos 30 días; o todas): la administradora las ve aquí y las emite sin buscarlas. */
function PorFacturar({ busqueda }: { busqueda: string }) {
  const lector = useRol() === 'lector'   // R-80
  const [emitir, setEmitir] = useState<{ cliente: string; cuota: string } | null>(null)
  const [hasta, setHasta] = useState<string | null>(() => new Date(Date.now() + 30 * 86400000).toISOString().slice(0, 10))
  const { data } = useQuery({
    queryKey: ['por-facturar-proximas', hasta],
    queryFn: async () => {
      let q = supabase.from('v_cuota').select('id, venta_id, cliente_id, cliente, servicio, concepto, total, moneda, fecha_limite_contrato')
        .eq('estado', 'por_facturar')
      if (hasta) q = q.lte('fecha_limite_contrato', hasta)
      return ok(await q.order('fecha_limite_contrato').limit(500))
    },
  })
  if (!data) return null
  const filas = data.filter((q) => coincide(busqueda, q.cliente, q.servicio, q.concepto))
  if (busqueda.trim() && !filas.length) return null
  const hoy = hoyISO()
  const dias = (f: string) => Math.round((new Date(f).getTime() - new Date(hoy).getTime()) / 86400000)
  return (
    <Card className="mb-4" titulo={<div className="flex flex-wrap items-center gap-x-3 gap-y-2">
      <span>Por facturar: {filas.length} cuotas {hasta ? <>con fecha prevista hasta el {fecha(hasta)}</> : 'en total'}</span>
      <span className="ml-auto flex items-center gap-2 text-sm font-normal">
        Hasta <Input type="date" className="w-auto" value={hasta ?? ''} onChange={(e) => setHasta(e.target.value || null)} />
        {hasta && <Boton onClick={() => setHasta(null)}>Ver todas</Boton>}
      </span>
    </div>}>
      {!filas.length && <p className="px-4 py-3 text-sm text-t3">Nada por facturar hasta esa fecha.</p>}
      {!!filas.length && <Tabla filas={filas} clave={(q) => q.id!} compacta columnas={[
        { titulo: 'Cliente', celda: (q) => <Link className="hover:underline" to={`/ventas/${q.venta_id}`}>{q.cliente}</Link> },
        { titulo: 'Servicio · cuota', celda: (q) => <>{q.servicio} <span className="text-t3">· {q.concepto}</span></> },
        { titulo: 'Fecha prevista', celda: (q) => {
          const d = dias(q.fecha_limite_contrato!)
          return <><div className="whitespace-nowrap">{fecha(q.fecha_limite_contrato)}</div>
            <div className={`text-xs ${d < 0 ? 'text-critical' : 'text-t3'}`}>{d < 0 ? `atrasada ${-d} días` : d === 0 ? 'hoy' : `en ${d} días`}</div></>
        } },
        { titulo: 'Total', derecha: true, celda: (q) => <MontoDoble v={q.total} moneda={q.moneda} /> },
        { titulo: '', celda: (q) => !lector && <Boton onClick={() => setEmitir({ cliente: q.cliente_id!, cuota: q.id! })}>Emitir</Boton> },
      ]} />}
      {emitir && <EmitirComprobante clienteId={emitir.cliente} preseleccion={[emitir.cuota]} onCerrar={() => setEmitir(null)} />}
    </Card>
  )
}

const ETIQUETA: Record<string, string> = { por_cobrar: 'Por cobrar', vencida: 'Vencida', pagada: 'Pagada', sin_efecto: 'Sin efecto (nota de crédito)', anulado: 'Anulado' }

function DetalleComprobante({ id, onCerrar }: { id: string; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [accion, setAccion] = useState<'pago' | 'nota' | 'debito' | 'anular' | 'devolucion' | null>(null)
  const { puedeAgregar, puedeEditar } = useOrigenSheet()   // R-71: pagos y comprobantes vienen del sheet
  const c = useQuery({ queryKey: ['comprobante', id], queryFn: async () => ok(await supabase.from('v_facturacion').select('*').eq('id', id).single()) }).data
  const cuotas = useQuery({ queryKey: ['comprobante-cuotas', id], queryFn: async () => ok(await supabase.from('cuota').select('id, venta_id, orden, concepto, monto_neto').eq('comprobante_id', id).is('anulado_en', null).order('orden')) })
  const ventas = useQuery({
    queryKey: ['comprobante-ventas', id, cuotas.data?.length], enabled: !!cuotas.data?.length,
    queryFn: async () => ok(await supabase.from('v_venta').select('id, codigo, servicio, marca').in('id', [...new Set(cuotas.data!.map((q) => q.venta_id))])),
  })
  const notas = useQuery({ queryKey: ['notas', id], queryFn: async () => ok(await supabase.from('v_nota_credito').select('*').eq('comprobante_id', id).order('fecha_emision')) })
  const subir = useMutation({
    mutationFn: async ({ tipo, archivo }: { tipo: 'pdf' | 'xml'; archivo: File }) => {
      const ruta = await subirArchivo('comprobantes', `${c!.empresa_ruc ?? c!.empresa_id}/${c!.serie_numero ?? id}`, archivo)
      ok(await supabase.from('comprobante').update(tipo === 'pdf' ? { archivo_pdf: ruta } : { archivo_xml: ruta }).eq('id', id))
    },
    onSuccess: () => qc.invalidateQueries(),
  })
  if (!c) return <Panel titulo="Cargando…" onCerrar={onCerrar}><div /></Panel>
  const vigente = c.estado !== 'anulado' && c.estado !== 'sin_efecto'
  const venta = (vid: string) => ventas.data?.find((v) => v.id === vid)

  return (
    <Panel subtitulo={`${TIPOS[c.tipo!]} · ${c.empresa}`} titulo={c.serie_numero ?? 'Comanda'} onCerrar={onCerrar}>
      <div className="mb-3 flex flex-wrap items-center gap-2"><Estado valor={c.estado} />
        {c.estado === 'sin_efecto' && <span className="text-xs text-t3">por la nota de crédito {c.nota_credito_total}</span>}
        {c.estado === 'anulado' && <span className="text-xs text-t3">{c.anulado_motivo}</span>}
      </div>
      <div className="text-sm">
        <Renglon label="Emisor" valor={<span className="text-right">{c.empresa}<br /><span className="text-xs text-t3">RUC {c.empresa_ruc ?? '—'}</span></span>} />
        <Renglon label="Cliente" valor={<Link to={`/clientes/${c.cliente_id}`} className="text-right text-accent hover:underline">{c.cliente}</Link>} />
        <Renglon label="Emitido a" valor={<EmitidoA comprobante={c} />} />
        <EstadoNubefact comprobanteId={id} puedeVerificar={puedeEditar('comprobante')} />
        <Renglon label="Emisión" valor={fecha(c.fecha_emision)} />
        <Renglon label="Vence" valor={fecha(c.vencimiento ?? c.fecha_limite)} />
        <Renglon label="Neto" valor={dinero(c.neto, c.moneda)} />
        <Renglon label="Total con IGV" valor={dinero(c.total, c.moneda)} total />
        {vigente && (c.pct_detraccion ?? 0) > 0 && <Renglon sangria label={`Detracción ${pct(c.pct_detraccion)}`} valor={dinero(c.detraccion, c.moneda)} />}
        {(c.notas_credito_neto ?? 0) > 0 && <Renglon sangria label="Notas de crédito (neto)" valor={`− ${dinero(c.notas_credito_neto, c.moneda)}`} />}
        {c.saldo != null && <Renglon label="Saldo por cobrar" valor={dinero(c.saldo, c.moneda)} total tono={(c.saldo ?? 0) > 0.01 ? 'warning' : 'good'} />}
      </div>
      {vigente && (c.detraccion ?? 0) > 0 && (c.saldo ?? 0) > 0.01 && Math.abs((c.saldo ?? 0) - ((c.detraccion ?? 0) - (c.pagado_detraccion ?? 0))) < 1 &&
        <p className="mt-2 rounded-lg bg-info-bg px-3 py-2 text-xs text-t2">El saldo es la detracción: el cliente debe depositarla en el Banco de la Nación de {c.empresa}.
          Si en cambio pagó todo al banco, la agencia debe autodetraer (R-36).</p>}

      {vigente && <div className="mt-4 flex flex-wrap gap-2">
        {puedeAgregar('pago') && (c.saldo ?? 0) > 0.01 && <Boton variante="primario" onClick={() => setAccion('pago')}>Registrar pago</Boton>}
        <Boton onClick={() => setAccion('nota')}>Nota de crédito</Boton>
        {puedeAgregar('comprobante') && (c.tipo === 'factura' || c.tipo === 'boleta') && <Boton onClick={() => setAccion('debito')}>Nota de débito</Boton>}
        {puedeAgregar('pago') && ((c.pagado_banco ?? 0) + (c.pagado_detraccion ?? 0)) > 0.01 && <Boton onClick={() => setAccion('devolucion')}>Devolver dinero</Boton>}
        {puedeEditar('comprobante') && <Boton variante="peligro" onClick={() => setAccion('anular')}>Anular registro</Boton>}
      </div>}
      {c.estado === 'sin_efecto' && <div className="mt-4 rounded-lg bg-s2 p-3 text-sm text-t2">
        Factura sin efecto por nota de crédito. Si el cliente ya había pagado, puedes facturar de nuevo sus cuotas (el pago se aplica a la nueva factura) o devolverle el dinero.
        {puedeAgregar('pago') && <div className="mt-2"><Boton onClick={() => setAccion('devolucion')}>Devolver dinero</Boton></div>}
      </div>}

      <Seccion titulo="Cuotas y ventas">
        {cuotas.data?.map((q) => (
          <div key={q.id} className="flex items-baseline justify-between gap-3 py-1 text-sm">
            <Link to={`/ventas/${q.venta_id}`} className="text-accent hover:underline">{venta(q.venta_id)?.codigo} · {venta(q.venta_id)?.servicio} · {q.concepto}</Link>
            <span className="num">{dinero(q.monto_neto, c.moneda)}</span>
          </div>
        ))}
      </Seccion>
      <Seccion titulo="Pagos y devoluciones">
        <div className="-mx-5"><Operaciones compacta cuotaIds={cuotas.data?.map((q) => q.id)} /></div>
      </Seccion>
      <Seccion titulo={`Notas de crédito (${notas.data?.length ?? 0})`}>
        {notas.data?.map((n) => (
          <div key={n.id} className="py-1 text-sm">
            <div className="flex justify-between gap-3"><span className="font-medium">{n.serie_numero}</span><span className="num">− {dinero(n.monto_neto, c.moneda)} <span className="text-xs text-t3">neto</span></span></div>
            <div className="text-xs text-t3">{fecha(n.fecha_emision)} · {n.motivo_codigo} {n.motivo}{n.descripcion ? ` · ${n.descripcion}` : ''}</div>
          </div>
        ))}
      </Seccion>
      <Seccion titulo="Archivos del comprobante electrónico">
        {(['pdf', 'xml'] as const).map((tipo) => {
          const ruta = tipo === 'pdf' ? c.archivo_pdf : c.archivo_xml
          return (
            <div key={tipo} className="flex items-center justify-between gap-3 py-1 text-sm">
              <span>{tipo.toUpperCase()}</span>
              <span className="flex gap-2">
                {ruta && <Boton variante="fantasma" onClick={() => verArchivo('comprobantes', ruta)}>Ver</Boton>}
                <label className="cursor-pointer rounded-lg border border-line px-3 py-1.5 text-sm font-medium hover:bg-s2">
                  {ruta ? 'Reemplazar' : 'Subir'}
                  <input type="file" className="hidden" accept={tipo === 'pdf' ? 'application/pdf' : '.xml,text/xml,application/xml'}
                    onChange={(e) => e.target.files?.[0] && subir.mutate({ tipo, archivo: e.target.files[0] })} />
                </label>
              </span>
            </div>
          )
        })}
        <MensajeError error={subir.error} />
      </Seccion>

      {accion === 'pago' && <PagoModal onCerrar={() => setAccion(null)} clienteId={c.cliente_id} objetivo={{ tipo: 'comprobante', id, saldo: c.saldo ?? 0,
        moneda: c.moneda ?? 'USD', descripcion: `${c.serie_numero} · ${c.cliente}`, empresaId: c.empresa_id }} />}
      {accion === 'devolucion' && <DevolucionModal comprobanteId={id} empresaId={c.empresa_id} descripcion={`${c.serie_numero} · ${c.cliente}`} onCerrar={() => setAccion(null)} />}
      {accion === 'nota' && <NotaCreditoModal comprobante={c} onCerrar={() => setAccion(null)} />}
      {accion === 'debito' && <NotaDebitoModal comprobante={c} onCerrar={() => setAccion(null)} />}
      {accion === 'anular' && <AnularModal tabla="comprobante" id={id} titulo={`Anular el registro de ${c.serie_numero ?? 'la comanda'}`} onCerrar={() => setAccion(null)} />}
    </Panel>
  )
}

/** R-24: la razón social a la que se emitió el comprobante; si falta, se elige entre las del cliente. */
function EmitidoA({ comprobante: c }: { comprobante: Comprobante }) {
  const qc = useQueryClient()
  const { puedeEditar } = useOrigenSheet()
  const editable = puedeEditar('comprobante', 'razon_social_id') && c.estado !== 'anulado'
  const razones = useQuery({
    queryKey: ['razones-sociales', c.cliente_id], enabled: editable && !!c.cliente_id,
    queryFn: async () => ok(await supabase.from('razon_social').select('id, tipo_documento, numero, nombre').eq('cliente_id', c.cliente_id!).is('anulado_en', null).order('nombre')),
  })
  const asignar = useMutation({
    mutationFn: async (razonId: string) => ok(await supabase.from('comprobante').update({ razon_social_id: razonId || null }).eq('id', c.id!)),
    onSuccess: () => qc.invalidateQueries(),
  })
  const actual = c.razon_social_id
    ? <span className="text-right">{c.receptor}<br /><span className="text-xs text-t3">{c.cliente_ruc ? `RUC ${c.cliente_ruc}` : 'Sin documento'}</span></span>
    : <span className="text-t3">Sin razón social</span>
  if (!editable || !razones.data) return actual
  if (!razones.data.length) return <span className="text-right text-t3">Sin razón social<br /><Link to={`/clientes/${c.cliente_id}`} className="text-xs text-accent hover:underline">Agregar en la ficha del cliente</Link></span>
  return (
    <span className="flex flex-col items-end gap-1">
      <Select value={c.razon_social_id ?? ''} disabled={asignar.isPending} onChange={(e) => asignar.mutate(e.target.value)} className="max-w-64">
        {!c.razon_social_id && <option value="">Elegir razón social…</option>}
        {razones.data.map((r) => <option key={r.id} value={r.id}>{r.nombre}{r.numero ? ` · ${r.numero}` : ''}</option>)}
      </Select>
      <MensajeError error={asignar.error} />
    </span>
  )
}

function Seccion({ titulo, children }: { titulo: string; children: React.ReactNode }) {
  return <div className="mt-5 border-t border-line pt-3"><div className="mb-1 text-xs font-semibold tracking-wide text-t3 uppercase">{titulo}</div>{children}</div>
}

/** R-27/R-28: nota de crédito total (anula la operación) o parcial (descuento, devolución de una parte). */
export function NotaCreditoModal({ comprobante, onCerrar }: { comprobante: Comprobante; onCerrar: () => void }) {
  const qc = useQueryClient()
  const motivos = useQuery({ queryKey: ['catalogo', 'motivos_nc'], queryFn: async () => ok(await supabase.from('motivo_nota_credito').select('*').order('codigo')) })
  const [f, setF] = useState({ motivo: '', serie: '', fecha: hoyISO(), monto: '', descripcion: '' })
  const motivo = motivos.data?.find((m) => m.codigo === f.motivo)
  const disponible = (comprobante.neto ?? 0) - (comprobante.notas_credito_neto ?? 0)
  const emitir = useMutation({
    mutationFn: async () => ok(await supabase.rpc('emitir_nota_credito', { p_comprobante: comprobante.id, p_serie_numero: f.serie, p_fecha: f.fecha,
      p_motivo: f.motivo, p_monto_neto: motivo?.anula ? null : Number(f.monto), p_descripcion: f.descripcion || null })),
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo={`Nota de crédito a ${comprobante.serie_numero}`} onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2">
          <Campo label="Motivo (catálogo 09 SUNAT)">
            <Select value={f.motivo} onChange={(e) => setF({ ...f, motivo: e.target.value })} autoFocus>
              <option value="">Elige…</option>
              {motivos.data?.map((m) => <option key={m.codigo} value={m.codigo}>{m.codigo} · {m.nombre}{m.anula ? ' (total)' : ''}</option>)}
            </Select>
          </Campo>
        </div>
        <Campo label="Serie-número de la nota"><Input value={f.serie} onChange={(e) => setF({ ...f, serie: e.target.value })} placeholder="E001-123" /></Campo>
        <Campo label="Fecha de emisión"><Input type="date" value={f.fecha} onChange={(e) => setF({ ...f, fecha: e.target.value })} /></Campo>
        {motivo && !motivo.anula && <Campo label={`Monto sin IGV (${comprobante.moneda})`} ayuda={`Disponible: ${dinero(disponible, comprobante.moneda)}`}>
          <Input type="number" step="0.01" value={f.monto} onChange={(e) => setF({ ...f, monto: e.target.value })} /></Campo>}
        <div className="sm:col-span-2"><Campo label="Detalle"><Input value={f.descripcion} onChange={(e) => setF({ ...f, descripcion: e.target.value })} /></Campo></div>
      </div>
      {motivo?.anula && <p className="mt-3 rounded-lg bg-warning-bg px-3 py-2 text-sm text-warning">
        Nota total por {dinero(disponible, comprobante.moneda)} sin IGV. La factura queda sin efecto y sus cuotas vuelven a "por facturar":
        luego vuelve a facturarlas o, si la venta se cayó, anula la venta.</p>}
      {motivo && !motivo.anula && <p className="mt-3 text-sm text-t2">Baja la deuda del cliente (con IGV) y el ingreso del mes de la nota (R-28).</p>}
      <div className="mt-3"><MensajeError error={emitir.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={!f.motivo || emitir.isPending} onClick={() => emitir.mutate()}>Emitir nota de crédito</Boton>
      </div>
    </Modal>
  )
}

/** R-90: nota de débito (mora, aumento u otro cargo): comprobante propio con su serie y correlativo; el cargo se suma a la
 *  venta de la factura y se cobra como cualquier factura. En Xero va como factura nueva. */
export function NotaDebitoModal({ comprobante, onCerrar }: { comprobante: Comprobante; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [f, setF] = useState({ concepto: '', serie: '', fecha: hoyISO(), monto: '', vence: '' })
  const series = useQuery({
    queryKey: ['series-nd', comprobante.empresa_id],
    queryFn: async () => ok(await supabase.from('v_serie_comprobante').select('serie, siguiente')
      .eq('empresa_id', comprobante.empresa_id!).eq('tipo', 'nota_debito').eq('activo', true).eq('electronica', false)),
  })
  const factorIgv = comprobante.neto ? (comprobante.total ?? 0) / comprobante.neto : 1
  const emitir = useMutation({
    mutationFn: async () => {
      if (!f.concepto.trim()) throw new Error('Escribe el concepto (por ejemplo: intereses por mora)')
      if (!(Number(f.monto) > 0)) throw new Error('Escribe el monto sin IGV')
      if (!f.serie.trim()) throw new Error('Escribe la serie y número de la nota de débito, tal como salió')
      ok(await supabase.rpc('emitir_nota_debito', { p_comprobante: comprobante.id!, p_serie_numero: f.serie, p_fecha: f.fecha,
        p_concepto: f.concepto, p_monto_neto: Number(f.monto), p_fecha_limite: f.vence || undefined }))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo={`Nota de débito a ${comprobante.serie_numero}`} onCerrar={onCerrar}>
      <p className="mb-3 text-sm text-t2">Es un comprobante nuevo con su propia serie y correlativo. El cargo se suma a la venta y se cobra
        como cualquier factura (si el cliente ya pagó, registra luego su pago). En Xero va como una factura nueva.</p>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2"><Campo label="Concepto"><Input value={f.concepto} onChange={(e) => setF({ ...f, concepto: e.target.value })}
          placeholder="Intereses por mora, aumento de tarifa…" autoFocus /></Campo></div>
        <Campo label="Serie-número de la nota" ayuda={series.data?.length
            ? <>Sugerido: {series.data.map((x) => <button key={x.serie} type="button" className="mr-2 text-accent hover:underline"
                onClick={() => setF({ ...f, serie: x.siguiente! })}>usar {x.siguiente}</button>)}</>
            : 'Tal como salió en SUNAT'}>
          <Input value={f.serie} onChange={(e) => setF({ ...f, serie: e.target.value })} placeholder={series.data?.[0]?.siguiente ?? 'FD01-1'} /></Campo>
        <Campo label="Fecha de emisión"><Input type="date" value={f.fecha} onChange={(e) => setF({ ...f, fecha: e.target.value })} /></Campo>
        <Campo label={`Monto sin IGV (${comprobante.moneda})`} ayuda={Number(f.monto) > 0 ? `Total con IGV: ${dinero(Number(f.monto) * factorIgv, comprobante.moneda)}` : undefined}>
          <Input type="number" step="0.01" value={f.monto} onChange={(e) => setF({ ...f, monto: e.target.value })} /></Campo>
        <Campo label="Vence (según cliente)"><Input type="date" value={f.vence} onChange={(e) => setF({ ...f, vence: e.target.value })} /></Campo>
      </div>
      <div className="mt-3"><MensajeError error={emitir.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={emitir.isPending} onClick={() => emitir.mutate()}>Registrar nota de débito</Boton>
      </div>
    </Modal>
  )
}
