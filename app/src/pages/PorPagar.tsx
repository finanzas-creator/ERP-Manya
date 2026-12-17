import { useMemo, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { ok, supabase } from '../lib/supabase'
import { fecha, hoyISO } from '../lib/formato'
import { useEmpresas } from '../lib/catalogos'
import { useRol } from '../lib/sesion'
import { subirArchivo, verArchivo } from '../lib/archivos'
import { ConstanciaCelda } from '../components/Constancia'
import { MontoDoble, PorMoneda } from '../lib/moneda'
import { Boton, Campo, Card, Estado, Input, MensajeError, Modal, Nota, Panel, Renglon, Select, Tabla, Titulo } from '../components/ui'
import type { Fila } from '../lib/db'
import { BuscarRuc } from '../components/BuscarRuc'

type Doc = Fila<'v_documento_recibido'>
const TIPOS: Record<string, string> = { factura: 'Factura', boleta: 'Boleta', recibo_honorarios: 'Recibo por honorarios', otro: 'Otro' }
const ESTADOS = ['por_aprobar', 'por_pagar', 'pago_parcial', 'vencido', 'pagado', 'anulado']

/** R-77: comprobantes que nos emiten (proveedores, herramientas, honorarios): registro con su archivo, aprobación del
 *  financista, pago con su constancia y bill en Xero. */
export default function PorPagar() {
  const rol = useRol()
  const { data: empresas } = useEmpresas()
  const [empresa, setEmpresa] = useState('')
  const [estado, setEstado] = useState('')
  const [moneda, setMoneda] = useState('')
  const [texto, setTexto] = useState('')
  const [nuevo, setNuevo] = useState(false)
  const [abierto, setAbierto] = useState<string | null>(null)
  const { data } = useQuery({ queryKey: ['por-pagar'], queryFn: async () =>
    ok(await supabase.from('v_documento_recibido').select('*').order('fecha_emision', { ascending: false }).limit(1000)) })
  const t = texto.trim().toLowerCase()
  const filas = data?.filter((d) => (!empresa || String(d.empresa_id) === empresa) && (!moneda || d.moneda === moneda)
    && (estado ? d.estado === estado : d.estado !== 'anulado')
    && (!t || `${d.numero} ${d.proveedor} ${d.ruc} ${d.descripcion}`.toLowerCase().includes(t)))
  const pendientes = filas?.filter((d) => ['por_pagar', 'pago_parcial', 'vencido', 'por_aprobar'].includes(d.estado!))

  return (
    <>
      <Titulo accion={rol !== 'lector' && <Boton variante="primario" onClick={() => setNuevo(true)}>Registrar comprobante</Boton>}>Por pagar</Titulo>
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <Select value={empresa} onChange={(e) => setEmpresa(e.target.value)} aria-label="Empresa">
          <option value="">Las dos empresas</option>
          {empresas?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
        </Select>
        <Select value={estado} onChange={(e) => setEstado(e.target.value)} aria-label="Estado">
          <option value="">Todos menos anulados</option>
          {ESTADOS.map((e) => <option key={e} value={e}>{ETIQUETA[e]}</option>)}
        </Select>
        <Select value={moneda} onChange={(e) => setMoneda(e.target.value)} aria-label="Moneda">
          <option value="">Soles y dólares</option><option value="PEN">Solo en soles</option><option value="USD">Solo en dólares</option>
        </Select>
        <Input placeholder="Buscar número, proveedor o RUC…" value={texto} onChange={(e) => setTexto(e.target.value)} className="min-w-0 flex-1 sm:max-w-xs" />
      </div>
      <Card titulo={`${filas?.length ?? 0} comprobantes recibidos`}>
        <Tabla filas={filas} clave={(d) => d.id!} onFila={(d) => setAbierto(d.id!)} vacio="Aún no hay comprobantes recibidos" columnas={[
          { titulo: 'Comprobante', celda: (d) => <><div className="whitespace-nowrap font-medium">{d.numero}</div><div className="text-xs text-t3">{d.empresa} · {TIPOS[d.tipo!]}</div></> },
          { titulo: 'Proveedor', celda: (d) => <><div>{d.proveedor}</div>{d.ruc && <div className="text-xs text-t3">RUC {d.ruc}</div>}</> },
          { titulo: 'Emisión · vence', celda: (d) => <span className="whitespace-nowrap">{fecha(d.fecha_emision)}{d.fecha_vencimiento ? ` · ${fecha(d.fecha_vencimiento)}` : ''}</span> },
          { titulo: 'Cuenta', celda: (d) => <><div className="whitespace-nowrap">{d.cuenta}</div><div className="text-xs text-t3">{d.cuenta_nombre ?? ''}{d.cambio_cuenta ? ' · cuenta cambiada' : ''}</div></> },
          { titulo: 'Total', derecha: true, celda: (d) => <MontoDoble v={d.total} moneda={d.moneda} /> },
          { titulo: 'Saldo', derecha: true, celda: (d) => <MontoDoble v={d.saldo} moneda={d.moneda} /> },
          { titulo: 'Estado', celda: (d) => <Estado valor={d.estado} /> },
          { titulo: 'Archivo', celda: (d) => <span className="text-xs text-t3">{d.archivo ? 'adjunto' : 'falta'}</span> },
        ]} />
        {!!pendientes?.length && <div className="border-t border-line px-4 py-3"><div className="mb-1 text-xs text-t3">Por pagar, por moneda</div>
          <PorMoneda items={pendientes.map((d) => ({ monto: d.saldo ?? 0, moneda: d.moneda }))} /></div>}
        <Nota>Lo registra tesorería con su archivo; lo aprueba el Administrador (financista) y recién ahí va a Xero como bill. Si se cambia la cuenta que propone el sistema, queda marcado para que el financista lo vea al aprobar. Lo aprobado no se edita: se anula y se registra de nuevo.</Nota>
      </Card>
      {nuevo && <NuevoDocumento onCerrar={() => setNuevo(false)} onCreado={(id) => { setNuevo(false); setAbierto(id) }} />}
      {abierto && <DetalleDocumento id={abierto} onCerrar={() => setAbierto(null)} />}
    </>
  )
}

const ETIQUETA: Record<string, string> = { por_aprobar: 'Por aprobar', por_pagar: 'Por pagar', pago_parcial: 'Pago parcial',
  vencido: 'Vencido', pagado: 'Pagado', anulado: 'Anulado' }

function useCuentasGasto() {
  return useQuery({ queryKey: ['xero-cuentas'], queryFn: async () =>
    ok(await supabase.from('xero_cuenta').select('codigo, nombre, clase, tipo').neq('tipo', 'BANK').neq('clase', 'REVENUE').order('codigo')) })
}

function NuevoDocumento({ onCerrar, onCreado }: { onCerrar: () => void; onCreado: (id: string) => void }) {
  const qc = useQueryClient()
  const { data: empresas } = useEmpresas()
  const { data: cuentas } = useCuentasGasto()
  const { data: proveedores } = useQuery({ queryKey: ['proveedores'], queryFn: async () =>
    ok(await supabase.from('v_proveedor').select('id, nombre, ruc, cuenta_sugerida').order('nombre')) })
  const [f, setF] = useState({ empresa: '', proveedor: '', nombreNuevo: '', rucNuevo: '', tipo: 'factura', numero: '', emision: hoyISO(),
    vence: '', moneda: 'PEN', base: '', igv: '', retencion: '', detraccion: '', descripcion: '', cuenta: '' })
  const [archivo, setArchivo] = useState<File | null>(null)
  // R-77: el detalle impreso (descripción, cantidad, importe); si el documento imprime las líneas con IGV, se registra así
  const [lineas, setLineas] = useState<{ descripcion: string; cantidad: string; importe: string }[]>([])
  const [conIgv, setConIgv] = useState(false)
  const { data: tcMes } = useQuery({ queryKey: ['tc', hoyISO()], queryFn: async () => Number(ok(await supabase.rpc('tc_de', { fecha: hoyISO() })) ?? 0) })
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const prov = proveedores?.find((p) => p.id === f.proveedor)
  const sugerida = prov?.cuenta_sugerida ?? ''
  const base = Number(f.base || 0)
  // IGV y retención son los impresos en el documento: se proponen (18% en factura; 8% de 4ta en un RxH mayor a S/ 1,500)
  const igvSugerido = f.tipo === 'factura' ? Math.round(base * 18) / 100 : 0
  const retSugerida = f.tipo === 'recibo_honorarios' && f.moneda === 'PEN' && base > 1500 ? Math.round(base * 8) / 100 : 0
  const igv = f.igv === '' ? igvSugerido : Number(f.igv)
  const ret = f.retencion === '' ? retSugerida : Number(f.retencion)
  const cuenta = f.cuenta || sugerida
  const total = base + igv - ret
  // Detracción: la impresa en el documento; se propone 12% en una factura de más de S/ 700 (en soles, redondeada al sol)
  const totalSoles = f.moneda === 'USD' ? total * (tcMes || 0) : total
  const detSugerida = f.tipo === 'factura' && igv > 0 && totalSoles > 700
    ? (f.moneda === 'PEN' ? Math.round(total * 0.12) : Math.round(total * 12) / 100) : 0
  const det = f.detraccion === '' ? detSugerida : Number(f.detraccion)
  const sumaLineas = lineas.reduce((a, l) => a + Number(l.importe || 0), 0)
  const esperadoLineas = base + (conIgv ? igv : 0)
  const setLinea = (i: number, k: 'descripcion' | 'cantidad' | 'importe') => (e: { target: { value: string } }) =>
    setLineas(lineas.map((l, j) => j === i ? { ...l, [k]: e.target.value } : l))

  const guardar = useMutation({
    mutationFn: async () => {
      if (!f.empresa || !f.numero.trim() || !(base > 0) || !f.descripcion.trim() || !cuenta) throw new Error('Completa empresa, número, monto, descripción y cuenta')
      const detalle = lineas.filter((l) => l.descripcion.trim() || Number(l.importe) > 0)
      if (detalle.some((l) => !l.descripcion.trim() || !(Number(l.importe) >= 0) || !(Number(l.cantidad || 1) > 0))) throw new Error('Cada línea necesita descripción, cantidad e importe')
      if (detalle.length && Math.abs(sumaLineas - esperadoLineas) > 0.01)
        throw new Error(`Las líneas suman ${sumaLineas.toFixed(2)} y el comprobante dice ${esperadoLineas.toFixed(2)}${conIgv ? ' (con IGV)' : ' (sin IGV)'}`)
      let proveedorId = f.proveedor
      if (proveedorId === '__nuevo') {
        if (!f.nombreNuevo.trim()) throw new Error('Escribe el nombre del proveedor')
        proveedorId = ok(await supabase.from('proveedor').insert({ nombre: f.nombreNuevo.trim(), ruc: f.rucNuevo.trim() || null }).select('id').single()).id
      }
      if (!proveedorId) throw new Error('Elige el proveedor')
      const ruta = archivo ? await subirArchivo('recibidos', `${f.empresa}/${proveedorId}`, archivo) : null
      const d = ok(await supabase.from('documento_recibido').insert({
        empresa_id: Number(f.empresa), proveedor_id: proveedorId, tipo: f.tipo as 'factura', serie_numero: f.numero.trim().toUpperCase(),
        fecha_emision: f.emision, fecha_vencimiento: f.vence || null, moneda: f.moneda as 'PEN', base, igv, retencion: ret,
        detraccion: det, precios_con_igv: detalle.length > 0 && conIgv,
        descripcion: f.descripcion.trim(), cuenta, cuenta_sugerida: sugerida || null, archivo: ruta,
      }).select('id').single())
      if (detalle.length) ok(await supabase.from('documento_recibido_linea').insert(detalle.map((l, i) => ({
        documento_id: d.id, orden: i + 1, descripcion: l.descripcion.trim(), cantidad: Number(l.cantidad || 1), importe: Number(l.importe) }))))
      return d.id
    },
    onSuccess: (id) => { qc.invalidateQueries(); onCreado(id) },
  })

  return (
    <Modal titulo="Registrar comprobante recibido" onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 p-4 sm:grid-cols-2">
        <Campo label="Empresa que lo recibe"><Select value={f.empresa} onChange={set('empresa')}>
          <option value="">Seleccionar…</option>{empresas?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}</Select></Campo>
        <Campo label="Proveedor"><Select value={f.proveedor} onChange={set('proveedor')}>
          <option value="">Seleccionar…</option><option value="__nuevo">+ Proveedor nuevo</option>
          {proveedores?.map((p) => <option key={p.id} value={p.id!}>{p.nombre}{p.ruc ? ` · ${p.ruc}` : ''}</option>)}</Select></Campo>
        {/* con el RUC: si ya es proveedor se elige; si no, SUNAT da el nombre y se crea al registrar */}
        <div className="sm:col-span-2"><BuscarRuc textoNuevo="Usar como proveedor nuevo"
          existentes={(proveedores ?? []).map((p) => ({ id: p.id!, ruc: p.ruc, nombre: p.nombre }))}
          onExistente={(id) => setF((x) => ({ ...x, proveedor: id }))}
          onNuevo={(d) => setF((x) => ({ ...x, proveedor: '__nuevo', nombreNuevo: d.nombre, rucNuevo: d.ruc }))} /></div>
        {f.proveedor === '__nuevo' && <>
          <Campo label="Nombre o razón social"><Input value={f.nombreNuevo} onChange={set('nombreNuevo')} /></Campo>
          <Campo label="RUC o DNI"><Input value={f.rucNuevo} onChange={set('rucNuevo')} /></Campo></>}
        <Campo label="Tipo"><Select value={f.tipo} onChange={set('tipo')}>
          {Object.entries(TIPOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Campo>
        <Campo label="Serie y número" ayuda="Tal como está impreso (p. ej. F001-123)"><Input value={f.numero} onChange={set('numero')} /></Campo>
        <Campo label="Emisión"><Input type="date" value={f.emision} onChange={set('emision')} /></Campo>
        <Campo label="Vence"><Input type="date" value={f.vence} onChange={set('vence')} /></Campo>
        <Campo label="Moneda"><Select value={f.moneda} onChange={set('moneda')}><option value="PEN">Soles</option><option value="USD">Dólares</option></Select></Campo>
        <Campo label="Importe sin IGV"><Input type="number" step="0.01" value={f.base} onChange={set('base')} /></Campo>
        <Campo label="IGV" ayuda="El impreso en el documento"><Input type="number" step="0.01" placeholder={String(igvSugerido)} value={f.igv} onChange={set('igv')} /></Campo>
        {f.tipo === 'recibo_honorarios' && <Campo label="Retención 4ta categoría" ayuda="La impresa en el recibo">
          <Input type="number" step="0.01" placeholder={String(retSugerida)} value={f.retencion} onChange={set('retencion')} /></Campo>}
        {f.tipo === 'factura' && <Campo label="Detracción" ayuda="La impresa en el documento (0 si no tiene)">
          <Input type="number" step="0.0001" placeholder={String(detSugerida)} value={f.detraccion} onChange={set('detraccion')} /></Campo>}
        <div className="sm:col-span-2"><Campo label="Descripción" ayuda="Un resumen; el detalle va en las líneas"><Input value={f.descripcion} onChange={set('descripcion')} /></Campo></div>
        <div className="sm:col-span-2 rounded-lg border border-line p-3">
          <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
            <span className="text-sm font-medium">Detalle del comprobante</span>
            <label className="flex items-center gap-2 text-xs text-t2"><input type="checkbox" checked={conIgv} onChange={(e) => setConIgv(e.target.checked)} />
              Las líneas están impresas con IGV incluido</label>
          </div>
          {lineas.map((l, i) => (
            <div key={i} className="mb-2 grid grid-cols-[1fr_5rem_7rem] gap-2">
              <Input placeholder="Descripción, como está impresa" value={l.descripcion} onChange={setLinea(i, 'descripcion')} />
              <Input type="number" step="0.01" placeholder="Cant." value={l.cantidad} onChange={setLinea(i, 'cantidad')} />
              <Input type="number" step="0.01" placeholder="Importe" value={l.importe} onChange={setLinea(i, 'importe')} />
            </div>))}
          <div className="flex flex-wrap items-center justify-between gap-2">
            <Boton onClick={() => setLineas([...lineas, { descripcion: '', cantidad: '1', importe: '' }])}>+ Agregar línea</Boton>
            {!!lineas.length && <span className={`text-xs ${Math.abs(sumaLineas - esperadoLineas) > 0.01 ? 'text-critical' : 'text-t3'}`}>
              Suman {sumaLineas.toFixed(2)} · deben sumar {esperadoLineas.toFixed(2)} {conIgv ? '(con IGV)' : '(sin IGV)'}</span>}
          </div>
          {!lineas.length && <p className="mt-2 text-xs text-t3">Sin líneas, va a Xero como una sola línea con la descripción.</p>}
        </div>
        <div className="sm:col-span-2"><Campo label="Cuenta contable (Xero)" ayuda={sugerida ? `Sugerida: ${sugerida} (la última aprobada de este proveedor). Si la cambias, el financista lo verá al aprobar.` : 'Elige la cuenta del gasto'}>
          <Select value={cuenta} onChange={set('cuenta')}><option value="">Seleccionar…</option>
            {cuentas?.map((c) => <option key={c.codigo} value={c.codigo}>{c.codigo} · {c.nombre}</option>)}</Select></Campo></div>
        <div className="sm:col-span-2"><Campo label="Archivo del comprobante (PDF o imagen)" ayuda="Obligatorio para aprobarlo">
          <input type="file" accept="application/pdf,image/*" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></Campo></div>
        <div className="sm:col-span-2 rounded-lg bg-s2 px-3 py-2 text-sm">Total a pagar: <b>{f.moneda === 'USD' ? 'US$' : 'S/'} {total.toFixed(2)}</b>
          <span className="text-t3"> = {base.toFixed(2)} + IGV {igv.toFixed(2)}{ret ? ` − retención ${ret.toFixed(2)}` : ''}</span>
          {det > 0 && <div className="text-xs text-t3">Al proveedor {(total - det).toFixed(2)} · detracción a su cuenta del BN {det.toFixed(f.moneda === 'USD' ? 4 : 2)}</div>}</div>
      </div>
      <div className="border-t border-line p-4"><MensajeError error={guardar.error} />
        <div className="mt-2 flex justify-end gap-2"><Boton onClick={onCerrar}>Cancelar</Boton>
          <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>{guardar.isPending ? 'Guardando…' : 'Registrar'}</Boton></div></div>
    </Modal>
  )
}

function DetalleDocumento({ id, onCerrar }: { id: string; onCerrar: () => void }) {
  const qc = useQueryClient()
  const rol = useRol()
  const [accion, setAccion] = useState<'pago' | 'anular' | null>(null)
  const [anularPago, setAnularPago] = useState<string | null>(null)
  const d = useQuery({ queryKey: ['por-pagar', id], queryFn: async () => ok(await supabase.from('v_documento_recibido').select('*').eq('id', id).single()) }).data
  const pagos = useQuery({ queryKey: ['por-pagar-pagos', id], queryFn: async () => ok(await supabase.from('v_pago_recibido').select('*').eq('documento_id', id).order('fecha')) })
  const lineas = useQuery({ queryKey: ['por-pagar-lineas', id], queryFn: async () =>
    ok(await supabase.from('documento_recibido_linea').select('orden, descripcion, cantidad, importe').eq('documento_id', id).order('orden')) })
  const xero = useQuery({ queryKey: ['por-pagar-xero', id], queryFn: async () =>
    ok(await supabase.from('xero_documento').select('estado, xero_numero, xero_estado, ultimo_error, adjunto_ruta').eq('documento_recibido_id', id).maybeSingle()) })
  const aprobar = useMutation({ mutationFn: async () => ok(await supabase.rpc('aprobar_documento_recibido', { p_id: id })), onSuccess: () => qc.invalidateQueries() })
  const subir = useMutation({
    mutationFn: async (archivo: File) => {
      const ruta = await subirArchivo('recibidos', `${d!.empresa_id}/${d!.proveedor_id}`, archivo)
      ok(await supabase.from('documento_recibido').update({ archivo: ruta }).eq('id', id))
    },
    onSuccess: () => qc.invalidateQueries() })
  if (!d) return <Panel titulo="Cargando…" onCerrar={onCerrar}><div /></Panel>
  const m = d.moneda === 'USD' ? 'US$' : 'S/'
  const vivo = d.estado !== 'anulado' && rol !== 'lector'   // R-80: el Lector no registra ni anula
  return (
    <Panel ancho subtitulo={`${TIPOS[d.tipo!]} · ${d.empresa}`} titulo={d.numero ?? ''} onCerrar={onCerrar}>
      <Estado valor={d.estado} />
      <div className="mt-3">
        <Renglon label="Proveedor" valor={<>{d.proveedor}{d.ruc ? ` · ${d.ruc}` : ''}</>} />
        <Renglon label="Emisión · vence" valor={`${fecha(d.fecha_emision)}${d.fecha_vencimiento ? ` · ${fecha(d.fecha_vencimiento)}` : ''}`} />
        <Renglon label="Descripción" valor={d.descripcion} />
        <Renglon label="Cuenta" valor={<>{d.cuenta} · {d.cuenta_nombre ?? ''}</>} tono={d.cambio_cuenta ? 'critical' : undefined} />
        {d.cambio_cuenta && <p className="text-xs text-critical">El sistema sugería {d.cuenta_sugerida}; se registró con otra cuenta. Revísalo antes de aprobar.</p>}
        <Renglon label="Importe sin IGV" valor={`${m} ${Number(d.base).toFixed(2)}`} />
        <Renglon label="IGV" valor={`${m} ${Number(d.igv).toFixed(2)}`} />
        {Number(d.retencion) > 0 && <Renglon label="Retención 4ta categoría" valor={`− ${m} ${Number(d.retencion).toFixed(2)}`} />}
        <Renglon label="Total a pagar" valor={<MontoDoble v={d.total} moneda={d.moneda} />} total />
        {Number(d.detraccion) > 0 && <>
          <Renglon label="Al proveedor" valor={`${m} ${Number(d.neto_proveedor).toFixed(2)} · falta ${Number(d.falta_proveedor).toFixed(2)}`} />
          <Renglon label="Detracción (a su cuenta del BN)" valor={`${m} ${Number(d.detraccion).toFixed(d.moneda === 'USD' ? 4 : 2)} · falta ${Number(d.falta_detraccion).toFixed(d.moneda === 'USD' ? 4 : 2)}`}
            tono={Number(d.falta_detraccion) > 0.01 && Number(d.falta_proveedor) <= 0.01 ? 'critical' : undefined} />
          {/* R-77: lo pagado de más al proveedor cubre la detracción: la deposita él (autodetracción) */}
          {Number(d.detraccion_por_proveedor) > 0.01 && <p className="text-xs text-warning">
            Se le pagó al proveedor {m} {Number(d.detraccion_por_proveedor).toFixed(2)} de la detracción: él debe hacer la <b>autodetracción</b> (depositarla en su cuenta del BN). Pídele la constancia.
          </p>}</>}
        <Renglon label="Pagado" valor={`${m} ${Number(d.pagado).toFixed(2)}`} />
        <Renglon label="Saldo" valor={<MontoDoble v={d.saldo} moneda={d.moneda} />} total />
        <Renglon label="Xero" valor={xero.data ? (xero.data.estado === 'enviado' ? `${xero.data.xero_numero} · ${xero.data.xero_estado === 'DRAFT' ? 'borrador' : 'aprobado'}${xero.data.adjunto_ruta ? ' · con archivo' : ''}`
          : xero.data.estado === 'error' ? `error: ${xero.data.ultimo_error}` : 'pendiente') : d.aprobado_en ? 'empresa no conectada a Xero' : 'se envía al aprobar'} />
      </div>
      <div className="mt-4 flex flex-wrap gap-2">
        {d.archivo && <Boton onClick={() => verArchivo('recibidos', d.archivo!)}>Ver archivo</Boton>}
        {vivo && <label className="cursor-pointer rounded-lg border border-line px-3 py-1.5 text-sm hover:bg-s2">{d.archivo ? 'Reemplazar archivo' : 'Subir archivo'}
          <input type="file" accept="application/pdf,image/*" className="hidden" onChange={(e) => e.target.files?.[0] && subir.mutate(e.target.files[0])} /></label>}
        {d.estado === 'por_aprobar' && rol === 'admin' && <Boton variante="primario" disabled={aprobar.isPending}
          onClick={() => { if (!d.cambio_cuenta || window.confirm(`La cuenta ${d.cuenta} no es la sugerida (${d.cuenta_sugerida}). ¿Apruebas el cambio?`)) aprobar.mutate() }}>Aprobar</Boton>}
        {vivo && d.estado !== 'por_aprobar' && Number(d.saldo) > 0.01 && <Boton onClick={() => setAccion('pago')}>Registrar pago</Boton>}
        {vivo && <Boton onClick={() => setAccion('anular')}>Anular</Boton>}
      </div>
      <MensajeError error={aprobar.error ?? subir.error} />
      {!!lineas.data?.length && <>
        <h3 className="mt-6 mb-2 text-xs font-medium tracking-wide text-t3 uppercase">Detalle {d.precios_con_igv ? '(importes con IGV)' : '(importes sin IGV)'}</h3>
        <Tabla compacta filas={lineas.data} clave={(l) => String(l.orden)} columnas={[
          { titulo: 'Descripción', celda: (l) => l.descripcion },
          { titulo: 'Cant.', derecha: true, celda: (l) => Number(l.cantidad) },
          { titulo: 'Importe', derecha: true, celda: (l) => `${m} ${Number(l.importe).toFixed(2)}` },
        ]} /></>}
      <h3 className="mt-6 mb-2 text-xs font-medium tracking-wide text-t3 uppercase">Pagos</h3>
      <Tabla compacta filas={pagos.data} clave={(p) => p.id!} vacio="Sin pagos" columnas={[
        { titulo: 'Fecha', celda: (p) => <span className={p.anulado ? 'line-through' : ''}>{fecha(p.fecha)}</span> },
        { titulo: 'Cuenta', celda: (p) => <>{p.cuenta}{p.es_detraccion && <div className="text-xs text-t3">detracción</div>}</> },
        { titulo: 'Monto', derecha: true, celda: (p) => <MontoDoble v={p.monto} moneda={p.moneda_cuenta} /> },
        { titulo: 'Constancia', celda: (p) => <ConstanciaCelda ruta={p.constancia} prefijo={`pagos-proveedor/${id}`} puedeSubir={!p.anulado}
            guardar={async (ruta) => ok(await supabase.rpc('adjuntar_constancia_pago_recibido', { p_pago: p.id!, p_ruta: ruta }))} /> },
        { titulo: '', celda: (p) => !p.anulado && (rol === 'admin' || rol === 'tesoreria')
            && <Boton variante="fantasma" onClick={() => setAnularPago(p.id!)}>Anular</Boton> },
      ]} />
      {accion === 'pago' && <PagoProveedor doc={d} onCerrar={() => setAccion(null)} />}
      {accion === 'anular' && <AnularDocumento id={id} onCerrar={() => setAccion(null)} />}
      {anularPago && <AnularDocumento id={id} pago={anularPago} onCerrar={() => setAnularPago(null)} />}
    </Panel>
  )
}

function PagoProveedor({ doc, onCerrar }: { doc: Doc; onCerrar: () => void }) {
  const qc = useQueryClient()
  const { data: cuentas } = useQuery({ queryKey: ['cuentas-banco'], queryFn: async () =>
    ok(await supabase.from('cuenta_bancaria').select('id, nombre, moneda, empresa_id, es_detraccion').eq('activo', true).order('nombre')) })
  const { data: tcMes } = useQuery({ queryKey: ['tc', hoyISO()], queryFn: async () => Number(ok(await supabase.rpc('tc_de', { fecha: hoyISO() })) ?? 0) })
  const [f, setF] = useState({ fecha: hoyISO(), cuenta: '', monto: '', tc: '', operacion: '' })
  const [esDetraccion, setEsDetraccion] = useState(false)
  const [constancia, setConstancia] = useState<File | null>(null)
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const propias = useMemo(() => cuentas?.filter((c) => (c.empresa_id === doc.empresa_id || c.empresa_id === null) && !c.es_detraccion), [cuentas, doc.empresa_id])
  const cuenta = cuentas?.find((c) => String(c.id) === f.cuenta)
  const otraMoneda = cuenta && cuenta.moneda !== doc.moneda
  const guardar = useMutation({
    mutationFn: async () => {
      if (!cuenta || !(Number(f.monto) > 0)) throw new Error('Elige la cuenta y el monto')
      const tc = otraMoneda ? Number(f.tc || tcMes || 0) : 1
      if (!(tc > 0)) throw new Error('Indica el tipo de cambio')
      const ruta = constancia ? await subirArchivo('constancias', `pagos-proveedor/${doc.id}`, constancia) : null
      ok(await supabase.from('pago_recibido').insert({ documento_id: doc.id!, fecha: f.fecha, cuenta_id: cuenta.id, monto: Number(f.monto),
        tc, numero_operacion: f.operacion || null, constancia: ruta, es_detraccion: esDetraccion }))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo={`Pagar ${doc.numero}`} onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 p-4 sm:grid-cols-2">
        <Campo label="Fecha"><Input type="date" value={f.fecha} onChange={set('fecha')} /></Campo>
        <Campo label="Cuenta de donde sale"><Select value={f.cuenta} onChange={set('cuenta')}><option value="">Seleccionar…</option>
          {(propias ?? []).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}</Select></Campo>
        {Number(doc.detraccion) > 0 && <div className="sm:col-span-2"><label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={esDetraccion} onChange={(e) => setEsDetraccion(e.target.checked)} />
          Es el depósito de la detracción (a la cuenta del Banco de la Nación del proveedor)</label></div>}
        <Campo label={`Monto${cuenta ? ` en ${cuenta.moneda === 'USD' ? 'dólares' : 'soles'}` : ''}`} ayuda={Number(doc.detraccion) > 0
          ? `Falta ${esDetraccion ? 'de la detracción' : 'al proveedor'}: ${doc.moneda === 'USD' ? 'US$' : 'S/'} ${Number(esDetraccion ? doc.falta_detraccion : doc.falta_proveedor).toFixed(2)}`
          : `Saldo: ${doc.moneda === 'USD' ? 'US$' : 'S/'} ${Number(doc.saldo).toFixed(2)}`}>
          <Input type="number" step="0.01" value={f.monto} onChange={set('monto')} /></Campo>
        {otraMoneda && <Campo label="Tipo de cambio" ayuda="Soles por dólar"><Input type="number" step="0.0001" placeholder={String(tcMes ?? '')} value={f.tc} onChange={set('tc')} /></Campo>}
        <Campo label="N° de operación"><Input value={f.operacion} onChange={set('operacion')} /></Campo>
        <div className="sm:col-span-2"><Campo label="Constancia de pago"><input type="file" accept="application/pdf,image/*" onChange={(e) => setConstancia(e.target.files?.[0] ?? null)} /></Campo></div>
      </div>
      <div className="border-t border-line p-4"><MensajeError error={guardar.error} />
        <div className="mt-2 flex justify-end gap-2"><Boton onClick={onCerrar}>Cancelar</Boton>
          <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Registrar pago</Boton></div></div>
    </Modal>
  )
}

function AnularDocumento({ id, pago, onCerrar }: { id: string; pago?: string; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [motivo, setMotivo] = useState('')
  const [confirmacion, setConfirmacion] = useState('')   // R-88: escribir ANULAR
  const anular = useMutation({
    mutationFn: async () => {
      if (!motivo.trim()) throw new Error('Escribe el motivo')
      if (confirmacion.trim().toUpperCase() !== 'ANULAR') throw new Error('Para confirmar, escribe ANULAR')
      const datos = { anulado_en: new Date().toISOString(), anulado_motivo: motivo.trim() }
      // R-81: nada se borra; un pago anulado también se elimina en Xero (R-78)
      ok(pago ? await supabase.from('pago_recibido').update(datos).eq('id', pago)
              : await supabase.from('documento_recibido').update(datos).eq('id', id))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo={pago ? 'Anular pago' : 'Anular comprobante recibido'} onCerrar={onCerrar}>
      <div className="p-4"><Campo label="Motivo"><Input value={motivo} onChange={(e) => setMotivo(e.target.value)} /></Campo>
        <p className="mt-2 text-xs text-t3">{pago ? 'Nada se borra: el pago queda anulado con su motivo y, si ya estaba en Xero, allí se elimina.'
          : 'Nada se borra: queda anulado con su motivo y, si ya estaba en Xero, allí se anula. Si tiene pagos, primero se anulan los pagos.'}</p>
        <div className="mt-3"><Campo label="Para confirmar, escribe ANULAR"><Input value={confirmacion} onChange={(e) => setConfirmacion(e.target.value)} autoComplete="off" /></Campo></div></div>
      <div className="border-t border-line p-4"><MensajeError error={anular.error} />
        <div className="mt-2 flex justify-end gap-2"><Boton onClick={onCerrar}>Cancelar</Boton>
          <Boton variante="peligro" disabled={anular.isPending || !motivo.trim() || confirmacion.trim().toUpperCase() !== 'ANULAR'} onClick={() => anular.mutate()}>Anular</Boton></div></div>
    </Modal>
  )
}
