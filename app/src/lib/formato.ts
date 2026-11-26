const usdFmt = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 })
const usd2Fmt = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'USD', minimumFractionDigits: 2 })
const penFmt = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', minimumFractionDigits: 2 })
const penEntFmt = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', maximumFractionDigits: 0 })
const enteroFmt = new Intl.NumberFormat('es-PE', { maximumFractionDigits: 0 })
const pctFmt = new Intl.NumberFormat('es-PE', { style: 'percent', maximumFractionDigits: 1 })
export const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'set', 'oct', 'nov', 'dic']

export const usd = (v: number | null | undefined) => usdFmt.format(v ?? 0)
/** Soles sin decimales, para indicadores. */
export const soles = (v: number | null | undefined) => penEntFmt.format(v ?? 0)
export const usd2 = (v: number | null | undefined) => usd2Fmt.format(v ?? 0)
export const dinero = (v: number | null | undefined, moneda: string | null | undefined) =>
  moneda === 'PEN' ? penFmt.format(v ?? 0) : usd2Fmt.format(v ?? 0)
/** Monto sin símbolo, para tablas cuya moneda va en el título. */
export const entero = (v: number | null | undefined) => enteroFmt.format(v ?? 0)
export const pct = (v: number | null | undefined) => (v == null ? '—' : pctFmt.format(v))

/** 'YYYY-MM-DD' -> '05 mar 2026' (sin pasar por Date para no correr zonas horarias). */
export function fecha(iso: string | null | undefined) {
  if (!iso) return '—'
  const [y, m, d] = iso.slice(0, 10).split('-')
  return `${d} ${MESES[Number(m) - 1]} ${y}`
}

/** '1 persona', '3 personas'. */
export const plural = (n: number | null | undefined, uno: string, varios: string) => `${n ?? 0} ${n === 1 ? uno : varios}`

export function mesLargo(iso: string) {
  const [y, m] = iso.split('-')
  return `${MESES[Number(m) - 1]} ${y}`
}

export function hoyISO() {
  const d = new Date()
  return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10)
}

export function mesActual() {
  return hoyISO().slice(0, 7) + '-01'
}

export function sumarMeses(mesIso: string, n: number) {
  const [y, m] = mesIso.split('-').map(Number)
  const t = y * 12 + (m - 1) + n
  return `${Math.floor(t / 12)}-${String((t % 12) + 1).padStart(2, '0')}-01`
}

export function finDeMes(mesIso: string) {
  const sig = sumarMeses(mesIso, 1)
  const [y, m] = sig.split('-').map(Number)
  const d = new Date(Date.UTC(y, m - 1, 0))
  return d.toISOString().slice(0, 10)
}

/** Periodo de las listas: un mes ('2026-11-01'), un año ('2026') o 'todo' (toda la historia). */
export const TODO = 'todo'
export const esAnio = (p: string) => /^\d{4}$/.test(p)

/** Fechas que abarca un periodo; null = toda la historia. */
export function rangoPeriodo(p: string): { desde: string; hasta: string } | null {
  if (p === TODO) return null
  if (esAnio(p)) return { desde: `${p}-01-01`, hasta: `${p}-12-31` }
  return { desde: p, hasta: finDeMes(p) }
}

/** Mes o año anterior/siguiente del mismo tipo de periodo. */
export function moverPeriodo(p: string, n: number) {
  return esAnio(p) ? String(Number(p) + n) : sumarMeses(p, n)
}
