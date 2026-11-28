import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { ok, supabase } from '../lib/supabase'
import { dinero, fecha, usd } from '../lib/formato'
import { Boton, Campo, Card, Estado, Input, Kpi, MensajeError, Modal, Select, Tabla, Titulo } from '../components/ui'
import { Icono } from '../components/iconos'
import { HistorialGestion } from '../components/GestionCobranza'
import { useOrigenSheet } from '../lib/origen'
import { AnularModal } from '../components/Anular'
import type { Fila } from '../lib/db'

type RazonSocial = Fila<'razon_social'>

/** Ficha del cliente: deuda, servicios y ventas, con sus razones sociales de facturación (R-24) y marcas. */
export default function ClienteDetalle() {
  const { id } = useParams()
  const navigate = useNavigate()
  const [editar, setEditar] = useState(false)
  const [nuevaMarca, setNuevaMarca] = useState(false)
  const [razon, setRazon] = useState<RazonSocial | 'nueva' | null>(null)
  const { puedeAgregar, puedeEditar } = useOrigenSheet()   // R-71
  const editable = puedeEditar('cliente', 'razon_social') || puedeEditar('cliente', 'no_domiciliado')
  const cliente = useQuery({
    queryKey: ['cliente', id],
    queryFn: async () => ok(await supabase.from('v_cliente').select('*').eq('id', id!).single()),
  })
  const cartera = useQuery({
    queryKey: ['cobranza-cliente', id],
    queryFn: async () => ok(await supabase.from('v_cobranza').select('id, venta_id, serie_numero, servicio, marca, vencimiento, dias_atraso, tramo, saldo, moneda')
      .eq('cliente_id', id!).order('vencimiento')),
  })
  const servicios = useQuery({
    queryKey: ['renovacion-cliente', id],
    queryFn: async () => ok(await supabase.from('v_renovacion').select('*').eq('cliente_id', id!).order('vence')),
  })
  const ventas = useQuery({
    queryKey: ['ventas-cliente', id],
    queryFn: async () => ok(await supabase.from('v_venta').select('id, fecha_contrato, marca, servicio, naturaleza, moneda, monto_neto, saldo, estado_cobro')
      .eq('cliente_id', id!).order('fecha_contrato', { ascending: false }).limit(60)),
  })
  const c = cliente.data
  const razones = useQuery({
    queryKey: ['razones-sociales', id],
    queryFn: async () => ok(await supabase.from('razon_social').select('*').eq('cliente_id', id!).is('anulado_en', null).order('nombre')),
  })

  return (
    <>
      <div className="mb-1"><Link to="/clientes" className="text-sm text-t2 hover:text-t1">← Clientes</Link></div>
      <Titulo accion={<div className="flex gap-2">
        {editable && <Boton onClick={() => setEditar(true)}>Editar datos</Boton>}
        {puedeAgregar('venta') && <Link to={`/ventas/nueva?cliente=${id}`}><Boton variante="primario"><Icono nombre="mas" />Nueva venta</Boton></Link>}
      </div>}>{c?.razon_social ?? 'Cliente'}</Titulo>
      <div className="mb-4 flex flex-wrap items-center gap-x-4 gap-y-1 text-sm text-t2">
        <span>RUC {c?.ruc ?? '—'}</span>
        {c?.no_domiciliado && <span className="rounded-full bg-info-bg px-2 py-0.5 text-xs text-accent">No domiciliado · sin IGV</span>}
        <span>Marcas: {c?.marcas ?? '—'}</span>
        <button onClick={() => setNuevaMarca(true)} className="text-accent hover:underline">+ marca</button>
      </div>

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Kpi label="Por cobrar" valor={usd(c?.por_cobrar_usd)} detalle="facturado sin pagar" />
        <Kpi label="Vencido" valor={usd(c?.vencido_usd)} tono={(c?.vencido_usd ?? 0) > 0 ? 'critical' : undefined} />
        <Kpi label="Ventas 12 meses" valor={usd(c?.ventas_12m_usd)} detalle="sin pauta" />
        <Kpi label="Servicios activos" valor={c?.servicios_activos ?? 0} detalle={`última venta ${fecha(c?.ultima_venta)}`} />
      </div>

      <div className="mt-4 grid gap-4 lg:grid-cols-2">
        <Card titulo="Comprobantes por cobrar">
          <Tabla filas={cartera.data} clave={(q) => q.id!} onFila={(q) => navigate(`/ventas/${q.venta_id}`)} vacio="No debe nada" columnas={[
            { titulo: 'Comprobante', celda: (q) => <><div className="whitespace-nowrap">{q.serie_numero ?? 'Comanda'}</div><div className="text-xs text-t3">{q.marca} · {q.servicio}</div></> },
            { titulo: 'Vence', celda: (q) => <span className="whitespace-nowrap">{fecha(q.vencimiento)}</span> },
            { titulo: 'Saldo', derecha: true, celda: (q) => dinero(q.saldo, q.moneda) },
            { titulo: '', celda: (q) => <Estado valor={q.tramo} /> },
          ]} />
        </Card>
        <Card titulo="Servicios mensuales activos">
          <Tabla filas={servicios.data} clave={(s) => s.servicio_contratado_id!} onFila={(s) => navigate(`/ventas/${s.ultima_venta_id}`)} vacio="Sin servicios mensuales activos" columnas={[
            { titulo: 'Servicio', celda: (s) => <><div>{s.servicio}</div><div className="text-xs text-t3">{s.marca}</div></> },
            { titulo: 'Monto', derecha: true, celda: (s) => dinero(s.monto_neto, s.moneda) },
            { titulo: 'Vence', celda: (s) => <span className="whitespace-nowrap">{fecha(s.vence)}</span> },
            { titulo: 'Estado', celda: (s) => <Estado valor={s.estado} /> },
          ]} />
        </Card>
      </div>

      <Card titulo="Razones sociales de facturación" className="mt-4"
        accion={<button onClick={() => setRazon('nueva')} className="text-sm text-accent hover:underline">+ razón social</button>}>
        <Tabla filas={razones.data} clave={(r) => r.id} onFila={(r) => setRazon(r)} vacio="Sin razones sociales: agrega la primera para facturarle" columnas={[
          { titulo: 'Documento', celda: (r) => <span className="whitespace-nowrap">{DOCUMENTO[r.tipo_documento]} {r.numero ?? ''}</span> },
          { titulo: 'Nombre legal', celda: (r) => r.nombre },
          { titulo: 'Dirección fiscal', celda: (r) => <span className="text-t2">{r.direccion_fiscal ?? '—'}</span> },
          { titulo: 'Correo para comprobantes', celda: (r) => <span className="text-t2">{r.correo_facturacion ?? '—'}</span> },
        ]} />
      </Card>

      {c && ((c.por_cobrar_usd ?? 0) > 0) && <div className="mt-4"><HistorialGestion clienteId={id!} cliente={c.razon_social ?? ''} /></div>}

      <Card titulo="Ventas" className="mt-4">
        <Tabla filas={ventas.data} clave={(v) => v.id!} onFila={(v) => navigate(`/ventas/${v.id}`)} vacio="Sin ventas" columnas={[
          { titulo: 'Fecha', celda: (v) => <span className="whitespace-nowrap">{fecha(v.fecha_contrato)}</span> },
          { titulo: 'Servicio', celda: (v) => <><div>{v.servicio}</div><div className="text-xs text-t3">{v.marca}{v.naturaleza === 'terceros' ? ' · terceros' : ''}</div></> },
          { titulo: 'Monto neto', derecha: true, celda: (v) => dinero(v.monto_neto, v.moneda) },
          { titulo: 'Saldo', derecha: true, celda: (v) => dinero(v.saldo, v.moneda) },
          { titulo: 'Cobro', celda: (v) => <Estado valor={v.estado_cobro} /> },
        ]} />
      </Card>

      {editar && c && <EditarCliente id={id!} inicial={{ razon_social: c.razon_social ?? '', no_domiciliado: !!c.no_domiciliado }} onCerrar={() => setEditar(false)} />}
      {razon && <RazonSocialModal clienteId={id!} razon={razon === 'nueva' ? null : razon} onCerrar={() => setRazon(null)} />}
      {nuevaMarca && <NuevaMarca clienteId={id!} onCerrar={() => setNuevaMarca(false)} />}
    </>
  )
}

function EditarCliente({ id, inicial, onCerrar }:
  { id: string; inicial: { razon_social: string; no_domiciliado: boolean }; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [f, setF] = useState(inicial)
  const { puedeEditar } = useOrigenSheet()   // R-71: el nombre y si es no domiciliado vienen del sheet
  const guardar = useMutation({
    mutationFn: async () => {
      if (!f.razon_social.trim()) throw new Error('El nombre del cliente no puede quedar vacío')
      ok(await supabase.from('cliente').update({ razon_social: f.razon_social.trim(), no_domiciliado: f.no_domiciliado }).eq('id', id))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo="Datos del cliente" onCerrar={onCerrar}>
      <div className="flex flex-col gap-3">
        <Campo label="Nombre del cliente"><Input value={f.razon_social} disabled={!puedeEditar('cliente', 'razon_social')} onChange={(e) => setF({ ...f, razon_social: e.target.value })} autoFocus /></Campo>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={f.no_domiciliado} disabled={!puedeEditar('cliente', 'no_domiciliado')} onChange={(e) => setF({ ...f, no_domiciliado: e.target.checked })} />
          No domiciliado (exportación: sus ventas nuevas van sin IGV, R-12)
        </label>
      </div>
      <div className="mt-3"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Guardar</Boton>
      </div>
    </Modal>
  )
}

const DOCUMENTO: Record<RazonSocial['tipo_documento'], string> = {
  RUC: 'RUC', DNI: 'DNI', CE: 'Carné de extranjería', PASAPORTE: 'Pasaporte', SIN_DOCUMENTO: 'Sin documento',
}

/** R-24: una razón social a la que se le factura al cliente; se consulta en SUNAT y se anula, no se borra. */
function RazonSocialModal({ clienteId, razon, onCerrar }: { clienteId: string; razon: RazonSocial | null; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [anular, setAnular] = useState(false)
  const [f, setF] = useState({
    tipo_documento: razon?.tipo_documento ?? 'RUC', numero: razon?.numero ?? '', nombre: razon?.nombre ?? '',
    direccion_fiscal: razon?.direccion_fiscal ?? '', correo_facturacion: razon?.correo_facturacion ?? '',
  })
  const sinDocumento = f.tipo_documento === 'SIN_DOCUMENTO'
  const sunat = useMutation({
    mutationFn: async () => ok(await supabase.rpc('consultar_ruc', { p_ruc: f.numero.trim() })) as unknown as
      { nombre: string; estado: string; condicion: string; direccion: string },
  })
  const guardar = useMutation({
    mutationFn: async () => {
      if (!f.nombre.trim()) throw new Error('Escribe el nombre legal')
      const datos = { tipo_documento: f.tipo_documento, numero: sinDocumento ? null : f.numero.trim() || null, nombre: f.nombre.trim(),
        direccion_fiscal: f.direccion_fiscal.trim() || null, correo_facturacion: f.correo_facturacion.trim() || null }
      if (razon) ok(await supabase.from('razon_social').update(datos).eq('id', razon.id))
      else ok(await supabase.from('razon_social').insert({ ...datos, cliente_id: clienteId }))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  if (anular && razon) return <AnularModal tabla="razon_social" id={razon.id} titulo={`Anular ${razon.nombre}`} onCerrar={onCerrar} />
  return (
    <Modal titulo={razon ? 'Razón social' : 'Nueva razón social'} onCerrar={onCerrar}>
      <div className="flex flex-col gap-3">
        <Campo label="Tipo de documento">
          <Select value={f.tipo_documento} onChange={(e) => { setF({ ...f, tipo_documento: e.target.value as RazonSocial['tipo_documento'] }); sunat.reset() }}>
            {(Object.keys(DOCUMENTO) as RazonSocial['tipo_documento'][]).map((t) => <option key={t} value={t}>{DOCUMENTO[t]}{t === 'SIN_DOCUMENTO' ? ' (no domiciliado)' : ''}</option>)}
          </Select>
        </Campo>
        {!sinDocumento && <Campo label="N° de documento">
          <div className="flex gap-2">
            <Input className="flex-1" value={f.numero} onChange={(e) => { setF({ ...f, numero: e.target.value }); sunat.reset() }} inputMode="numeric" autoFocus={!razon} />
            {f.tipo_documento === 'RUC' && <Boton onClick={() => sunat.mutate()} disabled={sunat.isPending || f.numero.trim().length !== 11}>{sunat.isPending ? 'Buscando…' : 'Buscar en SUNAT'}</Boton>}
          </div>
        </Campo>}
        {sunat.data && <div className="rounded-lg bg-s2 px-3 py-2 text-sm">
          <div className="font-medium">{sunat.data.nombre}</div>
          <div className={`text-xs ${sunat.data.estado === 'ACTIVO' && sunat.data.condicion === 'HABIDO' ? 'text-good' : 'text-critical'}`}>{sunat.data.estado} · {sunat.data.condicion}</div>
          {sunat.data.direccion && <div className="text-xs text-t3">{sunat.data.direccion}</div>}
          <button className="mt-1 text-xs text-accent hover:underline"
            onClick={() => setF({ ...f, nombre: sunat.data!.nombre, direccion_fiscal: sunat.data!.direccion?.trim() || f.direccion_fiscal })}>Usar estos datos</button>
        </div>}
        <MensajeError error={sunat.error} />
        <Campo label="Nombre legal"><Input value={f.nombre} onChange={(e) => setF({ ...f, nombre: e.target.value })} /></Campo>
        <Campo label="Dirección fiscal"><Input value={f.direccion_fiscal} onChange={(e) => setF({ ...f, direccion_fiscal: e.target.value })} /></Campo>
        <Campo label="Correo para enviar comprobantes"><Input type="email" value={f.correo_facturacion} onChange={(e) => setF({ ...f, correo_facturacion: e.target.value })} /></Campo>
      </div>
      <div className="mt-3"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-between gap-2">
        <span>{razon && <Boton variante="peligro" onClick={() => setAnular(true)}>Anular</Boton>}</span>
        <span className="flex gap-2">
          <Boton onClick={onCerrar}>Cancelar</Boton>
          <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Guardar</Boton>
        </span>
      </div>
    </Modal>
  )
}

function NuevaMarca({ clienteId, onCerrar }: { clienteId: string; onCerrar: () => void }) {
  const qc = useQueryClient()
  const [nombre, setNombre] = useState('')
  const guardar = useMutation({
    mutationFn: async () => {
      if (!nombre.trim()) throw new Error('Escribe el nombre de la marca')
      ok(await supabase.from('marca').insert({ cliente_id: clienteId, nombre: nombre.trim() }))
    },
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <Modal titulo="Agregar marca" onCerrar={onCerrar}>
      <Campo label="Nombre de la marca"><Input value={nombre} onChange={(e) => setNombre(e.target.value)} autoFocus /></Campo>
      <div className="mt-3"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Guardar</Boton>
      </div>
    </Modal>
  )
}
