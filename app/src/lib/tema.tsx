import { useState } from 'react'

// Tema de la app: claro por defecto; cada persona puede elegir oscuro (se recuerda en su navegador).
export type Tema = 'light' | 'dark'

export function temaGuardado(): Tema {
  try { return localStorage.getItem('tema') === 'dark' ? 'dark' : 'light' } catch { return 'light' }
}

export function aplicarTema(t: Tema) {
  document.documentElement.dataset.theme = t
  try { localStorage.setItem('tema', t) } catch { /* sin almacenamiento: solo en esta visita */ }
}

/** Selector "Tema: Claro | Oscuro" (barra lateral). */
export function SelectorTema() {
  const [tema, setTema] = useState<Tema>(temaGuardado())
  return (
    <div className="px-3 pb-2">
      <div className="mb-1 text-xs text-t3">Tema</div>
      <div className="inline-flex rounded-lg border border-line p-0.5 text-xs">
        {(['light', 'dark'] as Tema[]).map((t) => (
          <button key={t} onClick={() => { aplicarTema(t); setTema(t) }}
            className={`rounded-md px-2.5 py-1 ${tema === t ? 'bg-accent font-medium text-accent-ink' : 'text-t2 hover:bg-s2'}`}>
            {t === 'light' ? 'Claro' : 'Oscuro'}</button>
        ))}
      </div>
    </div>
  )
}
