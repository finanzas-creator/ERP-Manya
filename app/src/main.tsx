import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { SesionProvider } from './lib/sesion'
import { VerEnProvider } from './lib/moneda'
import { aplicarTema, temaGuardado } from './lib/tema'
import App from './App'
import './index.css'

const qc = new QueryClient({ defaultOptions: { queries: { retry: 1, refetchOnWindowFocus: false } } })

// D-31: la copia de pruebas se publica con VITE_ENTORNO=copia y se distingue en todas las pantallas.
const ES_COPIA = import.meta.env.VITE_ENTORNO === 'copia'
if (ES_COPIA) document.title = 'COPIA DE PRUEBAS · Manya ERP'
aplicarTema(temaGuardado())

// Después de una publicación, una pestaña abierta pide partes de la versión anterior que ya no existen: se recarga sola
// (una vez por minuto como máximo, para no entrar en un ciclo).
window.addEventListener('vite:preloadError', (e) => {
  e.preventDefault()
  const ultimo = Number(sessionStorage.getItem('manya.recarga') ?? 0)
  if (Date.now() - ultimo > 60_000) { sessionStorage.setItem('manya.recarga', String(Date.now())); window.location.reload() }
})

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={qc}>
      <BrowserRouter>
        <SesionProvider>
          {ES_COPIA && (
            <div className="sticky top-0 z-30 bg-critical px-4 py-1.5 text-center text-sm font-semibold text-white">
              COPIA DE PRUEBAS — lo que registres aquí no afecta al sistema real
            </div>
          )}
          <VerEnProvider><App /></VerEnProvider>
        </SesionProvider>
      </BrowserRouter>
    </QueryClientProvider>
  </StrictMode>,
)
