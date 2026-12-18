import { Component, type ReactNode } from 'react'

/** Si una pantalla falla, se muestra un aviso con qué hacer (en vez de dejar la app en blanco). */
export class ErrorPantalla extends Component<{ children: ReactNode }, { error: Error | null }> {
  state = { error: null as Error | null }
  static getDerivedStateFromError(error: Error) { return { error } }
  componentDidCatch(error: Error) { console.error('Pantalla con error:', error) }
  render() {
    if (!this.state.error) return this.props.children
    return (
      <div className="mx-auto mt-10 max-w-lg rounded-xl border border-line bg-s1 p-6 text-sm">
        <div className="text-base font-semibold">Esta pantalla no se pudo mostrar</div>
        <p className="mt-2 text-t2">Prueba recargando. Si vuelve a pasar, envía una captura de este mensaje a soporte.</p>
        <p className="mt-2 rounded bg-s2 px-2 py-1 font-mono text-xs text-t3">{this.state.error.message}</p>
        <div className="mt-4 flex gap-2">
          <button className="rounded-lg bg-accent px-3 py-1.5 font-medium text-accent-ink" onClick={() => window.location.reload()}>Recargar</button>
          <button className="rounded-lg border border-line px-3 py-1.5" onClick={() => { window.location.href = '/' }}>Ir al inicio</button>
        </div>
      </div>
    )
  }
}
