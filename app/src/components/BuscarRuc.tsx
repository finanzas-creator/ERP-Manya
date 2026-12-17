import { useEffect, useState } from 'react'
import { useMutation } from '@tanstack/react-query'
import { ok, supabase } from '../lib/supabase'
import { Boton, Input, MensajeError } from './ui'

export type DatosSunat = { ruc: string; nombre: string; direccion: string; estado: string; condicion: string }

/** Buscar por RUC: con los 11 dígitos, si ya está registrado lo elige; si no, consulta SUNAT y ofrece agregarlo.
 *  El mismo control para la razón social al emitir (R-24) y el proveedor al registrar lo que nos emiten (R-77). */
export function BuscarRuc({ existentes, onExistente, onNuevo, textoNuevo = 'Agregar y usar' }: {
  existentes: { id: string; ruc: string | null; nombre: string | null }[]
  onExistente: (id: string) => void
  onNuevo: (d: DatosSunat) => void | Promise<void>
  textoNuevo?: string
}) {
  const [ruc, setRuc] = useState('')
  const limpio = ruc.replace(/\D/g, '')
  const completo = /^\d{11}$/.test(limpio)
  const ya = completo ? existentes.find((e) => e.ruc?.replace(/\D/g, '') === limpio) : undefined
  const sunat = useMutation({
    mutationFn: async () => {
      const d = ok(await supabase.rpc('consultar_ruc', { p_ruc: limpio })) as unknown as
        { nombre: string; estado: string; condicion: string; direccion: string }
      return { ruc: limpio, nombre: d.nombre, direccion: d.direccion?.trim() ?? '', estado: d.estado, condicion: d.condicion }
    },
  })
  const agregar = useMutation({ mutationFn: async (d: DatosSunat) => { await onNuevo(d); setRuc(''); sunat.reset() } })

  useEffect(() => {
    sunat.reset()
    if (!completo) return
    if (ya) onExistente(ya.id)           // ya registrado: se elige solo
    else sunat.mutate()                  // nuevo: se consulta SUNAT
  }, [limpio]) // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <div className="flex flex-col gap-1.5">
      <Input inputMode="numeric" placeholder="Buscar por RUC (11 dígitos)" value={ruc} onChange={(e) => setRuc(e.target.value)}
        aria-label="Buscar por RUC" />
      {ya && <div className="text-xs text-good">Ya registrado: {ya.nombre} — elegido</div>}
      {sunat.isPending && <div className="text-xs text-t3">Consultando SUNAT…</div>}
      {sunat.data && <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-s2 px-3 py-2 text-sm">
        <div className="min-w-0">
          <div className="font-medium">{sunat.data.nombre}</div>
          <div className={`text-xs ${sunat.data.estado === 'ACTIVO' && sunat.data.condicion === 'HABIDO' ? 'text-good' : 'text-critical'}`}>
            {sunat.data.estado} · {sunat.data.condicion}</div>
          {sunat.data.direccion && <div className="text-xs text-t3">{sunat.data.direccion}</div>}
          {/* R-88: un RUC que no está ACTIVO y HABIDO no sustenta crédito fiscal */}
          {!(sunat.data.estado === 'ACTIVO' && sunat.data.condicion === 'HABIDO') && <div className="mt-1 text-xs text-critical">
            ⚠ SUNAT no lo reporta ACTIVO y HABIDO: revisa antes de usarlo (sus facturas podrían no dar crédito fiscal).</div>}
        </div>
        <Boton variante="primario" disabled={agregar.isPending} onClick={() => agregar.mutate(sunat.data!)}>{textoNuevo}</Boton>
      </div>}
      <MensajeError error={sunat.error ?? agregar.error} />
    </div>
  )
}
