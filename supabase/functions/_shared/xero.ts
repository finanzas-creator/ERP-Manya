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

/** Las páginas de una lista de Xero con solo lo cambiado desde `desde` (If-Modified-Since); cada página se entrega
 *  a `cada` apenas llega. Devuelve cuántos registros hubo. */
async function paginas(ruta: string, clave: string, a: { token: string; tenant: string }, desde: string | null,
  cada: (lista: Json[]) => Promise<void>) {
  let n = 0
  for (let page = 1; page <= 500; page++) {
    const r = await fetch(`https://api.xero.com/api.xro/2.0/${ruta}${ruta.includes('?') ? '&' : '?'}page=${page}`, {
      headers: { Authorization: `Bearer ${a.token}`, 'xero-tenant-id': a.tenant, Accept: 'application/json',
        ...(desde ? { 'If-Modified-Since': desde.slice(0, 19) } : {}) },
    })
    if (r.status === 304) break
    const j = (await leer(r)) as Json
    if (!r.ok) throw new Error(`Xero ${ruta}: ${textoDe(j) || r.status}`)
    const lista = (j?.[clave] ?? []) as Json[]
    if (lista.length) await cada(lista)
    n += lista.length
    if (lista.length < 100) break
  }
  return n
}
const fechaXero = (v: unknown) => { const m = /Date\((\d+)/.exec(String(v ?? '')); return m ? new Date(Number(m[1])).toISOString().slice(0, 10) : null }
// Cobros y pagos que hacen ENTRAR dinero a la cuenta; los demás tipos lo sacan.
const PAGOS_QUE_ENTRAN = ['ACCRECPAYMENT', 'APCREDITPAYMENT', 'APOVERPAYMENTPAYMENT', 'APPREPAYMENTPAYMENT']

/** R-76: movimientos de una cuenta en otra moneda (en la moneda de la cuenta), solo lo cambiado desde la última vez.
 *  Cada página se guarda al llegar; el corte se marca al terminar la cuenta (si algo se corta, se retoma). */
async function movimientosDivisa(a: { token: string; tenant: string }, cuenta: string, desde: string | null) {
  const inicio = new Date().toISOString()
  const guardar = (movs: unknown[]) => rpc('xero_banco_movs_guardar', { p_account: cuenta, p_movs: movs, p_hasta: null }).then(() => {})
  const transacciones = await paginas(`BankTransactions?where=${encodeURIComponent(`BankAccount.AccountID=guid("${cuenta}")`)}`, 'BankTransactions', a, desde,
    (tx) => guardar(tx.map((t) => ({ origen: 'transaccion', xero_id: t.BankTransactionID, fecha: fechaXero(t.Date),
      monto: (String(t.Type).startsWith('RECEIVE') ? 1 : -1) * Number(t.Total ?? 0), vigente: t.Status === 'AUTHORISED',
      tipo: t.Type, moneda_doc: t.CurrencyCode, monto_doc: t.Total }))))
  const pagos = await paginas(`Payments?where=${encodeURIComponent(`Account.AccountID=guid("${cuenta}")`)}`, 'Payments', a, desde,
    (ps) => guardar(ps.map((p) => ({ origen: 'pago', xero_id: p.PaymentID, fecha: fechaXero(p.Date),
      monto: (PAGOS_QUE_ENTRAN.includes(String(p.PaymentType)) ? 1 : -1) * Number(p.BankAmount ?? p.Amount ?? 0),
      vigente: p.Status === 'AUTHORISED', tipo: p.PaymentType,
      moneda_doc: (p.Invoice as Json | undefined)?.CurrencyCode ?? (p.CreditNote as Json | undefined)?.CurrencyCode ?? null,
      monto_doc: p.Amount, con_banco: p.BankAmount !== undefined }))))
  await rpc('xero_banco_movs_guardar', { p_account: cuenta, p_movs: [], p_hasta: inicio })
  return { cuenta, transacciones, pagos }
}

/** R-76: saldo de cada cuenta bancaria de Xero (informe de bancos al día de hoy en Lima) → xero_banco. */
export async function actualizarBancos(a: { token: string; tenant: string }) {
  const hoy = new Date(Date.now() - 5 * 3600000).toISOString().slice(0, 10)
  const cuentas = ((await xero(`Accounts?where=${encodeURIComponent('Type=="BANK"')}`, a)).Accounts ?? []) as Json[]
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
  // El informe da todo en moneda base: las cuentas elegidas en otra moneda se arman con sus movimientos.
  const divisa = ((await rpc('xero_bancos_divisa')) ?? []) as { account_id: string; desde: string | null }[]
  const detalle = []
  for (const d of divisa) {
    try { detalle.push(await movimientosDivisa(a, d.account_id, d.desde)) }
    catch (e) { detalle.push({ cuenta: d.account_id, error: (e as Error).message }) }
  }
  return { cuentas: bancos.length, al: hoy, divisa: detalle }
}
