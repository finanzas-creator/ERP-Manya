import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useEmpresas } from '../lib/catalogos'
import { DEV_AUTH, ok, supabase } from '../lib/supabase'
import { subirArchivo } from '../lib/archivos'
import { RazonSocialModal } from './RazonSocialModal'
import { BuscarRuc } from './BuscarRuc'
import { dinero, fecha, hoyISO, pct } from '../lib/formato'
import { Boton, Campo, Input, MensajeError, Modal, Select } from './ui'
import { TIPO_COMPROBANTE } from '../lib/estados'

const TIPO_TXT = TIPO_COMPROBANTE

/** Emitir un comprobante agrupando cuotas por facturar del mismo cliente (R-20, R-21, R-22). */
export function EmitirComprobante({ clienteId, preseleccion, onCerrar }:
  { clienteId: string; preseleccion: string[]; onCerrar: () => void }) {
  const qc = useQueryClient()
  const { data: empresas } = useEmpresas()
  const [empresa, setEmpresa] = useState<number | ''>('')
  const [tipo, setTipo] = useState('factura')
  const [serie, setSerie] = useState('')
  const [emision, setEmision] = useState(hoyISO())
  const [limite, setLimite] = useState('')
  const [elegidas, setElegidas] = useState<string[]>(preseleccion)
  const [detraccion, setDetraccion] = useState<number | null>(null)
  const [detraccionSugerida, setDetraccionSugerida] = useState<number | null>(null)
  // R-87: confirmar que NO fue emitida en SUNAT al elegir Nubefact, y revisar el resumen antes de emitir
  const [confirmarOrigen, setConfirmarOrigen] = useState(false)
  const [revisar, setRevisar] = useState(false)
  const [pdf, setPdf] = useState<File | null>(null)
  // R-24: razón social a la que se emite (la que se imprime y la que va a Xero como contacto)
  const [razon, setRazon] = useState('')
  const [nuevaRazon, setNuevaRazon] = useState(false)
  const razones = useQuery({
    queryKey: ['razones', clienteId],
    queryFn: async () => ok(await supabase.from('razon_social').select('id, nombre, numero, tipo_documento')
      .eq('cliente_id', clienteId).is('anulado_en', null).order('nombre')),
  })
  useEffect(() => { if (razones.data?.length === 1 && !razon) setRazon(razones.data[0].id) }, [razones.data]) // eslint-disable-line react-hooks/exhaustive-deps
  // R-85: monto a facturar por cuota (sin IGV); vacío = toda la cuota
  const [montos, setMontos] = useState<Record<string, string>>({})
  const [xml, setXml] = useState<File | null>(null)

  const cuotasPlan = useQuery({
    queryKey: ['por-facturar', clienteId],
    queryFn: async () => ok(await supabase.from('v_cuota').select('id, venta_id, orden, concepto, servicio, marca, monto_neto, total, moneda, fecha_contrato')
      .eq('cliente_id', clienteId).is('comprobante_id', null).eq('pagada', false).order('fecha_contrato').order('venta_id').order('orden')),
  })
  // R-10, R-85: lo que falta facturar de cada contrato del cliente (aún sin cuota) también se puede incluir; al emitir
  // se crea su cuota por el monto elegido. Su id en la lista es "falta:<venta>".
  const faltas = useQuery({
    queryKey: ['falta-facturar', clienteId],
    queryFn: async () => ok(await supabase.from('v_venta').select('id, servicio, marca, moneda, fecha_contrato, falta_planificar, pct_igv')
      .eq('cliente_id', clienteId).eq('estado_plan', 'falta_planificar').gt('falta_planificar', 0).order('fecha_contrato')),
  })
  const cuotas = { data: [...(cuotasPlan.data ?? []), ...(faltas.data ?? []).map((v) => ({
    id: `falta:${v.id}`, venta_id: v.id, orden: null, concepto: 'Falta facturar del contrato', servicio: v.servicio, marca: v.marca,
    monto_neto: v.falta_planificar, total: (v.falta_planificar ?? 0) * (1 + (v.pct_igv ?? 0)), moneda: v.moneda, fecha_contrato: v.fecha_contrato,
  }))] }
  const esFalta = (id: string) => id.startsWith('falta:')

  // R-39: series de la empresa elegida; se propone el siguiente número de la primera
  const series = useQuery({
    queryKey: ['series', empresa, tipo], enabled: !!empresa && tipo !== 'comanda',
    queryFn: async () => ok(await supabase.from('v_serie_comprobante').select('serie, siguiente, electronica')
      .eq('empresa_id', Number(empresa)).eq('tipo', tipo as 'factura').eq('activo', true).order('serie')),
  })
  // el siguiente número de cada serie es solo una sugerencia (en gris): el número real lo escribe o acepta el usuario
  const sugeridos = series.data?.filter((x) => !x.electronica).map((x) => x.siguiente!).filter(Boolean) ?? []
  // R-86: con una serie electrónica se emite por Nubefact: número asignado, fecha de hoy, PDF y XML oficiales
  const electronicas = series.data?.filter((x) => x.electronica) ?? []
  // Mientras se terminan de registrar las facturas emitidas en el portal de SUNAT, se elige cómo se emitió (R-86);
  // por defecto: ya emitida en SUNAT (solo se registra)
  const [origen, setOrigen] = useState<'sunat' | 'nubefact'>('sunat')
  const [serieElec, setSerieElec] = useState('')
  const conNubefact = electronicas.length > 0 && (tipo === 'factura' || tipo === 'boleta')
  const porNubefact = conNubefact && origen === 'nubefact'
  const elec = electronicas.find((x) => x.serie === serieElec) ?? electronicas[0]
  const [descripciones, setDescripciones] = useState<Record<string, string>>({})
  const [resultado, setResultado] = useState<{ serie_numero: string; enlace?: string; aceptada_por_sunat?: boolean; sunat?: string | null; pdf?: boolean } | null>(null)

  const sel = cuotas.data?.filter((c) => elegidas.includes(c.id!)) ?? []
  // R-40: la venta lleva su empresa; el comprobante se emite por esa misma (viene ya elegida)
  const ventasSel = [...new Set(sel.map((c) => c.venta_id!))].sort()
  const empresasVenta = useQuery({
    queryKey: ['empresa-ventas', ventasSel], enabled: ventasSel.length > 0,
    queryFn: async () => ok(await supabase.from('venta').select('empresa_id').in('id', ventasSel)),
  })
  const deVentas = [...new Set((empresasVenta.data ?? []).map((v) => v.empresa_id).filter((e): e is number => e != null))]
  useEffect(() => { if (deVentas.length === 1 && empresa !== deVentas[0]) setEmpresa(deVentas[0]) }, [deVentas.join()]) // eslint-disable-line react-hooks/exhaustive-deps
  const moneda = sel[0]?.moneda ?? 'USD'
  // R-85: lo que se factura de cada cuota (sin IGV) y su total con IGV, en proporción
  const aFacturar = (c: { id: string | null; monto_neto: number | null }) => {
    const m = montos[c.id!]
    return m === undefined || m === '' ? (c.monto_neto ?? 0) : Number(m)
  }
  const totalDe = (c: { id: string | null; monto_neto: number | null; total: number | null }) =>
    c.monto_neto ? (c.total ?? 0) * aFacturar(c) / c.monto_neto : 0
  const total = sel.reduce((s, c) => s + totalDe(c), 0)
  const conIgv = sel.some((c) => (c.total ?? 0) > (c.monto_neto ?? 0) + 0.005)
  useEffect(() => {   // detracción sugerida por la regla R-22 (por el total que se factura); editable
    if (!sel.length) { setDetraccion(null); return }
    supabase.rpc('detraccion_por_total', { p_tipo: tipo as 'factura', p_total: total, p_moneda: moneda as 'USD', p_con_igv: conIgv, p_fecha: emision })
      .then((r) => { setDetraccion(Number(r.data ?? 0)); setDetraccionSugerida(Number(r.data ?? 0)) })
  }, [elegidas.join(), tipo, emision, total.toFixed(2)]) // eslint-disable-line react-hooks/exhaustive-deps
  // R-87 (e): avisos que no bloquean
  const normal = serie.trim().toUpperCase().replace(/\s/g, '').replace(/^([A-Z0-9]{4})-0*(\d+)$/, '$1-$2')
  const formaOk = /^[A-Z0-9]{4}-[1-9]\d{0,7}$/.test(normal)
  const deSerie = series.data?.find((x) => !x.electronica && normal.startsWith(`${x.serie}-`))
  const avisos: string[] = []
  if (!porNubefact && tipo !== 'comanda' && serie.trim()) {
    if (!formaOk) avisos.push('El número debe tener la forma SERIE-NÚMERO, por ejemplo E001-4424.')
    else if (series.data?.some((x) => x.electronica && normal.startsWith(`${x.serie}-`)))
      avisos.push(`${normal.split('-')[0]} es la serie de Nubefact: un comprobante ya emitido en SUNAT no puede usarla.`)
    else if (deSerie && normal !== deSerie.siguiente) {
      const n = Number(normal.split('-')[1]); const esperado = Number(deSerie.siguiente!.split('-')[1])
      avisos.push(n < esperado
        ? `${normal} es anterior al último registrado (el siguiente es ${deSerie.siguiente}): ¿es una factura del portal que faltaba cargar?`
        : `El siguiente esperado de la serie es ${deSerie.siguiente}: revisa que ${normal} sea correcto.`)
    }
    if (emision > hoyISO()) avisos.push('La fecha de emisión no puede ser futura.')
    else if (emision < new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10)) avisos.push('La fecha de emisión tiene más de 30 días: revisa que sea correcta.')
  }
  if (detraccion != null && detraccionSugerida != null && Math.abs(detraccion - detraccionSugerida) > 0.0001)
    avisos.push(`El % de detracción (${pct(detraccion)}) es distinto del sugerido por la regla (${pct(detraccionSugerida)}).`)

  const emitir = useMutation({
    mutationFn: async () => {
      if (!empresa) throw new Error('Elige la empresa emisora')
      if (tipo !== 'comanda' && !porNubefact && !serie.trim()) throw new Error('Escribe la serie y número del comprobante (o usa el sugerido)')
      if (tipo !== 'comanda' && razones.data?.length && !razon) throw new Error('Elige la razón social a la que se emite (R-24)')
      for (const c of sel) {
        const m = aFacturar(c)
        if (!(m > 0)) throw new Error(`Escribe un monto mayor que cero para "${c.concepto}"`)
        if (m > (c.monto_neto ?? 0) + 0.005) throw new Error(`"${c.servicio}": no se puede facturar más que ${esFalta(c.id!) ? 'lo que falta del contrato' : 'la cuota'} (R-85)`)
      }
      if (porNubefact && !revisar) { setRevisar(true); return }   // R-87: primero el resumen
      // R-10: lo que falta facturar de un contrato pasa al plan como una cuota por el monto elegido
      const ids: string[] = []
      for (const qid of elegidas) {
        const c = sel.find((x) => x.id === qid)
        if (!c) continue
        if (!esFalta(qid)) { ids.push(qid); continue }
        const nueva = ok(await supabase.rpc('agregar_cuota', { p_venta: c.venta_id!, p_concepto: 'Saldo del contrato', p_monto: aFacturar(c) })) as unknown as string
        ids.push(nueva)
        setElegidas((e) => e.map((x) => (x === qid ? nueva : x)))   // si algo falla después, no se vuelve a crear
      }
      const montosEnviar = ids.map((qid) => { const c = sel.find((x) => x.id === qid); const m = c ? aFacturar(c) : null
        return c && m != null && Math.abs(m - (c.monto_neto ?? 0)) > 0.005 ? m : null })
      if (porNubefact) {   // R-86
        if (DEV_AUTH) throw new Error('En el entorno local no hay conexión con Nubefact.')
        if (!razon) throw new Error('Elige la razón social a la que se emite (R-24)')
        const { data, error } = await supabase.functions.invoke('nubefact', { body: {
          accion: 'emitir', empresa: Number(empresa), tipo, serie: elec!.serie, cuotas: ids, montos: montosEnviar,
          descripciones: elegidas.map((qid) => descripciones[qid]?.trim() || null), fecha_limite: limite || null,
          pct_detraccion: detraccion, razon_social: razon } })
        if (error) {
          const r = (error as { context?: Response }).context
          const j = r && typeof r.json === 'function' ? await r.json().catch(() => null) : null
          throw new Error(j?.error ?? 'No se pudo conectar con Nubefact. Revisa tu conexión e intenta de nuevo.')
        }
        qc.invalidateQueries()
        if (data?.pendiente) throw new Error(`${data.serie_numero} quedó pendiente: Nubefact no respondió (${data.error}). En Facturación, ábrelo y usa "Verificar en Nubefact"; no lo emitas de nuevo.`)
        if (!data?.emitido) throw new Error(`Nubefact no lo emitió: ${data?.error ?? 'sin detalle'}. El comprobante quedó anulado y los servicios siguen por facturar; corrige y vuelve a emitir.`)
        setResultado(data)
        return
      }
      const id = ok(await supabase.rpc('emitir_comprobante_montos', {
        p_empresa: Number(empresa), p_tipo: tipo as 'factura', p_serie_numero: serie, p_fecha_emision: emision,
        p_cuotas: ids, p_fecha_limite: limite || undefined, p_pct_detraccion: detraccion ?? undefined,
        p_razon_social: razon || undefined,
        // vacío o igual a la cuota = toda la cuota; menor = se divide y el saldo queda por facturar (R-85)
        p_montos: montosEnviar as unknown as number[],
      })) as string
      // R-74: con su PDF, el comprobante se adjunta solo a su factura en Xero
      if (pdf || xml) {
        try {
          // misma carpeta que al subirlo desde Facturación: RUC de la empresa / serie-número
          const prefijo = `${empresas?.find((e) => e.id === empresa)?.ruc ?? empresa}/${serie || id}`
          const datos: { archivo_pdf?: string; archivo_xml?: string } = {}
          if (pdf) datos.archivo_pdf = await subirArchivo('comprobantes', prefijo, pdf)
          if (xml) datos.archivo_xml = await subirArchivo('comprobantes', prefijo, xml)
          ok(await supabase.from('comprobante').update(datos).eq('id', id))
        } catch (e) {
          qc.invalidateQueries()
          throw new Error(`El comprobante se emitió, pero el archivo no se subió (${(e as Error).message}). Súbelo desde Facturación.`)
        }
      }
    },
    onSuccess: () => { qc.invalidateQueries(); if (!porNubefact) onCerrar() },
    onError: () => { setRevisar(false); qc.invalidateQueries() },   // si ya se crearon cuotas, la lista las muestra
  })

  if (resultado) return (
    <Modal titulo="Comprobante emitido" onCerrar={onCerrar}>
      <div className="flex flex-col gap-2 text-sm">
        <div className="text-lg font-semibold">{resultado.serie_numero}</div>
        <div className={resultado.aceptada_por_sunat ? 'text-good' : 'text-warning'}>
          {resultado.aceptada_por_sunat ? 'Aceptado por SUNAT' : 'Emitido en Nubefact; SUNAT aún no confirma'}{resultado.sunat ? ` · ${resultado.sunat}` : ''}</div>
        <div className="text-t2">{resultado.pdf ? 'PDF y XML guardados; el PDF se adjunta solo en Xero.' : 'No se pudo guardar el PDF; ábrelo desde el enlace.'}</div>
        {resultado.enlace && <a className="text-accent hover:underline" href={`${resultado.enlace}.pdf`} target="_blank" rel="noopener">Ver el PDF en Nubefact</a>}
      </div>
      <div className="mt-4 flex justify-end"><Boton variante="primario" onClick={onCerrar}>Listo</Boton></div>
    </Modal>
  )

  return (
    <Modal titulo="Emitir comprobante" onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Empresa emisora" ayuda={deVentas.length > 1 ? 'Ojo: elegiste servicios de empresas distintas; emite un comprobante por empresa'
            : deVentas.length === 1 ? 'La de la venta (R-40)' : undefined}>
          <Select value={empresa} onChange={(e) => setEmpresa(Number(e.target.value))} disabled={deVentas.length === 1}>
            <option value="">Seleccionar…</option>
            {empresas?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
          </Select>
        </Campo>
        <Campo label="Tipo">
          <Select value={tipo} onChange={(e) => setTipo(e.target.value)}>
            <option value="factura">Factura</option><option value="boleta">Boleta</option>
            <option value="recibo_honorarios">Recibo por honorarios</option><option value="comanda">Comanda (interna)</option>
          </Select>
        </Campo>
        {tipo !== 'comanda' && <div className="sm:col-span-2">
          <Campo label="Razón social (a quién se emite)" ayuda={razones.data && !razones.data.length
              ? 'El cliente no tiene razón social registrada: agrégala con su RUC'
              : 'Es la que se imprime en el comprobante y la que va a Xero (R-24)'}>
            <Select value={razon} onChange={(e) => setRazon(e.target.value)}>
              <option value="">Seleccionar…</option>
              {razones.data?.map((r) => <option key={r.id} value={r.id}>{r.nombre}{r.numero ? ` · ${r.tipo_documento} ${r.numero}` : ''}</option>)}
            </Select>
          </Campo>
          {/* R-24: con el RUC se elige la razón social; si el cliente no la tiene, SUNAT da sus datos y se agrega */}
          <div className="mt-2"><BuscarRuc
            existentes={(razones.data ?? []).map((r) => ({ id: r.id, ruc: r.numero, nombre: r.nombre }))}
            onExistente={setRazon}
            onNuevo={async (d) => {
              const nueva = ok(await supabase.from('razon_social').insert({ cliente_id: clienteId, tipo_documento: 'RUC', numero: d.ruc,
                nombre: d.nombre, direccion_fiscal: d.direccion || null }).select('id').single())
              await razones.refetch(); setRazon(nueva.id); qc.invalidateQueries({ queryKey: ['razones'] })
            }} /></div>
          <button type="button" className="mt-1 text-xs text-accent hover:underline" onClick={() => setNuevaRazon(true)}>+ Agregar razón social con otro documento (DNI, extranjero…)</button>
        </div>}
        {conNubefact && <div className="sm:col-span-2">
          <div className="mb-1 text-xs font-medium text-t2">¿Cómo se emite?</div>
          <div className="flex flex-col gap-1 rounded-lg border border-line p-2 text-sm sm:flex-row sm:gap-4">
            <label className="flex items-center gap-2"><input type="radio" name="origen" checked={origen === 'sunat'} onChange={() => { setOrigen('sunat'); setRevisar(false) }} />
              Ya emitida en SUNAT <span className="text-xs text-t3">(solo registrar)</span></label>
            <label className="flex items-center gap-2"><input type="radio" name="origen" checked={origen === 'nubefact'}
              onChange={() => setConfirmarOrigen(true)} />
              Emitir ahora en Nubefact</label>
          </div>
          <p className="mt-1 text-xs text-t3">{origen === 'sunat'
            ? 'Esta factura ya fue emitida en el portal de SUNAT: el sistema solo la registra con su número y su PDF.'
            : 'Se emitirá una factura NUEVA ante SUNAT por Nubefact, con el número que asigne el sistema.'}</p>
        </div>}
        {porNubefact ? <Campo label="Serie-número" ayuda="Lo asigna el sistema al emitir por Nubefact (R-86)">
          {electronicas.length > 1
            ? <Select value={elec?.serie ?? ''} onChange={(e) => setSerieElec(e.target.value)}>
                {electronicas.map((x) => <option key={x.serie} value={x.serie!}>{x.siguiente}</option>)}</Select>
            : <Input value={elec?.siguiente ?? ''} disabled />}
        </Campo>
        : tipo !== 'comanda' && <Campo label="Serie-número" ayuda={<>{sugeridos.length
            ? <>Sugerido: {sugeridos.map((x) => <button key={x} type="button" className="mr-2 text-accent hover:underline" onClick={() => setSerie(x)}>usar {x}</button>)}</>
            : 'Tal como salió en el comprobante'}</>}>
          <Input placeholder={sugeridos[0] ?? 'E001-1234'} value={serie} onChange={(e) => setSerie(e.target.value)} /></Campo>}
        <Campo label="Fecha de emisión" ayuda={porNubefact ? 'Por Nubefact se emite con la fecha de hoy' : undefined}>
          <Input type="date" value={porNubefact ? hoyISO() : emision} onChange={(e) => setEmision(e.target.value)} disabled={porNubefact} /></Campo>
        <Campo label="Vence (según cliente)"><Input type="date" value={limite} onChange={(e) => setLimite(e.target.value)} /></Campo>
        <Campo label="% detracción" ayuda="Sugerido por la regla R-22">
          <Input type="number" step="0.01" value={detraccion == null ? '' : detraccion * 100}
            onChange={(e) => setDetraccion(Number(e.target.value) / 100)} />
        </Campo>
      </div>
      <div className="mt-4 text-xs font-medium text-t2">¿Qué servicios incluye esta factura?</div>
      <p className="text-xs text-t3">{(cuotas.data?.length ?? 0) > 1
        ? 'Marca todos los servicios que van en esta misma factura (del mismo cliente y moneda). Los que no marques quedan por facturar.'
        : 'Este es el único servicio por facturar de este cliente.'}</p>
      <div className="mt-1 max-h-56 overflow-y-auto rounded-lg border border-line">
        {cuotas.data?.map((c) => {
          const elegida = elegidas.includes(c.id!)
          const parcial = elegida && Math.abs(aFacturar(c) - (c.monto_neto ?? 0)) > 0.005
          return (
            <div key={c.id} className="border-b border-line px-3 py-2 text-sm last:border-0">
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={elegida}
                  onChange={(e) => setElegidas(e.target.checked ? [...elegidas, c.id!] : elegidas.filter((x) => x !== c.id))} />
                <span className="flex-1"><span className="font-medium">{c.servicio}</span>
                  <span className="block text-xs text-t3">{[c.marca, c.concepto, `venta del ${fecha(c.fecha_contrato)}`].filter(Boolean).join(' · ')}</span></span>
                <span className="num">{dinero(elegida ? totalDe(c) : c.total, c.moneda)}</span>
              </label>
              {elegida && <div className="mt-1.5 flex flex-wrap items-center gap-2 pl-6 text-xs text-t2">
                <span>Monto a facturar (sin IGV)</span>
                <Input type="number" step="0.01" min="0" className="w-32 py-1" aria-label={`Monto a facturar de ${c.concepto}`}
                  value={montos[c.id!] ?? String(c.monto_neto ?? '')} onChange={(e) => setMontos({ ...montos, [c.id!]: e.target.value })} />
                <span className="text-t3">de {dinero(c.monto_neto, c.moneda)}{esFalta(c.id!) ? ' que falta del contrato' : ''}</span>
                {parcial && aFacturar(c) < (c.monto_neto ?? 0) && aFacturar(c) > 0 &&
                  <span className="text-warning">queda {dinero((c.monto_neto ?? 0) - aFacturar(c), c.moneda)} por facturar</span>}
                {aFacturar(c) > (c.monto_neto ?? 0) + 0.005 && <span className="text-critical">más que la cuota</span>}
              </div>}
              {elegida && porNubefact && <div className="mt-1.5 pl-6">
                <Input className="w-full py-1" placeholder={`Descripción en la factura (por defecto: ${c.servicio} - detalle de la venta)`}
                  aria-label={`Descripción en la factura de ${c.concepto}`} maxLength={250}
                  value={descripciones[c.id!] ?? ''} onChange={(e) => setDescripciones({ ...descripciones, [c.id!]: e.target.value })} />
              </div>}
            </div>
          )
        })}
      </div>
      <div className="mt-3 flex justify-between text-sm">
        <span className="text-t2">Total del comprobante</span>
        <span className="num font-semibold">{dinero(total, moneda)}{detraccion ? <span className="ml-2 font-normal text-t3">detracción {pct(detraccion)} = {dinero(total * detraccion, moneda)}</span> : null}</span>
      </div>
      {tipo !== 'comanda' && !porNubefact && <div className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="PDF del comprobante" ayuda="Se adjunta solo a la factura en Xero (R-74)">
          <input type="file" accept="application/pdf" className="text-sm" onChange={(e) => setPdf(e.target.files?.[0] ?? null)} />
        </Campo>
        <Campo label="XML (opcional)">
          <input type="file" accept=".xml,text/xml,application/xml" className="text-sm" onChange={(e) => setXml(e.target.files?.[0] ?? null)} />
        </Campo>
      </div>}
      {avisos.length > 0 && <ul className="mt-3 flex flex-col gap-1 rounded-lg bg-warning-bg px-3 py-2 text-xs text-warning">
        {avisos.map((a) => <li key={a}>⚠ {a}</li>)}</ul>}
      {revisar && porNubefact && <div className="mt-3 rounded-lg border-2 border-accent px-3 py-2 text-sm">
        <div className="font-semibold">Vas a emitir ante SUNAT (no se puede deshacer desde aquí):</div>
        <div className="mt-1 text-t2">{TIPO_TXT[tipo]} <b>{elec?.siguiente}</b> de {empresas?.find((e) => e.id === empresa)?.nombre}</div>
        <div className="text-t2">A: <b>{razones.data?.find((r) => r.id === razon)?.nombre ?? '— elige la razón social —'}</b>
          {razones.data?.find((r) => r.id === razon)?.numero ? ` · RUC ${razones.data?.find((r) => r.id === razon)?.numero}` : ''}</div>
        <div className="text-t2">Total: <b>{dinero(total, moneda)}</b>{detraccion ? ` · detracción ${pct(detraccion)}` : ''}{limite ? ` · vence ${fecha(limite)}` : ' · al contado'}</div>
        <div className="mt-1 text-xs text-t3">Revisa los datos y confirma con el botón de abajo.</div>
      </div>}
      <div className="mt-3"><MensajeError error={emitir.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={!elegidas.length || emitir.isPending} onClick={() => emitir.mutate()}>
          {emitir.isPending && porNubefact ? 'Emitiendo en Nubefact…' : porNubefact ? (revisar ? 'Confirmar y emitir en Nubefact' : 'Emitir en Nubefact') : 'Registrar comprobante'}</Boton>
      </div>
      {confirmarOrigen && <Modal titulo="¿Emitir en Nubefact?" onCerrar={() => setConfirmarOrigen(false)}>
        <p className="text-sm"><b>¿Seguro que esta factura NO fue emitida en SUNAT?</b></p>
        <p className="mt-2 text-sm text-t2">Si ya la emitiste en el portal de SUNAT, elige "Ya emitida en SUNAT" para solo registrarla.
          Emitir en Nubefact crea una factura nueva ante SUNAT: si ya existía, el cliente quedaría con dos facturas por lo mismo.</p>
        <div className="mt-4 flex flex-wrap justify-end gap-2">
          <Boton onClick={() => setConfirmarOrigen(false)}>No, ya está emitida en SUNAT</Boton>
          <Boton variante="primario" onClick={() => { setOrigen('nubefact'); setConfirmarOrigen(false) }}>Sí, emitirla en Nubefact</Boton>
        </div>
      </Modal>}
      {nuevaRazon && <RazonSocialModal clienteId={clienteId} razon={null} onCerrar={() => setNuevaRazon(false)} onGuardada={setRazon} />}
    </Modal>
  )
}
