import { useEffect, useRef, useState } from 'react'
import { useQuery } from '@tanstack/react-query'
import { useNavigate } from 'react-router-dom'
import { ok, supabase } from '../lib/supabase'
import { Icono } from './iconos'

type Alerta = { tipo: string; titulo: string; detalle: string | null; enlace: string | null }

/** Tareas del calendario (comisiones por aprobar, registrar cobros antes del cierre) frente a fallas de envío. */
const esTarea = (a: Alerta) => a.tipo.startsWith('comisiones')

/** R-89, R-91: notificaciones para Administración y Tesorería: una campana con el número de pendientes y su lista.
 *  Se revisa cada minuto y cada aviso desaparece solo cuando se resuelve. */
export function Notificaciones({ alinear = 'izquierda' }: { alinear?: 'izquierda' | 'derecha' }) {
  const navigate = useNavigate()
  const [abierto, setAbierto] = useState(false)
  const caja = useRef<HTMLDivElement>(null)
  const { data } = useQuery({
    queryKey: ['alertas-sistema'],
    queryFn: async () => ok(await supabase.rpc('alertas_sistema')) as unknown as Alerta[],
    refetchInterval: 60_000,
  })
  useEffect(() => {
    if (!abierto) return
    const fuera = (e: MouseEvent) => { if (!caja.current?.contains(e.target as Node)) setAbierto(false) }
    const tecla = (e: KeyboardEvent) => { if (e.key === 'Escape') setAbierto(false) }
    document.addEventListener('mousedown', fuera)
    document.addEventListener('keydown', tecla)
    return () => { document.removeEventListener('mousedown', fuera); document.removeEventListener('keydown', tecla) }
  }, [abierto])
  const lista = data ?? []
  const fallas = lista.filter((a) => !esTarea(a)).length
  return (
    <div ref={caja} className="relative">
      <button onClick={() => setAbierto(!abierto)} aria-label={`Notificaciones: ${lista.length}`} aria-expanded={abierto}
        className="relative grid size-9 place-items-center rounded-lg text-t2 hover:bg-s2">
        <Icono nombre="campana" className="size-5" />
        {lista.length > 0 && (
          <span className={`absolute -top-0.5 -right-0.5 grid min-w-5 place-items-center rounded-full px-1 text-[11px] leading-5 font-semibold text-white ${fallas ? 'bg-critical' : 'bg-accent'}`}>
            {lista.length}
          </span>
        )}
      </button>
      {abierto && (
        <div className={`absolute top-full z-50 mt-2 w-[min(22rem,calc(100vw-2rem))] rounded-xl border border-line bg-s1 shadow-lg ${alinear === 'derecha' ? 'right-0' : 'left-0'}`}>
          <div className="border-b border-line px-4 py-3 text-sm font-semibold">Notificaciones</div>
          {lista.length === 0 ? (
            <div className="px-4 py-6 text-center text-sm text-t3">Todo al día</div>
          ) : (
            <ul className="max-h-[60vh] overflow-y-auto">
              {lista.map((a, i) => (
                <li key={i}>
                  <button className="flex w-full gap-3 border-b border-line px-4 py-3 text-left last:border-b-0 hover:bg-s2"
                    onClick={() => { setAbierto(false); if (a.enlace) navigate(a.enlace) }}>
                    <span className={`mt-1.5 size-2 shrink-0 rounded-full ${esTarea(a) ? 'bg-accent' : 'bg-critical'}`} aria-hidden />
                    <span className="min-w-0">
                      <span className="block text-sm font-medium text-t1">{a.titulo}</span>
                      {a.detalle && <span className="block text-xs text-t2">{a.detalle}</span>}
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  )
}
