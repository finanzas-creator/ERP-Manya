import { useMemo, useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useClientes, useEquipos, useMarcas, usePersonas, useServicios } from '../lib/catalogos'
import { ok, supabase } from '../lib/supabase'
import type { Fila } from '../lib/db'
import { Boton, Campo, Input, MensajeError, Modal, Select } from './ui'

type Venta = Fila<'v_venta'>
const pct100 = (x: number | null | undefined) => x == null ? '' : String(Math.round(x * 10000) / 100)

/** Editar una venta (R-84). Monto, IGV y moneda solo sin comprobantes; cliente, marca, servicio y fecha solo sin
 *  comprobantes ni pagos (la base además exige que no tenga costos ni renovaciones). */
export function EditarVenta({ venta: v, onCerrar, onListo }: { venta: Venta; onCerrar: () => void; onListo: (id: string) => void }) {
  const qc = useQueryClient()
  const { data: clientes } = useClientes()
  const { data: marcas } = useMarcas()
  const { data: servicios } = useServicios()
  const { data: equipos } = useEquipos()
  const { data: personas } = usePersonas()
  const facturada = (v.facturado ?? 0) > 0.005
  const conMovimientos = facturada || (v.pagado ?? 0) > 0.005
  const [f, setF] = useState({
    cliente: v.cliente_id ?? '', marca: v.marca_id ?? '', servicio: v.servicio_id ? String(v.servicio_id) : '',
    fecha: v.fecha_contrato ?? '', fin: v.fecha_fin ?? '', modalidad: v.modalidad ?? 'mensual', descripcion: v.descripcion ?? '',
    moneda: v.moneda ?? 'USD', monto: v.monto_neto != null ? String(v.monto_neto) : '', igv: pct100(v.pct_igv),
    equipo: v.equipo_id ? String(v.equipo_id) : '', partner: v.partner_id ? String(v.partner_id) : '', comision: pct100(v.pct_comision),
  })
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const marcasCliente = useMemo(() => marcas?.filter((m) => m.cliente_id === f.cliente) ?? [], [marcas, f.cliente])
  const cambiaContrato = f.cliente !== (v.cliente_id ?? '') || f.marca !== (v.marca_id ?? '')
    || f.servicio !== String(v.servicio_id ?? '') || f.fecha !== (v.fecha_contrato ?? '')
  // lo que ya tiene la venta aparece aunque hoy esté inactivo en el catálogo
  const falta = <T extends { id: unknown }>(xs: T[] | undefined, id: unknown) => id != null && !xs?.some((x) => String(x.id) === String(id))

  const guardar = useMutation({
    mutationFn: async () => {
      if (!(Number(f.monto) >= 0) || f.monto === '') throw new Error('Escribe el monto neto')
      if (!f.servicio || !f.cliente || !f.fecha) throw new Error('Completa cliente, servicio y fecha de contrato')
      return ok(await supabase.rpc('editar_venta', {
        p_venta: v.id!, p_equipo: f.equipo ? Number(f.equipo) : null, p_partner: f.partner ? Number(f.partner) : null,
        p_pct_comision: f.comision === '' ? 0 : Number(f.comision) / 100, p_descripcion: f.descripcion,
        p_fecha_fin: f.fin || null, p_modalidad: f.modalidad as 'mensual' | 'proyecto', p_monto_neto: Number(f.monto),
        p_pct_igv: f.igv === '' ? 0 : Number(f.igv) / 100, p_moneda: f.moneda as 'USD' | 'PEN',
        p_cliente: f.cliente, p_marca: f.marca || null, p_servicio: Number(f.servicio), p_fecha_contrato: f.fecha,
      })) as string
    },
    onSuccess: (id) => { qc.invalidateQueries(); onListo(id) },
  })

  return (
    <Modal titulo={`Editar venta ${v.codigo}`} onCerrar={onCerrar}>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Partner comercial">
          <Select value={f.partner} onChange={set('partner')}>
            <option value="">Seleccionar…</option>
            {falta(personas, v.partner_id) && <option value={String(v.partner_id)}>{v.partner}</option>}
            {personas?.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
          </Select>
        </Campo>
        <Campo label="% comisión" ayuda="Puede ser 0"><Input type="number" step="0.5" value={f.comision} onChange={set('comision')} /></Campo>
        <Campo label="Equipo">
          <Select value={f.equipo} onChange={set('equipo')}>
            <option value="">Seleccionar…</option>
            {falta(equipos, v.equipo_id) && <option value={String(v.equipo_id)}>{v.equipo}</option>}
            {equipos?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
          </Select>
        </Campo>
        <Campo label="Modalidad">
          <Select value={f.modalidad} onChange={set('modalidad')}>
            <option value="mensual">Mensual (se renueva cada ciclo)</option>
            <option value="proyecto">Proyecto (ingreso repartido hasta la entrega)</option>
          </Select>
        </Campo>
        <Campo label={f.modalidad === 'proyecto' ? 'Fecha de entrega' : 'Fin del ciclo'}><Input type="date" value={f.fin} onChange={set('fin')} /></Campo>
        <div className="sm:col-span-2"><Campo label="Detalle del servicio"><Input value={f.descripcion} onChange={set('descripcion')} /></Campo></div>
      </div>

      <h3 className="mt-5 mb-1 text-xs font-semibold tracking-wide text-t3 uppercase">Montos</h3>
      {facturada && <p className="mb-2 text-xs text-t3">La venta ya tiene comprobantes: el monto, el IGV y la moneda no se cambian (R-84).</p>}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <Campo label="Moneda">
          <Select value={f.moneda} onChange={set('moneda')} disabled={facturada}><option>USD</option><option>PEN</option></Select>
        </Campo>
        <Campo label="Monto neto (sin IGV)"><Input type="number" step="0.01" value={f.monto} onChange={set('monto')} disabled={facturada} /></Campo>
        <Campo label="% IGV"><Input type="number" step="1" value={f.igv} onChange={set('igv')} disabled={facturada} /></Campo>
      </div>
      {!facturada && Number(f.monto) !== v.monto_neto && (v.cuotas ?? 0) > 0 &&
        <p className="mt-1 text-xs text-warning">Si cambias el monto, revisa el plan de pagos: si no cuadra, la venta aparece en "plan por revisar".</p>}

      <h3 className="mt-5 mb-1 text-xs font-semibold tracking-wide text-t3 uppercase">Datos del contrato</h3>
      <p className="mb-2 text-xs text-t3">{conMovimientos
        ? 'La venta ya tiene comprobantes o pagos: cliente, marca, servicio y fecha no se cambian. Si están mal, anula primero esos movimientos.'
        : 'Al corregirlos, el sistema anula esta venta y registra la corregida con las mismas cuotas; el sheet cambia la fila (R-84).'}</p>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Cliente">
          <Select value={f.cliente} onChange={(e) => setF({ ...f, cliente: e.target.value, marca: '' })} disabled={conMovimientos}>
            <option value="">Seleccionar…</option>
            {clientes?.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
          </Select>
        </Campo>
        <Campo label="Marca">
          <Select value={f.marca} onChange={set('marca')} disabled={conMovimientos || !marcasCliente.length}>
            <option value="">—</option>
            {marcasCliente.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
          </Select>
        </Campo>
        <Campo label="Servicio">
          <Select value={f.servicio} onChange={set('servicio')} disabled={conMovimientos}>
            <option value="">Seleccionar…</option>
            {falta(servicios, v.servicio_id) && <option value={String(v.servicio_id)}>{v.servicio}</option>}
            {servicios?.map((s) => <option key={s.id} value={s.id}>{s.nombre} — {(s.categoria as unknown as { nombre: string })?.nombre}</option>)}
          </Select>
        </Campo>
        <Campo label="Fecha de contrato"><Input type="date" value={f.fecha} onChange={set('fecha')} disabled={conMovimientos} /></Campo>
      </div>
      {cambiaContrato && <p className="mt-2 rounded-lg bg-warning-bg px-3 py-2 text-xs text-warning">
        Se anulará {v.codigo} y se registrará la venta corregida con un código nuevo.</p>}

      <div className="mt-3"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Guardar cambios</Boton>
      </div>
    </Modal>
  )
}
