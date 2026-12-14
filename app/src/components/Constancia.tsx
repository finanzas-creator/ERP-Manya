import { useMutation, useQueryClient } from '@tanstack/react-query'
import { subirArchivo, verArchivo } from '../lib/archivos'

/** Constancia de un cobro o de un pago (R-43, R-77): "ver" si ya está, y subirla o reemplazarla después.
 *  `guardar` recibe la ruta del archivo ya subido a la carpeta 'constancias'. */
export function ConstanciaCelda({ ruta, prefijo, guardar, puedeSubir = true }:
  { ruta: string | null | undefined; prefijo: string; guardar: (ruta: string) => Promise<unknown>; puedeSubir?: boolean }) {
  const qc = useQueryClient()
  const subir = useMutation({
    mutationFn: async (archivo: File) => guardar(await subirArchivo('constancias', prefijo, archivo)),
    onSuccess: () => qc.invalidateQueries(),
  })
  return (
    <span className="flex flex-wrap items-center gap-x-2 text-sm">
      {ruta && <button className="underline" onClick={() => verArchivo('constancias', ruta)}>ver</button>}
      {puedeSubir && <label className="cursor-pointer text-t3 underline hover:text-t1">
        {subir.isPending ? 'subiendo…' : ruta ? 'reemplazar' : 'subir'}
        <input type="file" accept="application/pdf,image/*" className="hidden" disabled={subir.isPending}
          onChange={(e) => e.target.files?.[0] && subir.mutate(e.target.files[0])} />
      </label>}
      {!ruta && !puedeSubir && '—'}
      {subir.error && <span className="text-xs text-critical">{(subir.error as Error).message}</span>}
    </span>
  )
}
