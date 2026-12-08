// R-73: Xero vuelve aquí después de que el Administrador autoriza (dirección de retorno registrada en la
// app de Xero). Se publica sin verificar sesión: lo que la protege es el "state" de un solo uso que
// creó un Administrador (xero_consumir_state). Cambia el código por tokens, guarda la organización y el
// token de renovación (cifrado) y devuelve a la app.
import { RETORNO, pedirToken, rpc } from '../_shared/xero.ts'

const html = (texto: string, estado = 400) => new Response(
  `<!doctype html><meta charset="utf-8"><title>Xero</title><p style="font:16px system-ui;margin:40px">${texto}</p>`,
  { status: estado, headers: { 'Content-Type': 'text/html; charset=utf-8' } })

Deno.serve(async (req) => {
  const q = new URL(req.url).searchParams
  const fila = ((await rpc('xero_consumir_state', { p_state: q.get('state') ?? '' }).catch(() => [])) as Record<string, unknown>[])?.[0]
  if (!fila) return html('Este enlace de conexión venció o ya se usó. Vuelve a la app y pulsa <b>Conectar Xero</b> otra vez.')
  const volver = (resultado: string, detalle = '') => Response.redirect(
    `${fila.volver}/configuracion?xero=${resultado}${detalle ? `&detalle=${encodeURIComponent(detalle.slice(0, 200))}` : ''}`, 302)

  if (q.get('error')) return volver('error', q.get('error_description') ?? q.get('error') ?? '')
  try {
    const t = await pedirToken({ grant_type: 'authorization_code', code: q.get('code') ?? '', redirect_uri: RETORNO })
    const r = await fetch('https://api.xero.com/connections', { headers: { Authorization: `Bearer ${t.access_token}` } })
    const orgs = ((await r.json()) as Record<string, string>[])
      .filter((c) => c.tenantType === 'ORGANISATION')
      .sort((a, b) => String(b.createdDateUtc).localeCompare(String(a.createdDateUtc)))   // la recién autorizada
    if (!orgs.length) return volver('error', 'No se autorizó ninguna organización.')
    await rpc('xero_guardar_conexion', {
      p_tenant: orgs[0].tenantId, p_organizacion: orgs[0].tenantName, p_usuario: fila.usuario_id,
      p_refresh: t.refresh_token, p_scopes: t.scope ?? null,
    })
    return volver('ok')
  } catch (e) {
    return volver('error', (e as Error).message)
  }
})
