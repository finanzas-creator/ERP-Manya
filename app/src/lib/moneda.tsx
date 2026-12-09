// R-08: monedas a la vista. Cada documento se muestra en su moneda y con su equivalente; los totales, en la
// moneda que el usuario elige ("Ver en"). El TC es el del mes del sistema (R-06); la app solo convierte para mostrar.
import { Fragment, createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { useQuery } from '@tanstack/react-query'
import { supabase } from './supabase'
import { dinero, fijarVista, hoyISO } from './formato'

export type Moneda = 'USD' | 'PEN'
type Ctx = { verEn: Moneda; setVerEn: (m: Moneda) => void; tc: number }
const VerEnCtx = createContext<Ctx>({ verEn: 'USD', setVerEn: () => {}, tc: 0 })

export function VerEnProvider({ children }: { children: ReactNode }) {
  const [verEn, setVerEn] = useState<Moneda>(() => (localStorage.getItem('verEn') === 'PEN' ? 'PEN' : 'USD'))
  useEffect(() => { localStorage.setItem('verEn', verEn) }, [verEn])
  const { data: tc } = useQuery({ queryKey: ['tc_hoy'], staleTime: 3600_000,
    queryFn: async () => Number((await supabase.rpc('tc_de', { fecha: hoyISO() })).data) || 0 })
  // TC de cada mes, para llevar a soles las cifras de meses pasados con su propio TC (R-06)
  const { data: meses } = useQuery({ queryKey: ['tc_meses'], staleTime: 3600_000,
    queryFn: async () => ((await supabase.from('tipo_cambio_mensual').select('periodo, tc')).data ?? []) as { periodo: string; tc: number }[] })
  fijarVista({ moneda: verEn, tcHoy: tc ?? 0, tcMes: new Map((meses ?? []).map((m) => [m.periodo.slice(0, 7), Number(m.tc)])) })
  // al cambiar la moneda (o llegar los TC) se vuelve a dibujar todo con la nueva
  return <VerEnCtx.Provider value={{ verEn, setVerEn, tc: tc ?? 0 }}>
    <Fragment key={`${verEn}-${tc ?? 0}-${meses?.length ?? 0}`}>{children}</Fragment></VerEnCtx.Provider>
}

export function useVerEn() {
  const { verEn, setVerEn, tc } = useContext(VerEnCtx)
  /** Un monto en su moneda, llevado a otra con el TC del mes. */
  const convertir = (v: number, de: string | null | undefined, a: Moneda) =>
    !tc || (de ?? 'USD') === a ? v : a === 'PEN' ? v * tc : v / tc
  return {
    verEn, setVerEn, tc,
    convertir,
    /** Total en la moneda elegida, a partir de montos en su moneda original. */
    enVista: (v: number, de: string | null | undefined) => convertir(v, de, verEn),
    /** Formato en la moneda elegida. */
    fmt: (v: number | null | undefined) => dinero(v ?? 0, verEn),
    /** "≈ S/ 3,540.00": el equivalente en la otra moneda. */
    equivalente: (v: number | null | undefined, de: string | null | undefined) =>
      tc ? `≈ ${dinero(convertir(v ?? 0, de, (de ?? 'USD') === 'PEN' ? 'USD' : 'PEN'), (de ?? 'USD') === 'PEN' ? 'USD' : 'PEN')}` : '',
  }
}

/** Selector "Ver en US$ | S/" (barra lateral). */
export function SelectorMoneda() {
  const { verEn, setVerEn, tc } = useVerEn()
  return (
    <div className="px-3 pb-2">
      <div className="mb-1 text-xs text-t3">Ver totales en</div>
      <div className="inline-flex rounded-lg border border-line p-0.5 text-xs">
        {(['USD', 'PEN'] as Moneda[]).map((m) => (
          <button key={m} onClick={() => setVerEn(m)}
            className={`rounded-md px-2.5 py-1 ${verEn === m ? 'bg-accent font-medium text-accent-ink' : 'text-t2 hover:bg-s2'}`}>
            {m === 'USD' ? 'US$' : 'S/'}</button>
        ))}
      </div>
      {tc > 0 && <div className="mt-1 text-[11px] text-t3">TC del mes: {tc.toFixed(3)}</div>}
    </div>
  )
}

/** Monto en su moneda con el equivalente debajo. */
export function MontoDoble({ v, moneda }: { v: number | null | undefined; moneda: string | null | undefined }) {
  const { equivalente } = useVerEn()
  return <div className="whitespace-nowrap"><div>{dinero(v ?? 0, moneda)}</div><div className="text-xs text-t3">{equivalente(v, moneda)}</div></div>
}

/** Subtotales por moneda y total en la moneda elegida (R-08). */
export function PorMoneda({ items }: { items: { monto: number; moneda: string | null | undefined }[] }) {
  const { fmt, enVista, verEn } = useVerEn()
  const pen = items.filter((i) => i.moneda === 'PEN').reduce((s, i) => s + i.monto, 0)
  const usd = items.filter((i) => i.moneda !== 'PEN').reduce((s, i) => s + i.monto, 0)
  const total = items.reduce((s, i) => s + enVista(i.monto, i.moneda), 0)
  return (
    <div className="flex flex-wrap items-baseline gap-x-5 gap-y-1 text-sm">
      <span><span className="text-t3">En soles </span><b className="num">{dinero(pen, 'PEN')}</b></span>
      <span><span className="text-t3">En dólares </span><b className="num">{dinero(usd, 'USD')}</b></span>
      <span><span className="text-t3">Total en {verEn === 'USD' ? 'US$' : 'S/'} </span><b className="num">{fmt(total)}</b></span>
    </div>
  )
}
