import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { ok, supabase } from '../lib/supabase'
import { Boton, MensajeError, Renglon } from './ui'

/** R-86: estado electrónico del comprobante en Nubefact; uno pendiente (sin respuesta) se verifica allá antes de
 *  reintentar, para no emitirlo dos veces. */
export function EstadoNubefact({ comprobanteId, puedeVerificar }: { comprobanteId: string; puedeVerificar: boolean }) {
  const qc = useQueryClient()
  const { data } = useQuery({
    queryKey: ['nubefact', comprobanteId],
    queryFn: async () => ok(await supabase.from('comprobante').select('nubefact_estado, nubefact_enlace, nubefact_sunat, nubefact_error')
      .eq('id', comprobanteId).single()),
  })
  const verificar = useMutation({
    mutationFn: async () => {
      const { data: d, error } = await supabase.functions.invoke('nubefact', { body: { accion: 'verificar', comprobante: comprobanteId } })
      if (error) {
        const r = (error as { context?: Response }).context
        const j = r && typeof r.json === 'function' ? await r.json().catch(() => null) : null
        throw new Error(j?.error ?? 'No se pudo conectar con Nubefact.')
      }
      if (!d?.emitido) throw new Error(`Nubefact no lo emitió: ${d?.error ?? 'sin detalle'}`)
    },
    onSettled: () => qc.invalidateQueries(),
  })
  if (!data?.nubefact_estado) return null
  const estado = data.nubefact_estado === 'emitido'
    ? (data.nubefact_sunat ? 'Emitido · aceptado por SUNAT' : 'Emitido · SUNAT aún no confirma')
    : data.nubefact_estado === 'pendiente' ? 'Pendiente: Nubefact no respondió' : `No emitido: ${data.nubefact_error ?? ''}`
  return (
    <>
      <Renglon label="Nubefact" valor={<span className="text-right">{estado}
        {data.nubefact_enlace && <><br /><a className="text-xs text-accent hover:underline" href={`${data.nubefact_enlace}.pdf`} target="_blank" rel="noopener">Ver en Nubefact</a></>}</span>}
        tono={data.nubefact_estado === 'emitido' ? (data.nubefact_sunat ? 'good' : 'warning') : 'critical'} />
      {data.nubefact_estado === 'pendiente' && puedeVerificar && <div className="flex flex-col gap-1 py-1">
        <Boton onClick={() => verificar.mutate()} disabled={verificar.isPending}>{verificar.isPending ? 'Verificando…' : 'Verificar en Nubefact'}</Boton>
        <MensajeError error={verificar.error} />
      </div>}
    </>
  )
}
