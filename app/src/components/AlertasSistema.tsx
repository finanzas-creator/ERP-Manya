import { useQuery } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { ok, supabase } from '../lib/supabase'

/** R-89: lo que no llegó a su destino (Xero, sheet, Nubefact), arriba de todas las pantallas para Administración y
 *  Tesorería. Se revisa cada minuto y desaparece sola cuando se resuelve. */
export function AlertasSistema() {
  const { data } = useQuery({
    queryKey: ['alertas-sistema'],
    queryFn: async () => ok(await supabase.rpc('alertas_sistema')) as unknown as { tipo: string; titulo: string; detalle: string | null; enlace: string | null }[],
    refetchInterval: 60_000,
  })
  if (!data?.length) return null
  return (
    <div className="mb-4 rounded-lg border border-critical bg-critical-bg px-4 py-3 text-sm" role="alert">
      <div className="font-semibold text-critical">⚠ {data.length === 1 ? 'Hay algo que necesita tu atención' : `Hay ${data.length} cosas que necesitan tu atención`}</div>
      <ul className="mt-1 flex flex-col gap-1">
        {data.map((a, i) => (
          <li key={i} className="text-t1">
            <b>{a.titulo}</b>{a.detalle ? <span className="text-t2"> — {a.detalle}</span> : null}
            {a.enlace && <> · <Link to={a.enlace} className="text-accent hover:underline">Ver</Link></>}
          </li>
        ))}
      </ul>
    </div>
  )
}
