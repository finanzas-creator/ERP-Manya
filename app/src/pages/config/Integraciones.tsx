import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { DEV_AUTH, ok, supabase } from '../../lib/supabase'
import { Boton, Card, Estado, MensajeError, Nota, Tabla } from '../../components/ui'

type Conexion = { organizacion: string; conectado_en: string; conectado_por: string | null; renovado_en: string | null
  estado: 'activa' | 'caida'; caida_en: string | null; caida_error: string | null; empresas: number[] }
type Envio = { id: number; comprobante_id: string; estado: string; xero_numero: string | null; xero_estado: string | null
  ultimo_error: string | null; intentos: number; creado_en: string; enviado_en: string | null }

const cuando = (iso: string | null) => iso
  ? new Date(iso).toLocaleString('es-PE', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
  : '—'

/** La conexión pasa por la función del servidor "xero" (R-73): las llaves de Xero no están en el navegador. */
async function funcionXero(accion: string) {
  if (DEV_AUTH) throw new Error('En el entorno local no hay conexión con Xero.')
  const { data, error } = await supabase.functions.invoke('xero', { body: { accion } })
  if (error) {
    const r = (error as { context?: Response }).context
    const j = r && typeof r.json === 'function' ? await r.json().catch(() => null) : null
    throw new Error(j?.error ?? 'No se pudo completar. Revisa tu conexión e intenta de nuevo.')
  }
  return data as Record<string, string>
}

/** R-73: conectar, probar y desconectar Xero. Solo el Administrador ve Configuración (R-80). */
export default function Integraciones() {
  const qc = useQueryClient()
  const vuelta = new URLSearchParams(window.location.search)
  const [aviso, setAviso] = useState<string | null>(vuelta.get('xero') === 'ok' ? 'Xero quedó conectado.' : null)
  const errorVuelta = vuelta.get('xero') === 'error' ? `Xero no se conectó: ${vuelta.get('detalle') ?? 'error desconocido'}` : null
  const con = useQuery({ queryKey: ['xero'], queryFn: async () =>
    (ok(await supabase.from('v_xero_conexion').select('*')) as unknown as Conexion[])[0] ?? null })
  const conectar = useMutation({ mutationFn: () => funcionXero('iniciar'), onSuccess: (r) => { window.location.href = r.url } })
  const probar = useMutation({ mutationFn: () => funcionXero('probar'),
    onSuccess: (r) => { setAviso(`Xero responde: ${r.organizacion} (${r.pais}, moneda base ${r.moneda}).`); qc.invalidateQueries({ queryKey: ['xero'] }) },
    onError: () => qc.invalidateQueries({ queryKey: ['xero'] }) })
  const desconectar = useMutation({ mutationFn: () => funcionXero('desconectar'),
    onSuccess: () => { setAviso('Xero quedó desconectado.'); qc.invalidateQueries({ queryKey: ['xero'] }) } })
  const c = con.data
  const empresas = useQuery({ queryKey: ['empresas'], queryFn: async () => ok(await supabase.from('empresa').select('id, nombre').order('id')) })
  const asignar = useMutation({ mutationFn: async (ids: number[]) => ok(await supabase.rpc('xero_asignar_empresas', { p_empresas: ids })),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['xero'] }) })
  // R-74: últimos envíos de facturas a Xero
  const envios = useQuery({ queryKey: ['xero-envios'], enabled: !!c, refetchInterval: 30000, queryFn: async () =>
    ok(await supabase.from('xero_documento').select('*').order('id', { ascending: false }).limit(20)) as unknown as Envio[] })
  const facturas = useQuery({ queryKey: ['xero-envios-facturas', envios.data?.map((e) => e.id).join()], enabled: !!envios.data?.length,
    queryFn: async () => ok(await supabase.from('v_facturacion').select('id, serie_numero, cliente, total, moneda')
      .in('id', envios.data!.map((e) => e.comprobante_id))) })
  const factura = (id: string) => facturas.data?.find((f) => f.id === id)

  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <Card titulo="Xero" accion={c ? <Estado valor={`xero_${c.estado}`} /> : undefined}>
        {con.isLoading ? <p className="text-sm text-[var(--texto-2)]">Cargando…</p> : c ? (
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
            <dt className="text-[var(--texto-2)]">Organización</dt><dd className="font-medium">{c.organizacion}</dd>
            <dt className="text-[var(--texto-2)]">Conectada por</dt><dd>{c.conectado_por ?? '—'} · {cuando(c.conectado_en)}</dd>
            <dt className="text-[var(--texto-2)]">Última renovación</dt><dd>{cuando(c.renovado_en)}</dd>
            <dt className="text-[var(--texto-2)]">Empresas que lleva</dt><dd className="flex flex-wrap gap-3">
              {empresas.data?.map((e) => <label key={e.id} className="inline-flex items-center gap-1.5">
                <input type="checkbox" checked={c.empresas.includes(e.id)} disabled={asignar.isPending}
                  onChange={(ev) => asignar.mutate(ev.target.checked ? [...c.empresas, e.id] : c.empresas.filter((x) => x !== e.id))} />
                {e.nombre}</label>)}
              {!c.empresas.length && <span className="text-[var(--texto-2)]">Marca al menos una: sin empresas no se envían facturas.</span>}</dd>
            {c.estado === 'caida' && <><dt className="text-[var(--texto-2)]">Error</dt><dd>{c.caida_error} · {cuando(c.caida_en)}</dd></>}
          </dl>
        ) : <p className="text-sm">El ERP aún no está conectado a Xero. Al conectar, entras con tu usuario de Xero y eliges la organización.</p>}
        <div className="mt-4 flex flex-wrap gap-2">
          {(!c || c.estado === 'caida') && <Boton variante="primario" onClick={() => conectar.mutate()} disabled={conectar.isPending}>
            {conectar.isPending ? 'Abriendo Xero…' : c ? 'Reconectar Xero' : 'Conectar Xero'}</Boton>}
          {c && <Boton onClick={() => probar.mutate()} disabled={probar.isPending}>{probar.isPending ? 'Probando…' : 'Probar conexión'}</Boton>}
          {c && <Boton onClick={() => { if (window.confirm('¿Desconectar Xero? El ERP dejará de enviar y leer datos de Xero.')) desconectar.mutate() }}
            disabled={desconectar.isPending}>Desconectar</Boton>}
        </div>
        {aviso && <div className="mt-3"><Nota>{aviso}</Nota></div>}
        {errorVuelta && !c && <div className="mt-3"><MensajeError error={new Error(errorVuelta)} /></div>}
        <MensajeError error={conectar.error ?? probar.error ?? desconectar.error ?? asignar.error} />
      </Card>
      {c && <Card titulo="Facturas enviadas a Xero">
        <Tabla compacta filas={envios.data ?? []} clave={(e) => String(e.id)} vacio="Aún no se ha enviado ninguna factura"
          columnas={[
            { titulo: 'Factura', celda: (e) => factura(e.comprobante_id)?.serie_numero ?? '…' },
            { titulo: 'Cliente', celda: (e) => factura(e.comprobante_id)?.cliente ?? '' },
            { titulo: 'En Xero', celda: (e) => e.estado === 'enviado' ? `${e.xero_numero} · ${e.xero_estado === 'DRAFT' ? 'borrador' : 'aprobada'}`
              : e.estado === 'pendiente' ? 'pendiente' : `error: ${e.ultimo_error ?? ''}` },
            { titulo: 'Cuándo', celda: (e) => cuando(e.enviado_en ?? e.creado_en) },
          ]} />
      </Card>}
    </div>
  )
}
