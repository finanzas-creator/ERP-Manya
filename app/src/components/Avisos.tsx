import { useEffect, useState } from 'react'

/** R-87/R-88: avisos que no bloquean. El primer clic en Guardar los muestra; el segundo guarda igual.
 *  Si cambia algún dato, se vuelven a revisar. */
export function useAvisos(dependencias: unknown[]) {
  const [avisos, setAvisos] = useState<string[] | null>(null)
  useEffect(() => { setAvisos(null) }, dependencias) // eslint-disable-line react-hooks/exhaustive-deps
  return {
    avisos,
    /** Devuelve true si hay avisos nuevos que mostrar (y entonces no se guarda todavía). */
    detener: (lista: string[] | null | undefined) => {
      if (avisos) return false                 // ya los vio: guarda igual
      if (lista?.length) { setAvisos(lista); return true }
      return false
    },
    texto: (normal: string) => avisos ? 'Guardar de todas formas' : normal,
  }
}

export function ListaAvisos({ avisos }: { avisos: string[] | null }) {
  if (!avisos?.length) return null
  return (
    <div className="mt-3 rounded-lg bg-warning-bg px-3 py-2 text-xs text-warning" role="alert">
      <div className="mb-1 font-semibold">Revisa antes de guardar:</div>
      <ul className="flex flex-col gap-1">{avisos.map((a) => <li key={a}>⚠ {a}</li>)}</ul>
    </div>
  )
}
