import { dinero } from '../lib/formato'

/** R-31, R-34: de lo que falta cobrar, cuánto es detracción (va al Banco de la Nación, no la paga el cliente al banco). */
export function NotaDetraccion({ saldo, detraccion, moneda }: { saldo: number; detraccion: number; moneda: string }) {
  if (!(detraccion > 0.01) || !(saldo > 0.01)) return null
  if (detraccion >= saldo - 0.01)
    return <div className="mt-0.5"><span className="rounded-full bg-info-bg px-2 py-0.5 text-[11px] font-medium text-accent whitespace-nowrap">Solo detracción · BN</span></div>
  return <div className="text-xs text-t3">al banco {dinero(saldo - detraccion, moneda)} · detracción (BN) {dinero(detraccion, moneda)}</div>
}
