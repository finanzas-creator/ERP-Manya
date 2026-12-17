import { useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { ok, supabase } from '../lib/supabase'
import { Boton, Campo, Input, MensajeError, Modal } from './ui'

export type TablaAnulable = 'venta' | 'cuota' | 'comprobante' | 'pago' | 'planilla' | 'herramienta_gasto' | 'comision_pago' | 'costo_directo' | 'gestion_cobranza' | 'razon_social'

const EFECTO: Record<TablaAnulable, string> = {
  venta: 'La venta deja de contar en todos los cálculos y su fila sale del sheet.',
  cuota: 'La cuota sale del plan de pagos.',
  comprobante: 'Sus cuotas vuelven a quedar por facturar. Si está en Xero, se anula allá (antes se eliminan sus pagos) y el sheet se actualiza. Si se emitió por Nubefact, la baja ante SUNAT se hace aparte, en el panel de Nubefact.',
  pago: 'El monto vuelve al saldo pendiente. Si el cobro ya está en Xero, se elimina allá, y sale del sheet.',
  planilla: 'Deja de contar en la planilla y en la rentabilidad del mes.',
  herramienta_gasto: 'Deja de contar en los gastos y en la rentabilidad del mes.',
  comision_pago: 'Deja de contar como comisión pagada y en la rentabilidad del mes.',
  costo_directo: 'Deja de restarse de la venta y de la rentabilidad.',
  gestion_cobranza: 'Sale del historial de cobranza del cliente.',
  razon_social: 'Deja de ofrecerse para nuevos comprobantes; los ya emitidos a ella la conservan.',
}

/** Anular cualquier registro con motivo; queda en la bitácora (R-81). */
export function AnularModal({ tabla, id, titulo, onCerrar, onListo }:
  { tabla: TablaAnulable; id: string; titulo: string; onCerrar: () => void; onListo?: () => void }) {
  const qc = useQueryClient()
  const [motivo, setMotivo] = useState('')
  // R-88: lo que tiene efecto fuera del sistema (Xero, sheet, SUNAT) pide escribir ANULAR
  const pideConfirmar = tabla === 'venta' || tabla === 'comprobante' || tabla === 'pago'
  const [confirmacion, setConfirmacion] = useState('')
  const confirmado = !pideConfirmar || confirmacion.trim().toUpperCase() === 'ANULAR'
  const m = useMutation({
    mutationFn: async () => ok(await supabase.rpc('anular', { p_tabla: tabla, p_id: id, p_motivo: motivo })),
    onSuccess: () => { qc.invalidateQueries(); onCerrar(); onListo?.() },
  })
  return (
    <Modal titulo={titulo} onCerrar={onCerrar}>
      <p className="mb-3 text-sm text-t2">{EFECTO[tabla]} Queda registrado en la bitácora con su motivo.</p>
      <Campo label="Motivo"><Input value={motivo} onChange={(e) => setMotivo(e.target.value)} autoFocus /></Campo>
      {pideConfirmar && <div className="mt-3"><Campo label='Para confirmar, escribe ANULAR'>
        <Input value={confirmacion} onChange={(e) => setConfirmacion(e.target.value)} autoComplete="off" /></Campo></div>}
      <div className="mt-3"><MensajeError error={m.error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="peligro" disabled={!motivo.trim() || !confirmado || m.isPending} onClick={() => m.mutate()}>Anular</Boton>
      </div>
    </Modal>
  )
}
