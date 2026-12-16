import { Children, isValidElement, useEffect, useId, useMemo, useRef, useState, type ChangeEvent, type KeyboardEvent,
  type ReactNode, type SelectHTMLAttributes } from 'react'

/** Lista con buscador: el mismo control para toda lista larga (clientes, marcas, servicios, proveedores…).
 *  Recibe los mismos <option> que un <select> y avisa el cambio igual (`e.target.value`), así cada pantalla
 *  sigue escribiendo un <Select> normal y la búsqueda llega sola cuando la lista es larga. */
export type Opcion = { valor: string; texto: string; desactivada?: boolean }

/** Desde cuántas opciones la lista se vuelve buscable. */
export const UMBRAL_BUSCADOR = 10

const textoDe = (n: ReactNode): string => {
  if (n == null || typeof n === 'boolean') return ''
  if (typeof n === 'string' || typeof n === 'number') return String(n)
  if (Array.isArray(n)) return n.map(textoDe).join('')
  if (isValidElement<{ children?: ReactNode }>(n)) return textoDe(n.props.children)
  return ''
}

/** Las <option> de una lista, aunque vengan en fragmentos, arreglos o condicionales. */
export function opcionesDe(children: ReactNode): Opcion[] {
  const out: Opcion[] = []
  Children.forEach(children, (c) => {
    if (!isValidElement<{ value?: string | number; disabled?: boolean; children?: ReactNode }>(c)) return
    if (c.type === 'option') {
      const texto = textoDe(c.props.children)
      out.push({ valor: c.props.value != null ? String(c.props.value) : texto, texto, desactivada: c.props.disabled })
    } else out.push(...opcionesDe(c.props.children))
  })
  return out
}

// Sin tildes ni mayúsculas: "gestion" encuentra "Gestión"
const normal = (s: string) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()

export function SelectBuscable({ opciones, value, onChange, disabled, id, className, ...resto }:
  SelectHTMLAttributes<HTMLSelectElement> & { opciones: Opcion[] }) {
  const propio = useId()
  const base = id ?? propio
  const [abierta, setAbierta] = useState(false)
  const [busqueda, setBusqueda] = useState('')
  const [activa, setActiva] = useState(0)
  const caja = useRef<HTMLDivElement>(null)
  const lista = useRef<HTMLUListElement>(null)
  const boton = useRef<HTMLButtonElement>(null)
  const actual = opciones.find((o) => o.valor === String(value ?? ''))

  const filtradas = useMemo(() => {
    const palabras = normal(busqueda).split(/\s+/).filter(Boolean)
    return opciones.filter((o) => palabras.every((p) => normal(o.texto).includes(p)))
  }, [opciones, busqueda])

  useEffect(() => {   // al abrir: sin búsqueda y con la opción elegida marcada
    if (!abierta) return
    setBusqueda('')
    setActiva(Math.max(0, opciones.findIndex((o) => o.valor === String(value ?? ''))))
    const fuera = (e: PointerEvent) => { if (!caja.current?.contains(e.target as Node)) setAbierta(false) }
    document.addEventListener('pointerdown', fuera)
    return () => document.removeEventListener('pointerdown', fuera)
  }, [abierta]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => { lista.current?.querySelector('[data-activa="true"]')?.scrollIntoView({ block: 'nearest' }) }, [activa, abierta])

  const elegir = (o: Opcion) => {
    if (o.desactivada) return
    onChange?.({ target: { value: o.valor }, currentTarget: { value: o.valor } } as unknown as ChangeEvent<HTMLSelectElement>)
    setAbierta(false)
    boton.current?.focus()
  }

  const teclas = (e: KeyboardEvent) => {
    if (e.key === 'ArrowDown') { e.preventDefault(); setActiva((i) => Math.min(filtradas.length - 1, i + 1)) }
    else if (e.key === 'ArrowUp') { e.preventDefault(); setActiva((i) => Math.max(0, i - 1)) }
    else if (e.key === 'Enter') { e.preventDefault(); if (filtradas[activa]) elegir(filtradas[activa]) }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setAbierta(false); boton.current?.focus() }
    else if (e.key === 'Tab') setAbierta(false)
  }

  return (
    <div ref={caja} className="relative min-w-0">
      <button ref={boton} type="button" id={base} disabled={disabled} aria-haspopup="listbox" aria-expanded={abierta}
        aria-describedby={resto['aria-describedby']} aria-label={resto['aria-label']}
        onClick={() => setAbierta(!abierta)}
        onKeyDown={(e) => { if (e.key === 'ArrowDown' || e.key === 'Enter' || e.key === ' ') { e.preventDefault(); setAbierta(true) } }}
        className={`flex w-full items-center justify-between gap-2 text-left disabled:opacity-50 ${className ?? ''}`}>
        <span className={`truncate ${actual?.valor ? '' : 'text-t3'}`}>{actual?.texto || 'Seleccionar…'}</span>
        <svg viewBox="0 0 20 20" className="size-4 shrink-0 text-t3" aria-hidden><path d="M6 8l4 4 4-4" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" /></svg>
      </button>
      {abierta && <>
        {/* En el celular la lista ocupa la pantalla con el buscador arriba (el teclado tapa la mitad de abajo);
            en pantallas grandes cae bajo el campo */}
        <div className="fixed inset-0 z-[61] flex flex-col bg-s1 pt-[env(safe-area-inset-top)] pb-[env(safe-area-inset-bottom)]
                        sm:absolute sm:inset-auto sm:top-full sm:left-0 sm:mt-1 sm:max-h-80 sm:w-full sm:min-w-64 sm:rounded-lg sm:border sm:border-line sm:p-0 sm:shadow-xl">
          <div className="flex items-center gap-2 border-b border-line p-2">
            <input autoFocus value={busqueda} placeholder="Buscar…" aria-label="Buscar en la lista"
              aria-controls={`${base}-lista`} aria-activedescendant={filtradas[activa] ? `${base}-op-${activa}` : undefined}
              onChange={(e) => { setBusqueda(e.target.value); setActiva(0) }} onKeyDown={teclas}
              className="w-full min-w-0 rounded-md border border-line bg-s2 px-2.5 py-2 text-base outline-none focus:border-accent sm:py-1.5 sm:text-sm" />
            <button type="button" onClick={() => setAbierta(false)} className="shrink-0 px-2 py-2 text-base text-accent sm:hidden">Cancelar</button>
          </div>
          <ul ref={lista} id={`${base}-lista`} role="listbox" className="min-h-0 flex-1 overflow-y-auto overscroll-contain p-1">
            {filtradas.map((o, i) => (
              <li key={o.valor + i} id={`${base}-op-${i}`} role="option" aria-selected={o.valor === actual?.valor}
                aria-disabled={o.desactivada} data-activa={i === activa}
                onPointerEnter={() => setActiva(i)} onClick={() => elegir(o)}
                className={`cursor-pointer rounded-md px-2.5 py-2.5 text-base sm:py-1.5 sm:text-sm
                  ${i === activa ? 'bg-s2' : ''} ${o.valor === actual?.valor ? 'font-medium text-accent' : ''}
                  ${o.valor === '' ? 'text-t3' : ''} ${o.desactivada ? 'cursor-default opacity-50' : ''}`}>
                {o.texto}
              </li>
            ))}
            {!filtradas.length && <li className="px-2.5 py-3 text-sm text-t3">Nada coincide con “{busqueda}”.</li>}
          </ul>
        </div>
      </>}
    </div>
  )
}
