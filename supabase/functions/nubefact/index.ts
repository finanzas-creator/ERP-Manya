// R-86: facturación electrónica con Nubefact (formato TXT del manual de integración).
// POST { accion: 'emitir', empresa, tipo, serie, cuotas, montos, descripciones, fecha_limite, pct_detraccion, razon_social }
//      → la base crea el comprobante y su TXT (nubefact_preparar); se envía a Nubefact con la ruta y el token de la
//        empresa (secretos NUBEFACT_RUTA_<RUC> y NUBEFACT_TOKEN_<RUC>); se guardan su PDF y XML y el resultado.
// POST { accion: 'probar', empresa } → (Administrador) consulta un número que no existe: si Nubefact responde "no existe",
//        la ruta y el token funcionan. No emite nada.
// POST { accion: 'verificar', comprobante } → un comprobante que quedó pendiente (sin respuesta): se consulta en
//        Nubefact y, si no existe allá, se vuelve a enviar el mismo TXT (nunca se emite dos veces).
// Todo con la sesión del usuario: la base valida su rol y la bitácora registra quién emitió.
import { ANON, BASE, CORS, administrador, fallo, responder } from '../_shared/xero.ts'

type Resp = Record<string, string>

// Respuesta TXT de Nubefact: una fila "campo|valor|" por línea.
function leerTxt(t: string): Resp {
  const r: Resp = {}
  for (const linea of t.split(/\r?\n/)) {
    const i = linea.indexOf('|')
    if (i > 0) r[linea.slice(0, i).trim()] = linea.slice(i + 1).replace(/\|\s*$/, '')
  }
  return r
}

function credenciales(ruc: string) {
  const ruta = Deno.env.get(`NUBEFACT_RUTA_${ruc}`) ?? ''
  const token = Deno.env.get(`NUBEFACT_TOKEN_${ruc}`) ?? ''
  return ruta && token ? { ruta, token } : null
}

// El manual pide el token en "Authorization"; si la cuenta lo exige con el formato "Token token=…", se reintenta así.
async function enviar(c: { ruta: string; token: string }, txt: string): Promise<Resp> {
  for (const auth of [c.token, `Token token="${c.token}"`]) {
    const r = await fetch(c.ruta, { method: 'POST', body: txt, headers: { Authorization: auth, 'Content-Type': 'text/plain; charset=utf-8' } })
    const cuerpo = await r.text()
    const d = leerTxt(cuerpo)
    if (r.status >= 500 && !d.errors) throw new Error(`Nubefact respondió ${r.status}`)
    if (d.codigo === '10' && auth === c.token) continue   // token no reconocido en este formato: probar el otro
    if (!d.errors && !d.enlace && !d.numero) throw new Error(`Respuesta de Nubefact no reconocida (${r.status}): ${cuerpo.slice(0, 200)}`)
    return d
  }
  return { errors: 'No se pudo autenticar con Nubefact: revisa la ruta y el token', codigo: '10' }
}

async function rpcUsuario(token: string, fn: string, args: Record<string, unknown>) {
  const r = await fetch(`${BASE}/rest/v1/rpc/${fn}`, {
    method: 'POST', body: JSON.stringify(args),
    headers: { apikey: ANON, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
  })
  const t = await r.text()
  let d: unknown = null
  try { d = t ? JSON.parse(t) : null } catch { d = t }
  if (!r.ok) throw new Error(String((d as { message?: string })?.message ?? t ?? r.status))
  return d
}

async function leerTabla(token: string, consulta: string) {
  const r = await fetch(`${BASE}/rest/v1/${consulta}`, { headers: { apikey: ANON, Authorization: `Bearer ${token}` } })
  if (!r.ok) throw new Error(`No se pudo leer: ${await r.text()}`)
  return (await r.json()) as Record<string, unknown>[]
}

// Descarga un archivo de Nubefact y lo guarda en la carpeta privada de comprobantes (R-74: el PDF va solo a Xero).
async function guardar(token: string, url: string | undefined, ruta: string, tipo: string) {
  if (!url) return null
  const r = await fetch(url)
  if (!r.ok) return null
  const s = await fetch(`${BASE}/storage/v1/object/comprobantes/${ruta}`, {
    method: 'POST', body: await r.arrayBuffer(),
    headers: { apikey: ANON, Authorization: `Bearer ${token}`, 'Content-Type': tipo },
  })
  return s.ok ? ruta : null
}

const sinArchivos = (d: Resp) => Object.fromEntries(Object.entries(d).filter(([k]) => !k.endsWith('_base64')))

// Registra lo que respondió Nubefact: emitido (con PDF y XML) o rechazado (se anula, R-86).
async function registrar(token: string, cid: string, ruc: string, serieNumero: string, d: Resp) {
  if (d.errors) {
    await rpcUsuario(token, 'nubefact_resultado', { p_comprobante: cid, p_ok: false, p_respuesta: sinArchivos(d),
      p_error: `${d.errors}${d.codigo ? ` (código ${d.codigo})` : ''}` })
    return { emitido: false, error: d.errors, codigo: d.codigo }
  }
  const base = `${ruc}/${serieNumero}/${Date.now()}-${serieNumero}`
  const pdf = await guardar(token, d.enlace_del_pdf || (d.enlace ? `${d.enlace}.pdf` : undefined), `${base}.pdf`, 'application/pdf')
  const xml = await guardar(token, d.enlace_del_xml, `${base}.xml`, 'application/xml')
  await rpcUsuario(token, 'nubefact_resultado', { p_comprobante: cid, p_ok: true, p_respuesta: sinArchivos(d), p_error: null,
    p_pdf: pdf, p_xml: xml })
  return { emitido: true, serie_numero: serieNumero, enlace: d.enlace, aceptada_por_sunat: d.aceptada_por_sunat === 'true',
    sunat: d.sunat_description || null, pdf: !!pdf }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS })
  if (req.method !== 'POST') return fallo('Método no permitido', 405)
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '')
  if (!token) return fallo('Sin sesión', 401)
  const p = (await req.json().catch(() => ({}))) as Record<string, unknown>

  try {
    if (p.accion === 'emitir') {
      const ruc = String((await leerTabla(token, `empresa?id=eq.${Number(p.empresa)}&select=ruc`))[0]?.ruc ?? '')
      const c = credenciales(ruc)
      if (!c) return fallo(`Nubefact no está conectado para esta empresa: faltan los secretos NUBEFACT_RUTA_${ruc} y NUBEFACT_TOKEN_${ruc} en Supabase.`)
      const prep = await rpcUsuario(token, 'nubefact_preparar', {
        p_empresa: p.empresa, p_tipo: p.tipo, p_serie: p.serie, p_cuotas: p.cuotas, p_montos: p.montos ?? null,
        p_descripciones: p.descripciones ?? null, p_fecha_limite: p.fecha_limite ?? null,
        p_pct_detraccion: p.pct_detraccion ?? null, p_razon_social: p.razon_social ?? null,
      }) as { comprobante: string; ruc: string; serie_numero: string; txt: string }
      let d: Resp
      try { d = await enviar(c, prep.txt) } catch (e) {
        // sin respuesta: queda pendiente; se verifica en Nubefact antes de reintentar (R-86)
        return responder({ pendiente: true, comprobante: prep.comprobante, serie_numero: prep.serie_numero, error: (e as Error).message })
      }
      if (d.codigo === '23') d = await enviar(c, `operacion|consultar_comprobante|\n${consultaDe(prep.txt)}`)   // ya existía: se toma
      return responder({ comprobante: prep.comprobante, ...(await registrar(token, prep.comprobante, ruc, prep.serie_numero, d)) })
    }

    if (p.accion === 'probar') {
      if (!(await administrador(req))) return fallo('R-80: solo el Administrador prueba la conexión.', 403)
      const ruc = String((await leerTabla(token, `empresa?id=eq.${Number(p.empresa)}&select=ruc`))[0]?.ruc ?? '')
      const c = credenciales(ruc)
      if (!c) return responder({ conectado: false, mensaje: `Faltan los secretos NUBEFACT_RUTA_${ruc} y NUBEFACT_TOKEN_${ruc} en Supabase.` })
      const d = await enviar(c, 'operacion|consultar_comprobante|\ntipo_de_comprobante|1|\nserie|F001|\nnumero|99999999|')
      const ok = d.codigo === '24' || !!d.enlace
      return responder({ conectado: ok, mensaje: ok ? 'Conexión correcta: Nubefact reconoce la ruta y el token.' : `Nubefact respondió: ${d.errors ?? 'sin detalle'} (código ${d.codigo ?? '—'})` })
    }

    if (p.accion === 'verificar') {
      const fila = (await leerTabla(token, `comprobante?id=eq.${String(p.comprobante)}&select=id,serie_numero,nubefact_estado,nubefact_envio,empresa:empresa_id(ruc)`))[0]
      if (!fila || fila.nubefact_estado !== 'pendiente') return fallo('El comprobante no está pendiente en Nubefact.')
      const ruc = String((fila.empresa as { ruc?: string })?.ruc ?? '')
      const c = credenciales(ruc)
      if (!c) return fallo(`Faltan los secretos de Nubefact de la empresa (${ruc}).`)
      const envio = String(fila.nubefact_envio)
      let d = await enviar(c, `operacion|consultar_comprobante|\n${consultaDe(envio)}`)
      if (d.codigo === '24') d = await enviar(c, envio)          // no llegó a Nubefact: se envía el mismo TXT
      return responder({ comprobante: fila.id, ...(await registrar(token, String(fila.id), ruc, String(fila.serie_numero), d)) })
    }
    return fallo('Acción desconocida.')
  } catch (e) {
    return fallo((e as Error).message, 502)
  }
})

// Las tres filas que identifican al comprobante, tomadas del TXT enviado.
function consultaDe(txt: string) {
  return txt.split('\n').filter((l) => /^(tipo_de_comprobante|serie|numero)\|/.test(l)).join('\n')
}
