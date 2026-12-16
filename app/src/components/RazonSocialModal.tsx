import { useEffect, useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { ok, supabase } from '../lib/supabase'
import { Boton, Campo, Input, MensajeError, Modal, Select } from './ui'
import { AnularModal } from './Anular'
import type { Fila } from '../lib/db'
import { DOCUMENTO } from '../lib/estados'

type RazonSocial = Fila<'razon_social'>

/** R-24: una razón social a la que se le factura al cliente; se consulta en SUNAT y se anula, no se borra. */
export function RazonSocialModal({ clienteId, razon, onCerrar, onGuardada }:
  { clienteId: string; razon: RazonSocial | null; onCerrar: () => void; onGuardada?: (id: string) => void }) {
  const qc = useQueryClient()
  const [anular, setAnular] = useState(false)
  const [f, setF] = useState({
    tipo_documento: razon?.tipo_documento ?? 'RUC', numero: razon?.numero ?? '', nombre: razon?.nombre ?? '',
    direccion_fiscal: razon?.direccion_fiscal ?? '', correo_facturacion: razon?.correo_facturacion ?? '',
  })
  const sinDocumento = f.tipo_documento === 'SIN_DOCUMENTO'
  const sunat = useMutation({
    mutationFn: async () => ok(await supabase.rpc('consultar_ruc', { p_ruc: f.numero.trim() })) as unknown as
      { nombre: string; estado: string; condicion: string; direccion: string },
    // al encontrarlo, completa nombre legal y dirección fiscal si están vacíos (si ya hay datos, se ofrecen con un clic)
    onSuccess: (d) => setF((x) => ({ ...x, nombre: x.nombre.trim() ? x.nombre : d.nombre,
      direccion_fiscal: x.direccion_fiscal.trim() ? x.direccion_fiscal : (d.direccion?.trim() ?? '') })),
  })
  // con los 11 dígitos del RUC se consulta SUNAT solo
  const rucCompleto = f.tipo_documento === 'RUC' && /^\d{11}$/.test(f.numero.trim())
  useEffect(() => { if (rucCompleto && !razon) sunat.mutate() }, [f.numero, rucCompleto]) // eslint-disable-line react-hooks/exhaustive-deps
  const guardar = useMutation({
    mutationFn: async () => {
      if (!f.nombre.trim()) throw new Error('Escribe el nombre legal')
      const datos = { tipo_documento: f.tipo_documento, numero: sinDocumento ? null : f.numero.trim() || null, nombre: f.nombre.trim(),
        direccion_fiscal: f.direccion_fiscal.trim() || null, correo_facturacion: f.correo_facturacion.trim() || null }
      if (razon) { ok(await supabase.from('razon_social').update(datos).eq('id', razon.id)); return razon.id }
      return ok(await supabase.from('razon_social').insert({ ...datos, cliente_id: clienteId }).select('id').single()).id
    },
    onSuccess: (id) => { qc.invalidateQueries(); onGuardada?.(id); onCerrar() },
  })
  if (anular && razon) return <AnularModal tabla="razon_social" id={razon.id} titulo={`Anular ${razon.nombre}`} onCerrar={onCerrar} />
  return (
    <Modal titulo={razon ? 'Razón social' : 'Nueva razón social'} onCerrar={onCerrar}>
      <div className="flex flex-col gap-3">
        <Campo label="Tipo de documento">
          <Select value={f.tipo_documento} onChange={(e) => { setF({ ...f, tipo_documento: e.target.value as RazonSocial['tipo_documento'] }); sunat.reset() }}>
            {(Object.keys(DOCUMENTO) as RazonSocial['tipo_documento'][]).map((t) => <option key={t} value={t}>{DOCUMENTO[t]}{t === 'SIN_DOCUMENTO' ? ' (no domiciliado)' : ''}</option>)}
          </Select>
        </Campo>
        {!sinDocumento && <Campo label="N° de documento">
          <div className="flex gap-2">
            <Input className="flex-1" value={f.numero} onChange={(e) => { setF({ ...f, numero: e.target.value }); sunat.reset() }} inputMode="numeric" autoFocus={!razon} />
            {f.tipo_documento === 'RUC' && <Boton onClick={() => sunat.mutate()} disabled={sunat.isPending || f.numero.trim().length !== 11}>{sunat.isPending ? 'Buscando…' : 'Buscar en SUNAT'}</Boton>}
          </div>
        </Campo>}
        {sunat.data && <div className="rounded-lg bg-s2 px-3 py-2 text-sm">
          <div className="font-medium">{sunat.data.nombre}</div>
          <div className={`text-xs ${sunat.data.estado === 'ACTIVO' && sunat.data.condicion === 'HABIDO' ? 'text-good' : 'text-critical'}`}>{sunat.data.estado} · {sunat.data.condicion}</div>
          {sunat.data.direccion && <div className="text-xs text-t3">{sunat.data.direccion}</div>}
          {f.nombre.trim() === sunat.data.nombre.trim()
            ? <div className="mt-1 text-xs text-t3">Nombre y dirección tomados de SUNAT</div>
            : <button className="mt-1 text-xs text-accent hover:underline"
                onClick={() => setF({ ...f, nombre: sunat.data!.nombre, direccion_fiscal: sunat.data!.direccion?.trim() || f.direccion_fiscal })}>Usar estos datos</button>}
        </div>}
        <MensajeError error={sunat.error} />
        <Campo label="Nombre legal"><Input value={f.nombre} onChange={(e) => setF({ ...f, nombre: e.target.value })} /></Campo>
        <Campo label="Dirección fiscal"><Input value={f.direccion_fiscal} onChange={(e) => setF({ ...f, direccion_fiscal: e.target.value })} /></Campo>
        <Campo label="Correo para enviar comprobantes"><Input type="email" value={f.correo_facturacion} onChange={(e) => setF({ ...f, correo_facturacion: e.target.value })} /></Campo>
      </div>
      <div className="mt-3"><MensajeError error={guardar.error} /></div>
      <div className="mt-4 flex justify-between gap-2">
        <span>{razon && <Boton variante="peligro" onClick={() => setAnular(true)}>Anular</Boton>}</span>
        <span className="flex gap-2">
          <Boton onClick={onCerrar}>Cancelar</Boton>
          <Boton variante="primario" disabled={guardar.isPending} onClick={() => guardar.mutate()}>Guardar</Boton>
        </span>
      </div>
    </Modal>
  )
}

