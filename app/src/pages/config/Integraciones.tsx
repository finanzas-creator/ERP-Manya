import { useState } from 'react'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { DEV_AUTH, ok, supabase } from '../../lib/supabase'
import { Boton, Card, Estado, MensajeError, Nota, Tabla } from '../../components/ui'
import { useEmpresas } from '../../lib/catalogos'

type Conexion = { organizacion: string; conectado_en: string; conectado_por: string | null; renovado_en: string | null
  estado: 'activa' | 'caida'; caida_en: string | null; caida_error: string | null; empresas: number[] }
type Envio = { id: number; comprobante_id: string | null; documento_recibido_id: string | null; estado: string; xero_numero: string | null; xero_estado: string | null
  ultimo_error: string | null; intentos: number; creado_en: string; enviado_en: string | null
  adjunto_ruta: string | null; adjunto_error: string | null }
type Banco = { account_id: string; nombre: string; codigo: string | null; moneda: string | null; empresa_id: number | null
  uso: string | null; mostrar: boolean; saldo: number | null; saldo_base: number | null; aproximado: boolean; actualizado_en: string | null }
type PagoXero = { id: number; operacion: string | null; comprobante_id: string | null; pago_recibido_id: string | null; estado: string; ultimo_error: string | null
  creado_en: string; enviado_en: string | null }
const USOS: Record<string, string> = { operativo: 'Operativa (disponible)', caja: 'Caja (disponible)', detracciones: 'Detracciones', pauta: 'Solo pauta' }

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
type Escritura = { id: number; en: string; accion: string; resultado: string; detalle: { registros?: number; filas?: number; avisos?: string[]; errores?: string[]; error?: string } | null }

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
      .in('id', envios.data!.map((e) => e.comprobante_id).filter((x): x is string => !!x))) })
  const recibidos = useQuery({ queryKey: ['xero-envios-recibidos', envios.data?.map((e) => e.id).join()], enabled: !!envios.data?.length,
    queryFn: async () => ok(await supabase.from('v_documento_recibido').select('id, numero, proveedor')
      .in('id', envios.data!.map((e) => e.documento_recibido_id).filter((x): x is string => !!x))) })
  const factura = (e: Envio) => e.comprobante_id
    ? (({ serie_numero, cliente }) => ({ numero: serie_numero, quien: cliente }))(facturas.data?.find((f) => f.id === e.comprobante_id) ?? { serie_numero: '…', cliente: '' })
    : (({ numero, proveedor }) => ({ numero: `Bill ${numero}`, quien: proveedor }))(recibidos.data?.find((r) => r.id === e.documento_recibido_id) ?? { numero: '…', proveedor: '' })
  // R-76: cuentas bancarias de Xero, cuáles se ven en el sistema y su saldo
  const bancos = useQuery({ queryKey: ['xero-bancos'], enabled: !!c, queryFn: async () =>
    ok(await supabase.from('v_xero_banco').select('*').order('mostrar', { ascending: false }).order('empresa_id').order('nombre')) as unknown as Banco[] })
  // R-78: cuenta del sistema de cada banco de Xero (para registrar los cobros y pagos en su banco) y pagos enviados
  const cuentasSistema = useQuery({ queryKey: ['cuentas-banco'], enabled: !!c, queryFn: async () =>
    ok(await supabase.from('cuenta_bancaria').select('id, nombre').order('nombre')) })
  const mapa = useQuery({ queryKey: ['xero-bancos-mapa'], enabled: !!c, queryFn: async () =>
    ok(await supabase.from('xero_banco').select('account_id, cuenta_id')) as unknown as { account_id: string; cuenta_id: number | null }[] })
  const pagosXero = useQuery({ queryKey: ['xero-pagos'], enabled: !!c, refetchInterval: 30000, queryFn: async () =>
    ok(await supabase.from('xero_pago').select('id, operacion, comprobante_id, pago_recibido_id, estado, ultimo_error, creado_en, enviado_en').order('id', { ascending: false }).limit(20)) as unknown as PagoXero[] })
  const actualizar = useMutation({ mutationFn: () => funcionXero('bancos'), onSuccess: () => qc.invalidateQueries() })
  // R-72: bitácora del espejo en el sheet: escrituras, verificaciones, avisos (p. ej. un filtro quitado y repuesto) y errores
  const espejo = useQuery({ queryKey: ['sheet-bitacora'], refetchInterval: 30000, queryFn: async () =>
    ok(await supabase.from('v_sheet_escritura').select('*').order('en', { ascending: false }).limit(15)) as unknown as Escritura[] })

  const elegir = useMutation({
    mutationFn: async ({ id, cambio }: { id: string; cambio: Partial<Pick<Banco, 'empresa_id' | 'uso' | 'mostrar'> & { cuenta_id: number | null }> }) =>
      ok(await supabase.from('xero_banco').update(cambio).eq('account_id', id)),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['xero-bancos'] }) })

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
      {c && <Card titulo="Enviado a Xero (facturas y bills)">
        <Tabla compacta filas={envios.data ?? []} clave={(e) => String(e.id)} vacio="Aún no se ha enviado ninguna factura"
          columnas={[
            { titulo: 'Documento', celda: (e) => factura(e).numero ?? '…' },
            { titulo: 'Cliente / proveedor', celda: (e) => factura(e).quien ?? '' },
            { titulo: 'En Xero', celda: (e) => e.estado === 'enviado' ? `${e.xero_numero} · ${e.xero_estado === 'DRAFT' ? 'borrador' : 'aprobada'}`
              : e.estado === 'pendiente' ? 'pendiente' : e.estado === 'anulado' ? `${e.xero_numero ?? ''} · anulado (también en Xero)`
              : e.estado === 'por_anular' ? `${e.xero_numero ?? ''} · por anular en Xero` : `error: ${e.ultimo_error ?? ''}` },
            { titulo: 'PDF', celda: (e) => e.adjunto_ruta ? 'adjuntado' : e.adjunto_error ? `error: ${e.adjunto_error}` : '—' },
            { titulo: 'Cuándo', celda: (e) => cuando(e.enviado_en ?? e.creado_en) },
          ]} />
      </Card>}
      {c && <Card titulo="Bancos de Xero" className="lg:col-span-2" accion={<Boton onClick={() => actualizar.mutate()} disabled={actualizar.isPending}>
        {actualizar.isPending ? 'Actualizando…' : 'Actualizar saldos'}</Boton>}>
        <Tabla compacta filas={bancos.data ?? []} clave={(b) => b.account_id} vacio="Aún no se han traído las cuentas de Xero"
          columnas={[
            { titulo: 'Se ve', celda: (b) => <input type="checkbox" checked={b.mostrar} disabled={elegir.isPending || !b.empresa_id || !b.uso}
              title={!b.empresa_id || !b.uso ? 'Elige empresa y uso primero' : undefined}
              onChange={(ev) => elegir.mutate({ id: b.account_id, cambio: { mostrar: ev.target.checked } })} /> },
            { titulo: 'Cuenta en Xero', celda: (b) => <span className={b.mostrar ? 'font-medium' : 'text-[var(--texto-2)]'}>{b.nombre}</span> },
            { titulo: 'Empresa', celda: (b) => <select className="rounded border border-line bg-s1 px-1 py-0.5 text-sm" value={b.empresa_id ?? ''}
              onChange={(ev) => elegir.mutate({ id: b.account_id, cambio: { empresa_id: ev.target.value ? Number(ev.target.value) : null, ...(ev.target.value ? {} : { mostrar: false }) } })}>
              <option value="">—</option>{empresas.data?.map((e) => <option key={e.id} value={e.id}>{e.nombre}</option>)}</select> },
            { titulo: 'Uso', celda: (b) => <select className="rounded border border-line bg-s1 px-1 py-0.5 text-sm" value={b.uso ?? ''}
              onChange={(ev) => elegir.mutate({ id: b.account_id, cambio: { uso: ev.target.value || null, ...(ev.target.value ? {} : { mostrar: false }) } })}>
              <option value="">—</option>{Object.entries(USOS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select> },
            { titulo: 'Cuenta del sistema', celda: (b) => <select className="rounded border border-line bg-s1 px-1 py-0.5 text-sm"
              value={mapa.data?.find((m) => m.account_id === b.account_id)?.cuenta_id ?? ''}
              onChange={(ev) => elegir.mutate({ id: b.account_id, cambio: { cuenta_id: ev.target.value ? Number(ev.target.value) : null } })}>
              <option value="">—</option>{cuentasSistema.data?.map((k) => <option key={k.id} value={k.id}>{k.nombre}</option>)}</select> },
            { titulo: 'Saldo', derecha: true, celda: (b) => {
              const f = (v: number | null) => Number(v ?? 0).toLocaleString('es-PE', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
              if (b.saldo_base == null) return '—'
              return b.aproximado
                ? <><div>≈ US$ {f(b.saldo)}</div><div className="text-xs text-[var(--texto-2)]">S/ {f(b.saldo_base)} en Xero</div></>
                : <>S/ {f(b.saldo)}</>
            } },
          ]} />
        <Nota>El saldo es el de Xero ({cuando(bancos.data?.find((b) => b.actualizado_en)?.actualizado_en ?? null)}): es tan actual como lo conciliado en Xero. Se actualiza cada hora. Solo las cuentas marcadas se ven en el sistema; operativas y caja suman como disponible. Xero informa todo en soles: el saldo en soles es el exacto; el de las cuentas en dólares se muestra aproximado (≈) con el TC del mes del sistema.</Nota>
        <MensajeError error={actualizar.error ?? elegir.error} />
      </Card>}
      <Nubefact />
      <Card titulo="Sheet espejo" className="lg:col-span-2">
        <Tabla compacta filas={espejo.data ?? []} clave={(e) => String(e.id)} vacio="Aún no hay escrituras en el sheet"
          columnas={[
            { titulo: 'Cuándo', celda: (e) => cuando(e.en) },
            { titulo: 'Qué', celda: (e) => e.accion === 'verificacion' ? 'Verificación (relectura)' : 'Escritura' },
            { titulo: 'Resultado', celda: (e) => <span className={e.resultado === 'ok' ? '' : 'text-critical'}>{e.resultado}</span> },
            { titulo: 'Detalle', celda: (e) => {
              const d = e.detalle ?? {}
              const partes = [d.registros != null ? `${d.registros} registros` : '', d.filas != null ? `${d.filas} filas` : '',
                ...(d.avisos ?? []), ...(d.errores ?? []), d.error ?? ''].filter(Boolean)
              return <span className="text-xs">{partes.join(' · ')}</span> } },
          ]} />
        <Nota>El sistema escribe en el sheet en segundos y relee lo escrito para verificarlo. Si una pestaña tiene un filtro, lo quita para escribir y lo vuelve a poner igual; queda anotado aquí. Para filtrar sin afectar a nadie, usa Datos → Vistas de filtro.</Nota>
      </Card>
      {c && <Card titulo="Cobros y pagos enviados a Xero" className="lg:col-span-2">
        <Tabla compacta filas={pagosXero.data ?? []} clave={(p) => String(p.id)} vacio="Aún no hay cobros ni pagos para Xero"
          columnas={[
            { titulo: 'Tipo', celda: (p) => p.operacion ? 'Cobro de factura (una operación)' : 'Pago a proveedor' },
            { titulo: 'Estado', celda: (p) => p.estado === 'enviado' ? 'registrado en Xero' : p.estado === 'eliminado' ? 'anulado (fuera de Xero)'
              : p.estado === 'por_eliminar' ? 'por eliminar en Xero' : `espera: ${p.ultimo_error ?? 'por enviar'}` },
            { titulo: 'Cuándo', celda: (p) => cuando(p.enviado_en ?? p.creado_en) },
          ]} />
        <Nota>Cada cobro va a Xero como un solo pago de su factura por la operación completa (aunque en el sistema se reparta entre sus servicios), y cada pago a proveedor como pago de su bill, en el banco de Xero de su cuenta (columna "Cuenta del sistema" arriba). Xero solo acepta pagos de documentos aprobados: mientras estén en borrador, esperan.</Nota>
      </Card>}
    </div>
  )
}

/** R-86: Nubefact por empresa. La ruta y el token viven en los secretos del servidor (NUBEFACT_RUTA_<RUC> y
 *  NUBEFACT_TOKEN_<RUC>); aquí solo se prueba que funcionen, sin emitir nada. */
function Nubefact() {
  const { data: empresas } = useEmpresas()
  const [res, setRes] = useState<Record<number, { conectado: boolean; mensaje: string } | 'probando'>>({})
  const probar = async (empresa: number) => {
    setRes((r) => ({ ...r, [empresa]: 'probando' }))
    const { data, error } = await supabase.functions.invoke('nubefact', { body: { accion: 'probar', empresa } })
    let d = data as { conectado: boolean; mensaje: string } | null
    if (error) {
      const r = (error as { context?: Response }).context
      const j = r && typeof r.json === 'function' ? await r.json().catch(() => null) : null
      d = { conectado: false, mensaje: j?.error ?? 'No se pudo conectar.' }
    }
    setRes((r) => ({ ...r, [empresa]: d ?? { conectado: false, mensaje: 'Sin respuesta' } }))
  }
  return (
    <Card titulo="Nubefact (facturación electrónica)" className="lg:col-span-2">
      <div className="flex flex-col gap-3 p-4 text-sm">
        <p className="text-t2">Cada empresa usa su cuenta de Nubefact. La ruta y el token se guardan en Supabase → Edge Functions → Secrets
          como <code>NUBEFACT_RUTA_&lt;RUC&gt;</code> y <code>NUBEFACT_TOKEN_&lt;RUC&gt;</code>. Las series que se emiten por Nubefact se marcan en Empresas.</p>
        {empresas?.map((e) => {
          const r = res[e.id]
          return (
            <div key={e.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-line px-3 py-2">
              <div><div className="font-medium">{e.nombre}</div><div className="text-xs text-t3">RUC {e.ruc}</div></div>
              <div className="flex items-center gap-3">
                {r && r !== 'probando' && <span className={`text-xs ${r.conectado ? 'text-good' : 'text-critical'}`}>{r.mensaje}</span>}
                <Boton onClick={() => probar(e.id)} disabled={r === 'probando'}>{r === 'probando' ? 'Probando…' : 'Probar conexión'}</Boton>
              </div>
            </div>
          )
        })}
      </div>
    </Card>
  )
}
