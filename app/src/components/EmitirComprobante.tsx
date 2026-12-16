import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useEmpresas } from '../lib/catalogos'
import { ok, supabase } from '../lib/supabase'
import { subirArchivo } from '../lib/archivos'
import { RazonSocialModal } from './RazonSocialModal'
import { BuscarRuc } from './BuscarRuc'
import { dinero, fecha, hoyISO, pct } from '../lib/formato'
import { Boton, Campo, Input, MensajeError, Modal, Select } from './ui'

/** Emitir un comprobante agrupando cuotas por facturar del mismo cliente (R-20, R-21, R-22). */
export function EmitirComprobante({ clienteId, preseleccion, onCerrar }:
  { clienteId: string; preseleccion: string[]; onCerrar: () => void }) {
  const qc = useQueryClient()
  const { data: empresas } = useEmpresas()
  const [empresa, setEmpresa] = useState<number | ''>('')
  const [tipo, setTipo] = useState('factura')
  const [serie, setSerie] = useState('')
  const [serieEscrita, setSerieEscrita] = useState(false)   // lo que escribe el usuario manda sobre la sugerencia
  const [emision, setEmision] = useState(hoyISO())
  const [limite, setLimite] = useState('')
  const [elegidas, setElegidas] = useState<string[]>(preseleccion)
  const [detraccion, setDetraccion] = useState<number | null>(null)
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

  const cuotas = useQuery({
    queryKey: ['por-facturar', clienteId],
    queryFn: async () => ok(await supabase.from('v_cuota').select('id, venta_id, orden, concepto, servicio, marca, monto_neto, total, moneda, fecha_contrato')
      .eq('cliente_id', clienteId).is('comprobante_id', null).eq('pagada', false).order('fecha_contrato').order('venta_id').order('orden')),
  })

  // R-39: series de la empresa elegida; se propone el siguiente número de la primera
  const series = useQuery({
    queryKey: ['series', empresa, tipo], enabled: !!empresa && tipo !== 'comanda',
    queryFn: async () => ok(await supabase.from('v_serie_comprobante').select('serie, siguiente')
      .eq('empresa_id', Number(empresa)).eq('tipo', tipo as 'factura').eq('activo', true).order('serie')),
  })
  useEffect(() => { if (series.data?.[0] && !serieEscrita) setSerie(series.data[0].siguiente!) }, [series.data, serieEscrita])

  useEffect(() => {   // detracción sugerida por la regla R-22; editable
    if (!elegidas.length) { setDetraccion(null); return }
    supabase.rpc('detraccion_sugerida', { p_tipo: tipo, p_cuotas: elegidas, p_fecha: emision })
      .then((r) => setDetraccion(Number(r.data ?? 0)))
  }, [elegidas, tipo, emision])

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

  const emitir = useMutation({
    mutationFn: async () => {
      if (!empresa) throw new Error('Elige la empresa emisora')
      if (tipo !== 'comanda' && razones.data?.length && !razon) throw new Error('Elige la razón social a la que se emite (R-24)')
      for (const c of sel) {
        const m = aFacturar(c)
        if (!(m > 0)) throw new Error(`Escribe un monto mayor que cero para "${c.concepto}"`)
        if (m > (c.monto_neto ?? 0) + 0.005) throw new Error(`"${c.concepto}": no se puede facturar más que la cuota (R-85)`)
      }
      const id = ok(await supabase.rpc('emitir_comprobante_montos', {
        p_empresa: Number(empresa), p_tipo: tipo as 'factura', p_serie_numero: serie, p_fecha_emision: emision,
        p_cuotas: elegidas, p_fecha_limite: limite || undefined, p_pct_detraccion: detraccion ?? undefined,
        p_razon_social: razon || undefined,
        // vacío o igual a la cuota = toda la cuota; menor = se divide y el saldo queda por facturar (R-85)
        p_montos: elegidas.map((qid) => { const c = sel.find((x) => x.id === qid); const m = c ? aFacturar(c) : null
          return c && m != null && Math.abs(m - (c.monto_neto ?? 0)) > 0.005 ? m : null }) as unknown as number[],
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
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })

  return (
    <Modal titulo="Emitir comprobante" onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Empresa emisora" ayuda={deVentas.length > 1 ? 'Ojo: elegiste cuotas de ventas de empresas distintas; emite un comprobante por empresa'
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
        {tipo !== 'comanda' && <Campo label="Serie-número" ayuda={series.data && series.data.length > 1
            ? <>Otras series: {series.data.slice(1).map((x) => <button key={x.serie} type="button" className="mr-2 text-accent hover:underline" onClick={() => setSerie(x.siguiente!)}>{x.siguiente}</button>)}</>
            : series.data?.length ? 'Siguiente número de la serie' : undefined}>
          <Input placeholder="E001-1234" value={serie} onChange={(e) => { setSerie(e.target.value); setSerieEscrita(true) }} /></Campo>}
        <Campo label="Fecha de emisión"><Input type="date" value={emision} onChange={(e) => setEmision(e.target.value)} /></Campo>
        <Campo label="Vence (según cliente)"><Input type="date" value={limite} onChange={(e) => setLimite(e.target.value)} /></Campo>
        <Campo label="% detracción" ayuda="Sugerido por la regla R-22">
          <Input type="number" step="0.01" value={detraccion == null ? '' : detraccion * 100}
            onChange={(e) => setDetraccion(Number(e.target.value) / 100)} />
        </Campo>
      </div>
      <div className="mt-4 text-xs font-medium text-t2">Cuotas a incluir</div>
      <div className="mt-1 max-h-56 overflow-y-auto rounded-lg border border-line">
        {cuotas.data?.map((c) => {
          const elegida = elegidas.includes(c.id!)
          const parcial = elegida && Math.abs(aFacturar(c) - (c.monto_neto ?? 0)) > 0.005
          return (
            <div key={c.id} className="border-b border-line px-3 py-2 text-sm last:border-0">
              <label className="flex items-center gap-2">
                <input type="checkbox" checked={elegida}
                  onChange={(e) => setElegidas(e.target.checked ? [...elegidas, c.id!] : elegidas.filter((x) => x !== c.id))} />
                <span className="flex-1">{[c.marca, c.servicio, c.concepto].filter(Boolean).join(' · ')} <span className="text-t3">(venta del {fecha(c.fecha_contrato)})</span></span>
                <span className="num">{dinero(elegida ? totalDe(c) : c.total, c.moneda)}</span>
              </label>
              {elegida && <div className="mt-1.5 flex flex-wrap items-center gap-2 pl-6 text-xs text-t2">
                <span>Monto a facturar (sin IGV)</span>
                <Input type="number" step="0.01" min="0" className="w-32 py-1" aria-label={`Monto a facturar de ${c.concepto}`}
                  value={montos[c.id!] ?? String(c.monto_neto ?? '')} onChange={(e) => setMontos({ ...montos, [c.id!]: e.target.value })} />
                <span className="text-t3">de {dinero(c.monto_neto, c.moneda)}</span>
                {parcial && aFacturar(c) < (c.monto_neto ?? 0) && aFacturar(c) > 0 &&
                  <span className="text-warning">queda {dinero((c.monto_neto ?? 0) - aFacturar(c), c.moneda)} por facturar</span>}
                {aFacturar(c) > (c.monto_neto ?? 0) + 0.005 && <span className="text-critical">más que la cuota</span>}
              </div>}
            </div>
          )
        })}
      </div>
      <div className="mt-3 flex justify-between text-sm">
        <span className="text-t2">Total del comprobante</span>
        <span className="num font-semibold">{dinero(total, moneda)}{detraccion ? <span className="ml-2 font-normal text-t3">detracción {pct(detraccion)} = {dinero(total * detraccion, moneda)}</span> : null}</span>
      </div>
      {tipo !== 'comanda' && <div className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="PDF del comprobante" ayuda="Se adjunta solo a la factura en Xero (R-74)">
          <input type="file" accept="application/pdf" className="text-sm" onChange={(e) => setPdf(e.target.files?.[0] ?? null)} />
        </Campo>
        <Campo label="XML (opcional)">
          <input type="file" accept=".xml,text/xml,application/xml" className="text-sm" onChange={(e) => setXml(e.target.files?.[0] ?? null)} />
        </Campo>
      </div>}
      <div className="mt-3"><MensajeError error={emitir.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={!elegidas.length || emitir.isPending} onClick={() => emitir.mutate()}>Emitir</Boton>
      </div>
      {nuevaRazon && <RazonSocialModal clienteId={clienteId} razon={null} onCerrar={() => setNuevaRazon(false)} onGuardada={setRazon} />}
    </Modal>
  )
}
