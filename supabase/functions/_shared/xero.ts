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
