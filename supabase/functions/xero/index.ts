// R-73: conexión con Xero desde la app (solo el Administrador).
// POST { accion: 'iniciar' }      → dirección de autorización de Xero (vuelve por xero-callback)
// POST { accion: 'probar' }       → consulta la organización conectada en Xero
// POST { accion: 'desconectar' }  → revoca el token en Xero y lo borra
// POST { accion: 'bancos' }       → trae ahora los saldos de las cuentas bancarias (R-76)
import { CORS, RETORNO, SCOPES, acceso, actualizarBancos, administrador, configurado, fallo, procesarAnulaciones, procesarPagos, responder, revocar, rpc, xero } from '../_shared/xero.ts'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return fallo('Método no permitido', 405)
  const quien = await administrador(req)
  if (!quien) return fallo('R-80: solo un Administrador gestiona la conexión con Xero.', 403)
  if (!configurado()) return fallo('Faltan los secretos XERO_CLIENT_ID y XERO_CLIENT_SECRET en las funciones del servidor.', 500)
  const p = (await req.json().catch(() => ({}))) as Record<string, unknown>

  try {
    if (p.accion === 'iniciar') {
      const volver = req.headers.get('Origin') ?? ''
      if (!/^https?:\/\//.test(volver)) return fallo('No se reconoce la dirección de la app.')
      const state = crypto.randomUUID() + crypto.randomUUID()
      await rpc('xero_iniciar', { p_state: state, p_usuario: quien, p_volver: volver })
      const url = new URL('https://login.xero.com/identity/connect/authorize')
      url.search = new URLSearchParams({
        response_type: 'code', client_id: Deno.env.get('XERO_CLIENT_ID') ?? '', redirect_uri: RETORNO, scope: SCOPES, state,
      }).toString()
      return responder({ url: url.toString() })
    }
    if (p.accion === 'probar') {
      const org = (await xero('Organisation', await acceso())).Organisations as Record<string, unknown>[]
      const o = org?.[0] ?? {}
      return responder({ organizacion: o.Name, moneda: o.BaseCurrency, pais: o.CountryCode })
    }
    // R-76/R-78: saldos ahora y, de paso, revisa si aprobaron documentos en Xero y envía sus cobros y pagos
    if (p.accion === 'bancos') { const a = await acceso(); return responder({ ...(await actualizarBancos(a)), pagos: await procesarPagos(a), anulados: await procesarAnulaciones(a) }) }
    if (p.accion === 'desconectar') {
      const cred = ((await rpc('xero_credencial')) as Record<string, unknown>[] | null)?.[0]
      if (cred) await revocar(String(cred.refresh_token)).catch(() => {})
      await rpc('xero_desconectar')
      return responder({ desconectado: true })
    }
    return fallo('Acción desconocida.')
  } catch (e) {
    return fallo((e as Error).message, 502)
  }
})
