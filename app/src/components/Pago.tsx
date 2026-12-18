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
  const [tcRef, setTcRef] = useState(0)
  const [deposito, setDeposito] = useState('')          // lo que llegó al banco, en la moneda de la cuenta
  const [aplicado, setAplicado] = useState(objetivo.saldo.toFixed(2))   // lo que se aplica a este documento, en su moneda
  const [operacion, setOperacion] = useState('')
  const [constancia, setConstancia] = useState<File | null>(null)
  const cuenta = cuentas?.find((c) => c.id === cuentaId)
  // R-39: primero las cuentas de la empresa que emitió el comprobante
  const propia = (c: { empresa_id: number | null }) => !objetivo.empresaId || !c.empresa_id || c.empresa_id === objetivo.empresaId
  const otraEmpresa = !!cuenta && !propia(cuenta)
  const cambio = !!cuenta && cuenta.moneda !== objetivo.moneda   // p. ej. depósito en soles a una factura en dólares

  // TC de referencia del mes (R-06), para sugerir y comparar
  useEffect(() => {
    if (!cambio) return
    supabase.rpc('tc_de', { fecha }).then((r) => setTcRef(Number(r.data) || 0))
  }, [cambio, fecha])

  // Otras facturas pendientes del mismo cliente (y la misma moneda) que este depósito también paga, en su moneda
  const otras = useQuery({
    queryKey: ['facturas-pendientes', clienteId, objetivo.moneda], enabled: objetivo.tipo === 'comprobante' && !!clienteId,
    queryFn: async () => ok(await supabase.from('v_comprobante').select('id, serie_numero, fecha_emision, saldo, moneda, empresa_id')
      .eq('cliente_id', clienteId!).eq('moneda', objetivo.moneda as 'USD').eq('pagado_100', false).gt('saldo', 0.01)
      .neq('id', objetivo.id).order('fecha_emision')),
  })
  const [extra, setExtra] = useState<Record<string, string>>({})
  const totalAplicado = Number(aplicado || 0) + Object.values(extra).reduce((t, v) => t + Number(v || 0), 0)

  // Sin cambio de moneda, el depósito es la suma de lo aplicado. Con cambio, se escribe lo que llegó al banco
  // (sugerido con el TC de referencia) y el TC del depósito sale de dividir (R-30).
  const [depositoTocado, setDepositoTocado] = useState(false)
  useEffect(() => {
    if (!cambio || depositoTocado || !tcRef) return
    setDeposito((cuenta!.moneda === 'PEN' ? totalAplicado * tcRef : totalAplicado / tcRef).toFixed(2))
  }, [cambio, tcRef, totalAplicado, depositoTocado]) // eslint-disable-line react-hooks/exhaustive-deps
  const dep = cambio ? Number(deposito || 0) : totalAplicado
  // TC = soles por dólar (R-06)
  const tc = !cambio ? 1 : cuenta!.moneda === 'PEN' ? (totalAplicado > 0 ? dep / totalAplicado : 0) : (dep > 0 ? totalAplicado / dep : 0)
  const difTc = cambio && tcRef > 0 && tc > 0 ? Math.abs(tc / tcRef - 1) : 0
  /** Lo aplicado a un documento, expresado en la moneda de la cuenta (lo que se registra como pago). */
  const enCuenta = (v: number) => (!cambio ? v : cuenta!.moneda === 'PEN' ? v * tc : v / tc)

  const marcar = (c: { id: string | null; saldo: number | null }, si: boolean) => setExtra((e) => {
    const n = { ...e }; if (si) n[c.id!] = (c.saldo ?? 0).toFixed(2); else delete n[c.id!]; return n })

  const av = useAvisos([fecha, cuentaId, deposito, aplicado, operacion, JSON.stringify(extra)])   // R-88
  const guardar = useMutation({
    mutationFn: async () => {
      if (!cuenta) throw new Error('Elige la cuenta')
      const lineas = [{ tipo: objetivo.tipo, id: objetivo.id, v: Number(aplicado), nombre: null as string | null },
        ...Object.entries(extra).map(([id, v]) => ({ tipo: 'comprobante' as const, id, v: Number(v),
          nombre: otras.data?.find((x) => x.id === id)?.serie_numero ?? 'otra factura' }))]
      for (const l of lineas) if (!(l.v > 0)) throw new Error(`Escribe cuánto se aplica a ${l.nombre ?? 'este documento'}`)
      if (cambio && !(dep > 0)) throw new Error('Escribe cuánto llegó al banco')
      // en la moneda de la cuenta; la última línea se ajusta para que la suma sea exactamente el depósito
      const montos = lineas.map((l) => Math.round(enCuenta(l.v) * 100) / 100)
      if (cambio) montos[montos.length - 1] = Math.round((dep - montos.slice(0, -1).reduce((a, b) => a + b, 0)) * 100) / 100
      const tcPago = cuenta.moneda === 'USD' && objetivo.moneda === 'USD' ? 1 : Number(tc.toFixed(6))
      // R-88: avisos de cada documento antes de registrar nada
      const avisos: string[] = []
      for (const [k, l] of lineas.entries()) {
        const r = ok(await supabase.rpc('avisos_cobro', { p_tipo: l.tipo, p_id: l.id, p_fecha: fecha, p_monto: montos[k],
          p_cuenta: cuenta.id, p_tc: tcPago, p_operacion: operacion })) as string[]
        avisos.push(...r.map((a) => (l.nombre ? `${l.nombre}: ${a}` : a)))
      }
      if (difTc > 0.03) avisos.push(`El tipo de cambio del depósito (${tc.toFixed(4)}) es distinto del de referencia del mes (${tcRef.toFixed(3)}): revisa los montos.`)
      if (av.detener(avisos)) return 'avisos'
      // R-43: la constancia del depósito (va a cada factura en Xero, R-78)
      const ruta = constancia ? await subirArchivo('constancias', `cobros/${objetivo.id}`, constancia) : null
      for (const [k, l] of lineas.entries()) {
        if (l.tipo === 'cuota') {
          ok(await supabase.from('pago').insert({ cuota_id: l.id, fecha, cuenta_id: cuenta.id, monto: montos[k], tc: tcPago,
            numero_operacion: operacion.trim() || null, constancia: ruta }))
        } else {
          ok(await supabase.rpc('registrar_pago_comprobante', {
            p_comprobante: l.id, p_fecha: fecha, p_cuenta: cuenta.id, p_monto: montos[k], p_tc: tcPago,
            p_numero_operacion: operacion.trim() || null, p_constancia: ruta }))
        }
      }
    },
    onSuccess: (r) => { if (r === 'avisos') return; qc.invalidateQueries(); onCerrar() },
  })

  const mon = objetivo.moneda
  return (
    <Modal titulo="Registrar cobro" onCerrar={onCerrar}>
      <div className="mb-3 text-sm text-t2">{objetivo.descripcion} · saldo <b className="num text-t1">{dinero(objetivo.saldo, mon)}</b></div>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Campo label="Fecha de pago"><Input type="date" value={fecha} onChange={(e) => setFecha(e.target.value)} /></Campo>
        <Campo label="N° de operación (banco)"><Input value={operacion} onChange={(e) => setOperacion(e.target.value)} /></Campo>
        <Campo label="Cuenta donde llegó" ayuda={otraEmpresa
            ? <span className="text-warning">Es una cuenta de la otra empresa: se registra, pero queda para regularizar entre empresas (R-39).</span>
            : cuenta?.es_detraccion ? 'Cuenta de detracciones (R-31)' : undefined}>
          <Select value={cuentaId} onChange={(e) => { setCuentaId(Number(e.target.value)); setDepositoTocado(false) }}>
            <option value="">Seleccionar…</option>
            <optgroup label={objetivo.empresaId ? 'Cuentas de la empresa emisora' : 'Cuentas'}>
              {cuentas?.filter((c) => c.recibe_cobros && propia(c)).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
            </optgroup>
            {objetivo.empresaId && <optgroup label="Cuentas de la otra empresa">
              {cuentas?.filter((c) => c.recibe_cobros && !propia(c)).map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
            </optgroup>}
          </Select>
        </Campo>
        <Campo label={`Se aplica a ${objetivo.tipo === 'comprobante' ? 'esta factura' : 'esta cuota'} (${mon})`}>
          <Input type="number" step="0.01" value={aplicado} onChange={(e) => setAplicado(e.target.value)} />
        </Campo>
        {cambio && <>
          <Campo label={`Llegó al banco (${cuenta!.moneda})`} ayuda="Lo que dice el estado de cuenta, por todo el depósito">
            <Input type="number" step="0.01" value={deposito} onChange={(e) => { setDeposito(e.target.value); setDepositoTocado(true) }} />
          </Campo>
          <Campo label="Tipo de cambio del depósito" ayuda={`Se calcula solo · referencia del mes: ${tcRef ? tcRef.toFixed(3) : '…'}`}>
            <div className={`num rounded-lg border border-line bg-s2 px-3 py-2 text-sm ${difTc > 0.03 ? 'text-warning' : ''}`}>{tc > 0 ? tc.toFixed(4) : '—'}</div>
          </Campo>
        </>}
        <div className="sm:col-span-2"><Campo label="Constancia del depósito" ayuda="Opcional; se puede subir después. Se adjunta a la factura en Xero.">
          <input type="file" accept="application/pdf,image/*" onChange={(e) => setConstancia(e.target.files?.[0] ?? null)} /></Campo></div>
      </div>
      {objetivo.tipo === 'comprobante' && <p className="mt-3 text-xs text-t3">Lo aplicado se reparte entre los servicios de la factura según su saldo (R-32).</p>}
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
                  {si && <span className="flex items-center gap-1 text-xs text-t3">se aplica ({mon})
                    <Input type="number" step="0.01" className="w-28 py-1" aria-label={`Se aplica a ${c.serie_numero}`}
                      value={extra[c.id!]} onChange={(e) => setExtra({ ...extra, [c.id!]: e.target.value })} /></span>}
                </div>
              )
            })}
          </div>
        </div>
      )}
      {(Object.keys(extra).length > 0 || cambio) && cuenta && (
        <p className="mt-3 text-sm">Se aplica en total <b className="num">{dinero(totalAplicado, mon)}</b>
          {cambio && <> · llegó al banco <b className="num">{dinero(dep, cuenta.moneda)}</b></>}
          {Object.keys(extra).length > 0 && <span className="text-xs text-t3"> · un cobro por factura, con el mismo N° de operación</span>}</p>
      )}
      <ListaAvisos avisos={av.avisos} />
      <div className="mt-4"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>{av.texto('Registrar cobro')}</Boton>
      </div>
    </Modal>
  )
}
