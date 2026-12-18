import { useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { useNavigate } from 'react-router-dom'
import { ok, supabase } from '../lib/supabase'
import { Bar, BarChart, CartesianGrid, Legend, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts'
import { fecha, hoyISO, usd } from '../lib/formato'
import { ESTADOS, TRAMOS } from '../lib/estados'
import { Boton, Card, Estado, Input, Kpi, Nota, Pestanas, Select, Tabla, Titulo } from '../components/ui'
import { NotaDetraccion } from '../components/Detraccion'
import { PagoModal } from '../components/Pago'
import { GestionModal } from '../components/GestionCobranza'
import { AutodetraccionesPendientes } from '../components/Autodetraccion'
import type { Fila } from '../lib/db'
import { useOrigenSheet } from '../lib/origen'
import { EnSheet } from '../components/EnSheet'
import { MontoDoble, PorMoneda, useVerEn } from '../lib/moneda'

type Linea = Fila<'v_cobranza'>
type Comp = { comprobante_id: string; serie: string; cliente: string; cliente_id: string; empresa_id: number | null; vencimiento: string | null; tramo: string
  dias: number; saldo: number; saldo_usd: number; moneda: string; venta_id: string; detraccion: number }

export default function Cobranza() {
  const navigate = useNavigate()
  const [texto, setTexto] = useState('')
  const [tramo, setTramo] = useState('')
  const [vista, setVista] = useState<'cliente' | 'comprobante'>('cliente')
  const [pagar, setPagar] = useState<Comp | null>(null)
  const [moneda, setMoneda] = useState('')
  const { enVista, fmt } = useVerEn()   // R-08
  const [gestion, setGestion] = useState<{ cliente_id: string; cliente: string } | null>(null)
  const { puedeAgregar } = useOrigenSheet()   // R-71: los pagos vienen del sheet
  const { data } = useQuery({
    queryKey: ['cobranza'],
    queryFn: async () => ok(await supabase.from('v_cobranza').select('*').order('vencimiento')),
  })

  // La cartera se cobra por comprobante: se agrupan sus cuotas (la vista ya trae el saldo de cada una).
  const porComp = new Map<string, Comp>()
  for (const l of (data ?? []) as Linea[]) {
    const c = porComp.get(l.comprobante_id!) ?? { comprobante_id: l.comprobante_id!, serie: l.serie_numero ?? 'Comanda',
      cliente: l.cliente!, cliente_id: l.cliente_id!, empresa_id: l.empresa_id, vencimiento: l.vencimiento, tramo: l.tramo!, dias: l.dias_atraso ?? 0, saldo: 0, saldo_usd: 0,
      moneda: l.moneda!, venta_id: l.venta_id!, detraccion: 0 }
    c.saldo += l.saldo ?? 0
    c.saldo_usd += l.saldo_usd ?? 0
    c.detraccion += l.detraccion_pendiente ?? 0
    if ((l.dias_atraso ?? 0) > c.dias) { c.dias = l.dias_atraso ?? 0; c.tramo = l.tramo! }
    porComp.set(l.comprobante_id!, c)
  }
  const todos = [...porComp.values()]
  const t = texto.toLowerCase()
  const filas = todos.filter((c) => (!tramo || c.tramo === tramo) && (!moneda || c.moneda === moneda) && (!t || `${c.cliente} ${c.serie}`.toLowerCase().includes(t)))
    .sort((a, b) => b.dias - a.dias)
  const porTramo = (k: string) => todos.filter((c) => c.tramo === k).reduce((s, c) => s + enVista(c.saldo, c.moneda), 0)
  // Resumen para Gerencia: qué está pendiente y de quién depende (R-34, R-31, R-46)
  const { verEn } = useVerEn()
  const sinDec = (v: number) => new Intl.NumberFormat('es-PE', { style: 'currency', currency: verEn, maximumFractionDigits: 0 }).format(v)
  const alBanco = (c: Comp) => enVista(Math.max(0, c.saldo - c.detraccion), c.moneda)
  const vencidos = todos.filter((c) => c.dias > 0 && c.saldo - c.detraccion > 0.01)
  const porVencer = todos.filter((c) => c.dias === 0 && c.saldo - c.detraccion > 0.01)
  const conDetraccion = todos.filter((c) => c.detraccion > 0.01)
  const autodet = useQuery({
    queryKey: ['autodetracciones'],
    queryFn: async () => ok(await supabase.from('v_autodetraccion').select('*').eq('estado', 'pendiente').order('fecha_pago_completo')),
  })
  const hoy = useQuery({ queryKey: ['kpi_hoy'], queryFn: async () => ok(await supabase.from('v_kpi_hoy').select('*').maybeSingle()) })
  const detUsd = new Map<string, number>()
  for (const c of todos) detUsd.set(c.cliente_id, (detUsd.get(c.cliente_id) ?? 0) + enVista(c.detraccion, c.moneda))

  return (
    <>
      <Titulo>Cobranza</Titulo>
      <EnSheet que="Cada pago recibido" />
      <div className="mb-1 text-sm font-semibold">¿Qué está pendiente?</div>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-5">
        <Kpi label="Vencido: el cliente ya debió pagar" tono="critical" valor={sinDec(vencidos.reduce((s, c) => s + alBanco(c), 0))}
          detalle={`${new Set(vencidos.map((c) => c.cliente_id)).size} clientes · ${vencidos.length} facturas`} />
        <Kpi label="Por vencer: aún en plazo" valor={sinDec(porVencer.reduce((s, c) => s + alBanco(c), 0))}
          detalle={`${porVencer.length} facturas`} />
        <Kpi label="Detracción que debe depositar el cliente (BN)" valor={sinDec(conDetraccion.reduce((s, c) => s + enVista(c.detraccion, c.moneda), 0))}
          detalle={`${conDetraccion.length} facturas`} />
        <Kpi label="Autodetracción que nos toca hacer" valor={sinDec((autodet.data ?? []).reduce((s, a) => s + enVista(a.detraccion ?? 0, a.moneda), 0))}
          detalle={`${autodet.data?.length ?? 0} facturas pagadas al 100% sin detracción`} />
        <Kpi label="Aún sin facturar (contratos firmados)" valor={sinDec(enVista(hoy.data?.cxc_por_facturar_usd ?? 0, 'USD'))}
          detalle="se cobrará cuando se facture" />
      </div>
      <Nota>Vencido y por vencer es lo que el cliente debe depositar en la cuenta de la empresa (sin la detracción). La detracción la deposita
        el cliente en el Banco de la Nación; si pagó el 100% a nuestra cuenta, la detracción la hacemos nosotros (autodetracción).</Nota>
      <div className="mt-4 mb-1 text-sm font-semibold">Antigüedad de lo facturado por cobrar <span className="font-normal text-t3">· clic para filtrar</span></div>
      <div className="grid grid-cols-2 gap-3 md:grid-cols-5">
        {TRAMOS.map((k) => (
          <button key={k} onClick={() => setTramo(tramo === k ? '' : k)} className={`text-left ${tramo === k ? 'ring-2 ring-accent rounded-xl' : ''}`}>
            <Kpi label={ESTADOS[k].label} valor={sinDec(porTramo(k))} tono={k === '61-90' || k === '>90' ? 'critical' : undefined} />
          </button>
        ))}
      </div>
      <div className="mt-3 rounded-xl border border-line bg-s1 px-4 py-3"><div className="mb-1 text-xs text-t3">Por cobrar, por moneda (R-08)</div>
        <PorMoneda items={todos.map((c) => ({ monto: c.saldo, moneda: c.moneda }))} /></div>
      <div className="my-3 flex flex-wrap items-center gap-2">
        <Pestanas valor={vista} onCambio={setVista} opciones={[{ clave: 'cliente', label: '¿Quién nos debe?' }, { clave: 'comprobante', label: 'Por comprobante' }]} />
        <Input placeholder="Buscar cliente o comprobante…" value={texto} onChange={(e) => setTexto(e.target.value)} className="w-full sm:max-w-xs" />
        {vista === 'comprobante' && <Select value={moneda} onChange={(e) => setMoneda(e.target.value)} aria-label="Moneda">
          <option value="">Soles y dólares</option><option value="PEN">Solo en soles</option><option value="USD">Solo en dólares</option></Select>}
      </div>
      {vista === 'cliente' ? <PorCliente texto={t} tramo={tramo} detraccion={detUsd} onGestion={(c) => setGestion(c)} /> : <Card titulo={`${filas.length} comprobantes · ${fmt(filas.reduce((s, c) => s + enVista(c.saldo, c.moneda), 0))}`}>
        <Tabla filas={data ? filas : undefined} clave={(c) => c.comprobante_id} onFila={(c) => navigate(`/ventas/${c.venta_id}`)} vacio="No hay cartera pendiente" columnas={[
          { titulo: 'Comprobante', celda: (c) => <span className="whitespace-nowrap">{c.serie}</span> },
          { titulo: 'Cliente', celda: (c) => c.cliente },
          { titulo: 'Vence', celda: (c) => <span className="whitespace-nowrap">{fecha(c.vencimiento)}</span> },
          { titulo: 'Atraso', derecha: true, celda: (c) => (c.dias ? `${c.dias} d` : '—') },
          { titulo: 'Saldo', derecha: true, celda: (c) => <><MontoDoble v={c.saldo} moneda={c.moneda} /><NotaDetraccion saldo={c.saldo} detraccion={c.detraccion} moneda={c.moneda} /></> },
          { titulo: 'Antigüedad', celda: (c) => <Estado valor={c.tramo} /> },
          { titulo: '', celda: (c) => <div className="flex justify-end gap-1">
            {c.dias > 0 && <Boton variante="fantasma" onClick={(e) => { e.stopPropagation(); setGestion(c) }}>Gestión</Boton>}
            {puedeAgregar('pago') && <Boton onClick={(e) => { e.stopPropagation(); setPagar(c) }}>Pagar</Boton>}
          </div> },
        ]} />
      </Card>}
      <AutodetraccionesPendientes />
      <ProyeccionCobros />
      {gestion && <GestionModal clienteId={gestion.cliente_id} cliente={gestion.cliente} onCerrar={() => setGestion(null)} />}
      {pagar && <PagoModal onCerrar={() => setPagar(null)} clienteId={pagar.cliente_id} objetivo={{
        tipo: 'comprobante', id: pagar.comprobante_id, saldo: pagar.saldo, moneda: pagar.moneda, empresaId: pagar.empresa_id,
        descripcion: `${pagar.serie} · ${pagar.cliente}` }} />}
    </>
  )
}

/** R-37: cartera por cliente, del que más debe al que menos. */
function PorCliente({ texto, tramo, detraccion, onGestion }: { texto: string; tramo: string; detraccion: Map<string, number>
  onGestion: (c: { cliente_id: string; cliente: string }) => void }) {
  const navigate = useNavigate()
  const { data } = useQuery({
    queryKey: ['cobranza_cliente'],
    queryFn: async () => ok(await supabase.from('v_cobranza_cliente').select('*').order('por_cobrar_usd', { ascending: false })),
  })
  const filas = data?.filter((c) => (!tramo || c.tramo === tramo) && (!texto || c.cliente!.toLowerCase().includes(texto)))
  const { enVista, fmt, verEn } = useVerEn()   // R-08: los totales por cliente vienen en USD de la base
  const v = (x: number | null | undefined) => fmt(enVista(x ?? 0, 'USD'))
  return (
    <Card titulo={`${filas?.length ?? 0} clientes · ${v(filas?.reduce((s, c) => s + (c.por_cobrar_usd ?? 0), 0))}`}>
      <Tabla filas={filas} clave={(c) => c.cliente_id!} onFila={(c) => navigate(`/clientes/${c.cliente_id}`)} vacio="Nadie nos debe" columnas={[
        { titulo: 'Cliente', celda: (c) => <><div className="font-medium">{c.cliente}</div>
          <div className="text-xs text-t3">{c.comprobantes} comprobante{c.comprobantes === 1 ? '' : 's'}{(c.dias_atraso ?? 0) > 0 ? ` · ${c.dias_atraso} días de atraso` : c.proximo_vencimiento ? ` · vence ${fecha(c.proximo_vencimiento)}` : ''}</div>
          {c.proximo_paso && <div className="text-xs text-t2">Próximo paso: {c.proximo_paso}{c.proxima_fecha ? ` (${fecha(c.proxima_fecha)})` : ''}</div>}</> },
        { titulo: 'Por cobrar', derecha: true, celda: (c) => <>{v(c.por_cobrar_usd)}
          <NotaDetraccion saldo={enVista(c.por_cobrar_usd ?? 0, 'USD')} detraccion={detraccion.get(c.cliente_id!) ?? 0} moneda={verEn} /></> },
        { titulo: 'Vencido', derecha: true, celda: (c) => <span className={(c.vencido_usd ?? 0) > 0 ? 'text-critical' : 'text-t3'}>{v(c.vencido_usd)}</span> },
        { titulo: 'Antigüedad', celda: (c) => <Estado valor={c.tramo} /> },
        { titulo: 'Gestión', celda: (c) => c.estado_gestion ? <Estado valor={c.estado_gestion} /> : <span className="text-t3">—</span> },
        { titulo: '', celda: (c) => (c.vencido_usd ?? 0) > 0 &&
          <Boton variante="fantasma" onClick={(e) => { e.stopPropagation(); onGestion({ cliente_id: c.cliente_id!, cliente: c.cliente! }) }}>Gestión</Boton> },
      ]} />
    </Card>
  )
}

/** Cobros esperados en las próximas 13 semanas, según el vencimiento de cada cuota (R-23). */
function ProyeccionCobros() {
  const { data } = useQuery({
    queryKey: ['proyeccion_cobros'],
    queryFn: async () => ok(await supabase.from('v_proyeccion_cobros').select('*').order('semana')),
  })
  const porSemana = new Map((data ?? []).map((d) => [d.semana!, d]))
  const hoy = new Date(hoyISO() + 'T00:00:00Z')
  const lunes = new Date(hoy.getTime() - ((hoy.getUTCDay() + 6) % 7) * 86400000)
  const semanas = Array.from({ length: 13 }, (_, i) => new Date(lunes.getTime() + i * 7 * 86400000).toISOString().slice(0, 10))
  const filas = semanas.map((s, i) => {
    const d = porSemana.get(s)
    return { semana: i === 0 ? 'Esta semana' : fecha(s).slice(0, 6), Vencido: d?.vencido_usd ?? 0, Facturado: d?.facturado_usd ?? 0, 'Por facturar': d?.por_facturar_usd ?? 0 }
  })
  return (
    <Card titulo="Cobros esperados · próximas 13 semanas" className="mt-4">
      <div className="h-56 p-3">
        <ResponsiveContainer>
          <BarChart data={filas}>
            <CartesianGrid stroke="var(--line)" vertical={false} />
            <XAxis dataKey="semana" tick={{ fill: 'var(--text-2)', fontSize: 11 }} axisLine={false} tickLine={false} />
            <YAxis tickFormatter={(v) => `$${Math.round(v / 1000)}k`} tick={{ fill: 'var(--text-2)', fontSize: 12 }} axisLine={false} tickLine={false} width={48} />
            <Tooltip formatter={(v: number) => usd(v)} cursor={{ fill: 'var(--surface-2)' }}
              contentStyle={{ background: 'var(--surface-1)', border: '1px solid var(--line)', borderRadius: 8, color: 'var(--text-1)' }} />
            <Legend wrapperStyle={{ fontSize: 12, color: 'var(--text-2)' }} />
            <Bar dataKey="Vencido" stackId="c" fill="var(--critical)" />
            <Bar dataKey="Facturado" stackId="c" fill="var(--series-1)" />
            <Bar dataKey="Por facturar" stackId="c" fill="var(--series-3)" radius={[4, 4, 0, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </div>
      <Nota>Saldo de cada cuota en la semana en que vence; lo ya vencido se muestra en esta semana. Solo incluye cuotas ya planificadas: las renovaciones que aún no se registran no aparecen.</Nota>
    </Card>
  )
}
