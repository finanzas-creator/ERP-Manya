import { useEffect, useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useCuentas } from '../lib/catalogos'
import { ok, supabase } from '../lib/supabase'
import { subirArchivo } from '../lib/archivos'
import { dinero, fecha as verFecha, hoyISO } from '../lib/formato'
import { Boton, Campo, Input, MensajeError, Modal, Select } from './ui'
import { ListaAvisos, useAvisos } from './Avisos'

type Objetivo =
  | { tipo: 'cuota'; id: string; saldo: number; moneda: string; descripcion: string; empresaId?: number | null }
  | { tipo: 'comprobante'; id: string; saldo: number; moneda: string; descripcion: string; empresaId?: number | null }

/** Registrar un pago a una cuota (R-30) o a un comprobante completo (R-32). Con `clienteId`, el mismo depósito puede
 *  pagar también otras facturas pendientes del cliente: se registra un cobro por factura con el mismo N° de operación
 *  y la misma constancia (R-43, R-78). */
export function PagoModal({ objetivo, onCerrar, clienteId }: { objetivo: Objetivo; onCerrar: () => void; clienteId?: string | null }) {
  const qc = useQueryClient()
  const { data: cuentas } = useCuentas()
  const [fecha, setFecha] = useState(hoyISO())
  const [cuentaId, setCuentaId] = useState<number | ''>('')
  const [tc, setTc] = useState(1)
  const [monto, setMonto] = useState('')
  const [operacion, setOperacion] = useState('')
  const [constancia, setConstancia] = useState<File | null>(null)
  const cuenta = cuentas?.find((c) => c.id === cuentaId)
  // R-39: primero las cuentas de la empresa que emitió el comprobante
  const propia = (c: { empresa_id: number | null }) => !objetivo.empresaId || !c.empresa_id || c.empresa_id === objetivo.empresaId
  const otraEmpresa = !!cuenta && !propia(cuenta)

  // TC del mes (R-06) cuando la cuenta está en otra moneda que la venta
  useEffect(() => {
    if (!cuenta || cuenta.moneda === objetivo.moneda) { setTc(1); return }
    supabase.rpc('tc_de', { fecha }).then((r) => setTc(Number(r.data) || 1))
  }, [cuenta, fecha, objetivo.moneda])

  // Sugerir el saldo expresado en la moneda de la cuenta
  useEffect(() => {
    if (!cuenta) return
    const enCuenta = cuenta.moneda === objetivo.moneda ? objetivo.saldo
      : cuenta.moneda === 'PEN' ? objetivo.saldo * tc : objetivo.saldo / tc
    setMonto(enCuenta.toFixed(2))
  }, [cuenta, tc, objetivo.saldo, objetivo.moneda])

  // Otras facturas pendientes del mismo cliente que este depósito también paga (monto en la moneda de la cuenta)
  const otras = useQuery({
    queryKey: ['facturas-pendientes', clienteId], enabled: objetivo.tipo === 'comprobante' && !!clienteId,
    queryFn: async () => ok(await supabase.from('v_comprobante').select('id, serie_numero, fecha_emision, saldo, moneda, empresa_id')
      .eq('cliente_id', clienteId!).eq('pagado_100', false).gt('saldo', 0.01).neq('id', objetivo.id).order('fecha_emision')),
  })
  const [extra, setExtra] = useState<Record<string, string>>({})
  const enCuenta = (saldo: number, moneda: string) => !cuenta || cuenta.moneda === moneda ? saldo
    : cuenta.moneda === 'PEN' ? saldo * tc : saldo / tc
  const marcar = (c: { id: string | null; saldo: number | null; moneda: string | null }, si: boolean) => setExtra((e) => {
    const n = { ...e }; if (si) n[c.id!] = enCuenta(c.saldo ?? 0, c.moneda ?? 'USD').toFixed(2); else delete n[c.id!]; return n })
  const totalDeposito = Number(monto || 0) + Object.values(extra).reduce((t, v) => t + Number(v || 0), 0)

  const av = useAvisos([fecha, cuentaId, tc, monto, operacion, JSON.stringify(extra)])   // R-88
  const guardar = useMutation({
    mutationFn: async () => {
      const m = Number(monto)
      if (!cuenta || !(m > 0)) throw new Error('Completa cuenta y monto')
      const tcPago = cuenta.moneda === 'USD' ? 1 : tc
      const extras = Object.entries(extra).map(([id, v]) => ({ id, m: Number(v), c: otras.data?.find((x) => x.id === id) }))
      for (const x of extras) if (!(x.m > 0)) throw new Error(`Escribe el monto que paga ${x.c?.serie_numero ?? 'cada factura'}`)
      // R-88: avisos de cada factura antes de registrar nada
      const avisos: string[] = []
      for (const [tipo, id, mm, nombre] of [[objetivo.tipo, objetivo.id, m, null], ...extras.map((x) => ['comprobante', x.id, x.m, x.c?.serie_numero])] as const) {
        const r = ok(await supabase.rpc('avisos_cobro', { p_tipo: tipo, p_id: id, p_fecha: fecha, p_monto: mm,
          p_cuenta: cuenta.id, p_tc: tc, p_operacion: operacion })) as string[]
        avisos.push(...r.map((a) => (nombre ? `${nombre}: ${a}` : a)))
      }
      if (av.detener(avisos)) return 'avisos'
      // R-43: la constancia del depósito (va a la factura en Xero, R-78)
      const ruta = constancia ? await subirArchivo('constancias', `cobros/${objetivo.id}`, constancia) : null
      if (objetivo.tipo === 'cuota') {
        ok(await supabase.from('pago').insert({ cuota_id: objetivo.id, fecha, cuenta_id: cuenta.id, monto: m, tc: tcPago,
          numero_operacion: operacion.trim() || null, constancia: ruta }))
      } else {
        ok(await supabase.rpc('registrar_pago_comprobante', {
          p_comprobante: objetivo.id, p_fecha: fecha, p_cuenta: cuenta.id, p_monto: m, p_tc: tcPago, p_numero_operacion: operacion.trim() || null,
          p_constancia: ruta }))
      }
      for (const x of extras) {
        ok(await supabase.rpc('registrar_pago_comprobante', {
          p_comprobante: x.id, p_fecha: fecha, p_cuenta: cuenta.id, p_monto: x.m, p_tc: tcPago, p_numero_operacion: operacion.trim() || null,
          p_constancia: ruta }))
      }
    },
    onSuccess: (r) => { if (r === 'avisos') return; qc.invalidateQueries(); onCerrar() },
  })

  return (
    <Modal titulo="Registrar pago" onCerrar={onCerrar}>
      <div className="mb-3 text-sm text-t2">{objetivo.descripcion} · saldo <b className="num text-t1">{dinero(objetivo.saldo, objetivo.moneda)}</b></div>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Fecha de pago"><Input type="date" value={fecha} onChange={(e) => setFecha(e.target.value)} /></Campo>
        <Campo label="N° de operación (banco)"><Input value={operacion} onChange={(e) => setOperacion(e.target.value)} /></Campo>
        <Campo label="Cuenta" ayuda={otraEmpresa
            ? <span className="text-warning">Es una cuenta de la otra empresa: se registra, pero queda para regularizar entre empresas (R-39).</span>
            : cuenta?.es_detraccion ? 'Cuenta de detracciones (R-31)' : undefined}>
          <Select value={cuentaId} onChange={(e) => setCuentaId(Number(e.target.value))}>
            <option value="">Seleccionar…</option>
            <optgroup label={objetivo.empresaId ? 'Cuentas de la empresa emisora' : 'Cuentas'}>
              {cuentas?.filter((c) => c.recibe_cobros && propia(c)).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
            </optgroup>
            {objetivo.empresaId && <optgroup label="Cuentas de la otra empresa">
              {cuentas?.filter((c) => c.recibe_cobros && !propia(c)).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
            </optgroup>}
          </Select>
        </Campo>
        <Campo label={`Monto recibido${cuenta ? ` (${cuenta.moneda})` : ''}`}>
          <Input type="number" step="0.01" value={monto} onChange={(e) => setMonto(e.target.value)} />
        </Campo>
        {cuenta?.moneda === 'PEN' && (
          <Campo label="Tipo de cambio"><Input type="number" step="0.001" value={tc} onChange={(e) => setTc(Number(e.target.value))} /></Campo>
        )}
        <div className="sm:col-span-2"><Campo label="Constancia del depósito" ayuda="Opcional; se puede subir después. Se adjunta a la factura en Xero.">
          <input type="file" accept="application/pdf,image/*" onChange={(e) => setConstancia(e.target.files?.[0] ?? null)} /></Campo></div>
      </div>
      {objetivo.tipo === 'comprobante' && <p className="mt-3 text-xs text-t3">El monto se reparte entre los servicios de la factura según su saldo (R-32).</p>}
      {(otras.data?.length ?? 0) > 0 && (
        <div className="mt-4">
          <div className="text-xs font-medium text-t2">¿Este mismo depósito paga otras facturas del cliente?</div>
          <div className="mt-1 max-h-48 overflow-y-auto rounded-lg border border-line">
            {otras.data!.map((c) => {
              const si = extra[c.id!] !== undefined
              return (
                <div key={c.id} className="flex flex-wrap items-center gap-2 border-b border-line px-3 py-2 text-sm last:border-0">
                  <label className="flex flex-1 items-center gap-2">
                    <input type="checkbox" checked={si} onChange={(e) => marcar(c, e.target.checked)} />
                    <span><span className="font-medium">{c.serie_numero ?? 'Comanda'}</span>
                      <span className="block text-xs text-t3">{verFecha(c.fecha_emision)} · saldo {dinero(c.saldo, c.moneda)}</span></span>
                  </label>
                  {si && <Input type="number" step="0.01" className="w-32 py-1" aria-label={`Monto que paga ${c.serie_numero}`}
                    value={extra[c.id!]} onChange={(e) => setExtra({ ...extra, [c.id!]: e.target.value })} />}
                </div>
              )
            })}
          </div>
          {Object.keys(extra).length > 0 && <p className="mt-2 text-sm">Total del depósito: <b className="num">{dinero(totalDeposito, cuenta?.moneda ?? objetivo.moneda)}</b>
            <span className="text-xs text-t3"> · se registra un cobro por factura, con el mismo N° de operación</span></p>}
        </div>
      )}
      <ListaAvisos avisos={av.avisos} />
      <div className="mt-4"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>{av.texto('Registrar pago')}</Boton>
      </div>
    </Modal>
  )
}
