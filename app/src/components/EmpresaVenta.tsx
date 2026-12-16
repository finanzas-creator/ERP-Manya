import { useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useEmpresas } from '../lib/catalogos'
import { ok, supabase } from '../lib/supabase'
import { Boton, Campo, MensajeError, Modal, Select } from './ui'

/** Ventana para elegir la empresa (Templates o Manya Media) de una venta (R-40). */
function ElegirEmpresa({ titulo, explicacion, inicial, onElegir, onCerrar, guardando, error }:
  { titulo: string; explicacion: string; inicial?: number | null; onElegir: (empresa: number) => void; onCerrar: () => void;
    guardando: boolean; error: unknown }) {
  const { data: empresas } = useEmpresas()
  const [empresa, setEmpresa] = useState(inicial ? String(inicial) : '')
  return (
    <Modal titulo={titulo} onCerrar={onCerrar}>
      <p className="mb-3 text-sm text-t2">{explicacion}</p>
      <Campo label="Empresa">
        <Select value={empresa} onChange={(e) => setEmpresa(e.target.value)}>
          <option value="">Seleccionar…</option>
          {empresas?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}
        </Select>
      </Campo>
      <div className="mt-3"><MensajeError error={error} /></div>
      <div className="mt-4 flex justify-end gap-2">
        <Boton onClick={onCerrar}>Cancelar</Boton>
        <Boton variante="primario" disabled={!empresa || guardando} onClick={() => onElegir(Number(empresa))}>Guardar</Boton>
      </div>
    </Modal>
  )
}

/** Renovar una venta (R-51). Hereda la empresa; si la venta original no tenía (ventas antiguas), la pide (R-40). */
export function useRenovarVenta(onHecho?: (nueva: string) => void) {
  const qc = useQueryClient()
  const [pidiendo, setPidiendo] = useState<string | null>(null)
  const m = useMutation({
    mutationFn: async ({ venta, empresa }: { venta: string; empresa?: number }) => {
      if (!empresa) {
        const v = ok(await supabase.from('venta').select('empresa_id').eq('id', venta).single())
        if (v.empresa_id == null) { setPidiendo(venta); return null }
      }
      return ok(await supabase.rpc('renovar_venta', { p_venta: venta, p_empresa: empresa })) as string
    },
    onSuccess: (nueva) => { if (!nueva) return; setPidiendo(null); qc.invalidateQueries(); onHecho?.(nueva) },
  })
  const modal = pidiendo && (
    <ElegirEmpresa titulo="¿De qué empresa es la renovación?" guardando={m.isPending} error={m.error}
      explicacion="La venta original no tiene empresa (es anterior al 16/12/2026). Elige la del ciclo nuevo; la venta original no se toca."
      onElegir={(empresa) => m.mutate({ venta: pidiendo, empresa })} onCerrar={() => { setPidiendo(null); m.reset() }} />
  )
  return { renovar: (venta: string) => m.mutate({ venta }), pendiente: m.isPending, error: pidiendo ? null : m.error, modal }
}

/** Corregir la empresa de una venta: Administrador o Tesorería, sin comprobantes vigentes de la otra empresa (R-40). */
export function CambiarEmpresaVenta({ venta, actual, onCerrar }: { venta: string; actual: number | null; onCerrar: () => void }) {
  const qc = useQueryClient()
  const m = useMutation({
    mutationFn: async (empresa: number) => ok(await supabase.rpc('cambiar_empresa_venta', { p_venta: venta, p_empresa: empresa })),
    onSuccess: () => { qc.invalidateQueries(); onCerrar() },
  })
  return (
    <ElegirEmpresa titulo="Empresa de la venta" inicial={actual} guardando={m.isPending} error={m.error}
      explicacion="Sus comprobantes se emiten por esta empresa. Solo se puede cambiar si la venta no tiene comprobantes vigentes de la otra."
      onElegir={(e) => m.mutate(e)} onCerrar={onCerrar} />
  )
}
