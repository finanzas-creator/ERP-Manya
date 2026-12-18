import { dinero } from '../lib/formato'

/** R-31, R-34: el cliente pagó su parte al banco y le falta depositar la detracción (si pagó el 100% al banco, la detracción
 *  la hace la empresa: es una autodetracción y sale en "Autodetracciones pendientes"). */
export function NotaDetraccion({ saldo, detraccion, moneda }: { saldo: number; detraccion: number; moneda: string }) {
  if (!(detraccion > 0.01) || !(saldo > 0.01)) return null
  if (detraccion >= saldo - 0.01)
    return <div className="mt-0.5"><span className="rounded-full bg-info-bg px-2 py-0.5 text-[11px] font-medium text-accent whitespace-nowrap">Falta que el cliente pague la detracción (BN)</span></div>
  return <div className="text-xs text-t3">al banco {dinero(saldo - detraccion, moneda)} · detracción (BN) {dinero(detraccion, moneda)}</div>
}
