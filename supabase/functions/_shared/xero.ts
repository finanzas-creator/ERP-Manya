// R-73: lo común para hablar con Xero desde las funciones del servidor. Las llaves de la app de Xero
// y la llave de servicio solo existen aquí; el token de renovación vive cifrado en Vault (xero_credencial).

export const BASE = Deno.env.get('SUPABASE_URL') ?? ''
export const SERVICIO = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
export const ANON = Deno.env.get('SUPABASE_ANON_KEY') ?? ''
const CLIENTE = Deno.env.get('XERO_CLIENT_ID') ?? ''
const SECRETO = Deno.env.get('XERO_CLIENT_SECRET') ?? ''
// Permisos pedidos al conectar (granulares, como exige Xero a las apps nuevas). Se pueden cambiar con el
// secreto XERO_SCOPES sin publicar de nuevo.
export const SCOPES = Deno.env.get('XERO_SCOPES') ?? [
  'offline_access', 'accounting.settings', 'accounting.contacts', 'accounting.invoices', 'accounting.payments',
  'accounting.banktransactions', 'accounting.attachments', 'accounting.reports.banksummary.read',
].join(' ')
export const RETORNO = `${BASE}/functions/v1/xero-callback`
export const configurado = () => Boolean(CLIENTE && SECRETO)

export const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
export const responder = (cuerpo: unknown, estado = 200) =>
  new Response(JSON.stringify(cuerpo), { status: estado, headers: { ...CORS, 'Content-Type': 'application/json' } })
export const fallo = (mensaje: string, estado = 400) => responder({ error: mensaje }, estado)

type Json = Record<string, unknown>
async function leer(r: Response): Promise<Json | Json[] | null> {
  const texto = await r.text()
  try { return texto ? JSON.parse(texto) : null } catch { return { mensaje: texto.slice(0, 300) } }
}
export const textoDe = (d: unknown) => {
  const o = (d ?? {}) as Json
  // Xero devuelve los errores de validación dentro de Elements[].ValidationErrors[].Message
  const validacion = ((o.Elements ?? []) as Json[]).flatMap((e) => ((e.ValidationErrors ?? []) as Json[]).map((v) => String(v.Message)))
  if (validacion.length) return validacion.join(' · ')
  return String(o.error_description ?? o.Detail ?? o.Message ?? o.message ?? o.msg ?? o.error ?? o.Title ?? o.mensaje ?? '')
}

/** Llama a una función de la base con la llave de servicio. */
export async function rpc(fn: string, args: Json = {}) {
  const r = await fetch(`${BASE}/rest/v1/rpc/${fn}`, {
    method: 'POST', body: JSON.stringify(args),
    headers: { apikey: SERVICIO, Authorization: `Bearer ${SERVICIO}`, 'Content-Type': 'application/json' },
  })
  const datos = await leer(r)
  if (!r.ok) throw new Error(`${fn}: ${textoDe(datos) || r.status}`)
  return datos
}

/** Quién llama (su sesión) y si es Administrador activo (R-80). */
export async function administrador(req: Request): Promise<string | null> {
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '')
  const r = await fetch(`${BASE}/auth/v1/user`, { headers: { apikey: ANON, Authorization: `Bearer ${token}` } })
  const id = String(((await leer(r)) as Json | null)?.id ?? '')
  if (!r.ok || !id) return null
  const u = await fetch(`${BASE}/rest/v1/usuario?id=eq.${id}&select=rol,activo`, {
    headers: { apikey: SERVICIO, Authorization: `Bearer ${SERVICIO}` },
  })
  const fila = ((await leer(u)) as Json[] | null)?.[0]
  return fila && fila.rol === 'admin' && fila.activo === true ? id : null
}

/** Pide tokens a Xero (código de autorización o renovación). */
export async function pedirToken(params: Record<string, string>) {
  const r = await fetch('https://identity.xero.com/connect/token', {
    method: 'POST', body: new URLSearchParams(params),
    headers: { Authorization: `Basic ${btoa(`${CLIENTE}:${SECRETO}`)}`, 'Content-Type': 'application/x-www-form-urlencoded' },
  })
  const datos = (await leer(r)) as Json | null
  if (!r.ok) throw new Error(textoDe(datos) || `Xero respondió ${r.status}`)
  return datos as { access_token: string; refresh_token: string; scope?: string }
}

export async function revocar(refresh: string) {
  await fetch('https://identity.xero.com/connect/revocation', {
    method: 'POST', body: new URLSearchParams({ token: refresh }),
    headers: { Authorization: `Basic ${btoa(`${CLIENTE}:${SECRETO}`)}`, 'Content-Type': 'application/x-www-form-urlencoded' },
  })
}

/** Token de acceso vigente: renueva con el token guardado y guarda el nuevo, porque Xero lo rota (R-73).
 *  Si la renovación falla, la conexión queda caída con el error. */
export async function acceso() {
  const cred = ((await rpc('xero_credencial')) as Json[] | null)?.[0]
  if (!cred) throw new Error('Xero no está conectado.')
  let t
  try {
    t = await pedirToken({ grant_type: 'refresh_token', refresh_token: String(cred.refresh_token) })
  } catch (e) {
    await rpc('xero_marcar_caida', { p_error: String((e as Error).message) })
    throw new Error(`La conexión con Xero se cayó: ${(e as Error).message}. Vuelve a conectar.`)
  }
  await rpc('xero_rotar', { p_refresh: t.refresh_token })
  return { token: t.access_token, tenant: String(cred.tenant_id) }
}

/** Llamada a la API de contabilidad de Xero. */
export async function xero(ruta: string, a: { token: string; tenant: string }, metodo = 'GET', cuerpo?: unknown) {
  const r = await fetch(`https://api.xero.com/api.xro/2.0/${ruta}`, {
    method: metodo, body: cuerpo === undefined ? undefined : JSON.stringify(cuerpo),
    headers: { Authorization: `Bearer ${a.token}`, 'xero-tenant-id': a.tenant, Accept: 'application/json', 'Content-Type': 'application/json' },
  })
  const datos = await leer(r)
  if (!r.ok) throw new Error(`Xero ${ruta}: ${textoDe(datos) || r.status}`)
  return datos as Json
}

/** R-74: adjunta un archivo de Storage (carpeta privada) a una factura o bill de Xero. */
export async function adjuntar(a: { token: string; tenant: string }, carpeta: string, ruta: string, invoiceId: string, nombre: string) {
  const f = await fetch(`${BASE}/storage/v1/object/${carpeta}/${ruta.split('/').map(encodeURIComponent).join('/')}`, {
    headers: { apikey: SERVICIO, Authorization: `Bearer ${SERVICIO}` },
  })
  if (!f.ok) throw new Error(`No se pudo leer el archivo guardado (${f.status})`)
  const bytes = new Uint8Array(await f.arrayBuffer())
  const r = await fetch(`https://api.xero.com/api.xro/2.0/Invoices/${invoiceId}/Attachments/${encodeURIComponent(nombre)}`, {
    method: 'PUT', body: bytes,
    headers: { Authorization: `Bearer ${a.token}`, 'xero-tenant-id': a.tenant, Accept: 'application/json',
      'Content-Type': f.headers.get('Content-Type') ?? 'application/pdf' },
  })
  if (!r.ok) throw new Error(`Xero adjunto: ${textoDe(await leer(r)) || r.status}`)
}

/** R-76: saldo de cada cuenta bancaria de Xero (informe de bancos al día de hoy en Lima, en moneda base) → xero_banco. */
export async function actualizarBancos(a: { token: string; tenant: string }) {
  const hoy = new Date(Date.now() - 5 * 3600000).toISOString().slice(0, 10)
  // Todo el plan de cuentas: los bancos para sus saldos y las demás para elegir la cuenta de cada gasto (R-77).
  const todas = ((await xero('Accounts', a)).Accounts ?? []) as Json[]
  await rpc('xero_cuentas_guardar', { p_cuentas: todas.filter((c) => c.Status === 'ACTIVE').map((c) => ({
    codigo: c.Code ?? '', nombre: c.Name, tipo: c.Type, clase: c.Class, impuesto: c.TaxType })) })
  const cuentas = todas.filter((c) => c.Type === 'BANK')
  const informe = ((await xero(`Reports/BankSummary?fromDate=${hoy}&toDate=${hoy}`, a)).Reports as Json[])?.[0] ?? {}
  type Fila = { RowType?: string; Cells?: { Value?: string; Attributes?: { Id?: string; Value?: string }[] }[]; Rows?: Fila[] }
  const filas = (informe.Rows ?? []) as Fila[]
  const titulos = filas.find((f) => f.RowType === 'Header')?.Cells?.map((c) => String(c.Value ?? '')) ?? []
  const iCierre = Math.max(titulos.findIndex((t) => /closing/i.test(t)), 0) || titulos.length - 1
  const saldo = new Map<string, number>()
  for (const f of filas.flatMap((s) => s.Rows ?? [])) {
    const id = f.Cells?.[0]?.Attributes?.find((x) => /account/i.test(String(x.Id)))?.Value
    const v = f.Cells?.[iCierre]?.Value
    if (f.RowType === 'Row' && id && v !== undefined) saldo.set(id, Number(String(v).replace(/,/g, '')))
  }
  const bancos = cuentas.map((c) => ({ account_id: c.AccountID, nombre: c.Name, codigo: c.Code ?? '', moneda: c.CurrencyCode,
    saldo: saldo.get(String(c.AccountID)) ?? 0 }))
  await rpc('xero_bancos_guardar', { p_bancos: bancos, p_al: hoy })
  return { cuentas: bancos.length, al: hoy }
}

export type PagoX = { pago: number; eliminar: boolean; xero_id: string | null; documento: number | null; documento_xero: string | null
  documento_estado: string | null; motivo: string | null; payment: Record<string, unknown> }

/** R-78: envía a Xero los cobros y pagos en cola (y elimina los anulados). Lo usan xero-sync y el botón de Integraciones. */
export async function procesarPagos(a: { token: string; tenant: string }) {
  const hechos = []
  for (const p of ((await rpc('xero_pagos_pendientes', { p_limite: 20 })) ?? []) as PagoX[]) {
    const guardar = (estado: string, xeroId: string | null, error: string | null) =>
      rpc('xero_pago_resultado', { p_pago: p.pago, p_estado: estado, p_xero_id: xeroId, p_error: error })
    try {
      if (p.eliminar) {               // anulado en el sistema: se elimina en Xero
        if (p.xero_id) await xero(`Payments/${p.xero_id}`, a, 'POST', { Status: 'DELETED' })
        await guardar('eliminado', null, null); hechos.push({ pago: p.pago, eliminado: true }); continue
      }
      if (p.motivo) { await guardar('pendiente', null, p.motivo); continue }
      if (p.documento_estado !== 'AUTHORISED' && p.documento_estado !== 'PAID') {
        // el documento estaba en borrador: se consulta si ya lo aprobaron en Xero
        const inv = ((await xero(`Invoices/${p.documento_xero}`, a)).Invoices as Record<string, string>[])?.[0]
        if (inv?.Status) await rpc('xero_documento_estado', { p_documento: p.documento, p_estado: inv.Status })
        if (inv?.Status !== 'AUTHORISED') { await guardar('pendiente', null, `su documento está en ${inv?.Status === 'DRAFT' ? 'borrador' : inv?.Status ?? '—'} en Xero: se envía al aprobarse`); continue }
      }
      // nada se envía dos veces: se busca antes por su referencia
      const ref = String(p.payment.Reference).replace(/"/g, '\\"')
      const previo = ((await xero(`Payments?where=${encodeURIComponent(`Reference=="${ref}" AND Status=="AUTHORISED"`)}`, a))
        .Payments as Record<string, string>[] ?? [])[0]
      if (!previo) {
        // R-78: el sistema y Xero pueden redondear distinto el IGV (por línea en Xero): si el cobro deja la factura con un
        // saldo de hasta 0.05 (o la pasa por eso), se envía por el saldo exacto de Xero, para que no quede 0.01 pendiente
        const inv = ((await xero(`Invoices/${p.documento_xero}`, a)).Invoices as Record<string, unknown>[])?.[0]
        const debe = Number(inv?.AmountDue), monto = Number(p.payment.Amount)
        if (Number.isFinite(debe) && debe > 0 && Math.abs(debe - monto) > 0.0001 && Math.abs(debe - monto) <= 0.05) p.payment.Amount = debe
      }
      const pago = previo ?? ((await xero('Payments', a, 'PUT', { Payments: [p.payment] })).Payments as Record<string, string>[])[0]
      await guardar('enviado', pago.PaymentID, null)
      hechos.push({ pago: p.pago, xero: pago.PaymentID })
    } catch (e) {
      await guardar('error', null, (e as Error).message || textoDe(e))
      hechos.push({ pago: p.pago, error: (e as Error).message })
    }
  }
  // R-78: la constancia de un pago a proveedor se adjunta a su bill (Xero no admite adjuntos en el pago)
  for (const x of ((await rpc('xero_pago_adjuntos_pendientes', { p_limite: 10 })) ?? []) as
         { pago: number; xero_id: string; ruta: string; carpeta: string; nombre: string }[]) {
    try {
      await adjuntar(a, x.carpeta, x.ruta, x.xero_id, x.nombre)
      await rpc('xero_pago_adjunto_resultado', { p_pago: x.pago, p_ruta: x.ruta, p_ok: true, p_error: null })
      hechos.push({ pago: x.pago, constancia: x.nombre })
    } catch (e) {
      await rpc('xero_pago_adjunto_resultado', { p_pago: x.pago, p_ruta: x.ruta, p_ok: false, p_error: (e as Error).message })
      hechos.push({ pago: x.pago, error_constancia: (e as Error).message })
    }
  }
  return hechos
}

/** R-74/R-77/R-81: lo anulado en el sistema se anula en Xero (después de eliminar sus pagos): un borrador se elimina,
 *  uno aprobado se anula (Void). Si en Xero ya tiene pagos que el sistema no conoce, queda el error para revisarlo. */
export async function procesarAnulaciones(a: { token: string; tenant: string }) {
  const hechos = []
  for (const d of ((await rpc('xero_anulaciones_pendientes', { p_limite: 10 })) ?? []) as { documento: number; xero_id: string; numero: string }[]) {
    try {
      const inv = ((await xero(`Invoices/${d.xero_id}`, a)).Invoices as Record<string, string>[])?.[0]
      let estado = inv?.Status ?? 'DELETED'
      if (estado === 'DRAFT' || estado === 'SUBMITTED' || estado === 'AUTHORISED') {
        const nuevo = estado === 'AUTHORISED' ? 'VOIDED' : 'DELETED'
        await xero('Invoices', a, 'POST', { Invoices: [{ InvoiceID: d.xero_id, Status: nuevo }] })
        estado = nuevo
      } else if (estado === 'PAID') {
        throw new Error(`${d.numero} tiene pagos en Xero; elimínalos allá o anúlalos en el sistema primero`)
      }
      await rpc('xero_anulacion_resultado', { p_documento: d.documento, p_ok: true, p_estado: estado, p_error: null })
      hechos.push({ documento: d.documento, anulado: estado })
    } catch (e) {
      await rpc('xero_anulacion_resultado', { p_documento: d.documento, p_ok: false, p_estado: null, p_error: (e as Error).message })
      hechos.push({ documento: d.documento, error_anular: (e as Error).message })
    }
  }
  return hechos
}
