// R-72: escribe en el sheet espejo lo que se registró en el sistema, en segundos.
// La llama la base en cuanto algo entra a la cola (y cada minuto si quedó algo), con el token de Vault.
// El plan (qué celdas, qué fila, qué se espera leer) lo arma la base (sheet_planear, migración 047); aquí
// solo se habla con Google usando la cuenta de servicio (secreto GOOGLE_SERVICE_ACCOUNT), se confirma y se
// verifica releyendo el sheet.
import { responder, rpc } from '../_shared/xero.ts'

type Plan = { spreadsheet_id: string; requests: unknown[]; rangos: string[]; asignaciones: unknown[]; sin_cambio: unknown[]; avisos: string[] }

const b64url = (b: ArrayBuffer | Uint8Array | string) => {
  const bytes = typeof b === 'string' ? new TextEncoder().encode(b) : new Uint8Array(b as ArrayBuffer)
  let s = ''
  for (const x of bytes) s += String.fromCharCode(x)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

/** Token de acceso de Google con la cuenta de servicio (JWT firmado RS256). */
async function tokenGoogle(): Promise<string> {
  const cuenta = JSON.parse(Deno.env.get('GOOGLE_SERVICE_ACCOUNT') ?? 'null')
  if (!cuenta?.client_email || !cuenta?.private_key) throw new Error('Falta el secreto GOOGLE_SERVICE_ACCOUNT (cuenta de servicio de Google)')
  const der = Uint8Array.from(atob(String(cuenta.private_key).replace(/-----[^-]+-----/g, '').replace(/\s/g, '')), (c) => c.charCodeAt(0))
  const llave = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'])
  const ahora = Math.floor(Date.now() / 1000)
  const cuerpo = `${b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))}.${b64url(JSON.stringify({
    iss: cuenta.client_email, scope: 'https://www.googleapis.com/auth/spreadsheets',
    aud: 'https://oauth2.googleapis.com/token', iat: ahora, exp: ahora + 3600,
  }))}`
  const firma = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', llave, new TextEncoder().encode(cuerpo))
  const r = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${cuerpo}.${b64url(firma)}` }),
  })
  const j = await r.json()
  if (!r.ok) throw new Error(`Google no dio acceso: ${j.error_description ?? j.error ?? r.status}`)
  return j.access_token
}

async function google(token: string, ruta: string, metodo = 'GET', cuerpo?: unknown) {
  const r = await fetch(`https://sheets.googleapis.com/v4/spreadsheets/${ruta}`, {
    method: metodo, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: cuerpo ? JSON.stringify(cuerpo) : undefined,
  })
  const j = await r.json()
  if (!r.ok) throw new Error(`Google Sheets: ${j.error?.message ?? r.status}`)
  return j
}

/** Hojas (sheetId) que toca un lote de cambios. */
function hojasDe(x: unknown, s = new Set<number>()): Set<number> {
  if (Array.isArray(x)) x.forEach((y) => hojasDe(y, s))
  else if (x && typeof x === 'object')
    for (const [k, v] of Object.entries(x)) { if (k === 'sheetId' && typeof v === 'number') s.add(v); else hojasDe(v, s) }
  return s
}

type Filtro = { range: Record<string, number>; filterSpecs?: { filterCriteria?: object }[]; criteria?: Record<string, object> }

/** Un filtro sin criterios (solo el embudo puesto) no oculta nada: se deja como está. */
const ocultaFilas = (f: Filtro) => [...(f.filterSpecs ?? []).map((x) => x.filterCriteria ?? {}), ...Object.values(f.criteria ?? {})]
  .some((c) => Object.keys(c).length > 0)

/** R-72: un filtro de la pestaña (no una vista de filtro) oculta filas y Google rechaza copiar formato y fórmulas sobre
 *  ellas. Se quita para escribir y se vuelve a poner igual (mismos criterios, sin reordenar), en el mismo lote: Google
 *  aplica todo o nada. Su rango queda abierto hacia abajo para que cubra también las filas nuevas. */
async function conFiltros(token: string, id: string, requests: unknown[]) {
  const hojas = hojasDe(requests)
  const meta = await google(token, `${id}?fields=${encodeURIComponent('sheets(properties(sheetId,title),basicFilter)')}`)
  const conFiltro = ((meta.sheets ?? []) as { properties: { sheetId: number; title: string }; basicFilter?: Filtro }[])
    .filter((h) => h.basicFilter && hojas.has(h.properties.sheetId) && ocultaFilas(h.basicFilter))
  if (!conFiltro.length) return { requests, filtros: [] as string[] }
  const quitar = conFiltro.map((h) => ({ clearBasicFilter: { sheetId: h.properties.sheetId } }))
  const poner = conFiltro.map((h) => {
    const { endRowIndex: _fin, ...rango } = h.basicFilter!.range
    const criterios = h.basicFilter!.filterSpecs ? { filterSpecs: h.basicFilter!.filterSpecs }
      : h.basicFilter!.criteria ? { criteria: h.basicFilter!.criteria } : {}
    return { setBasicFilter: { filter: { range: rango, ...criterios } } }
  })
  return { requests: [...quitar, ...requests, ...poner], filtros: conFiltro.map((h) => h.properties.title) }
}

type Asignacion = { tabla: string; hoja: string; fila: number; anulado: boolean; antes?: string | null }
const normal = (x: unknown) => String(x ?? '').toLowerCase().replace(/\s/g, '')

/** R-72: antes de eliminar la fila de un registro anulado se lee su columna A: debe ser el ID de ese registro. Si no
 *  lo es (alguien movió o borró filas a mano), no se escribe ni se borra nada y queda el aviso para revisarlo. */
async function revisarAntesDeBorrar(token: string, plan: Plan) {
  const borrar = (plan.asignaciones as Asignacion[]).filter((a) => a.anulado)
  if (!borrar.length) return
  const q = borrar.map((a) => `ranges=${encodeURIComponent(`'${a.hoja}'!A${a.fila}`)}`).join('&')
  const leido = await google(token, `${plan.spreadsheet_id}/values:batchGet?${q}&valueRenderOption=FORMATTED_VALUE`)
  const distintos = borrar.map((a, i) => ({ a, dice: leido.valueRanges?.[i]?.values?.[0]?.[0] ?? '' }))
    .filter(({ a, dice }) => !a.antes || normal(dice) !== normal(a.antes))
    .map(({ a, dice }) => `${a.hoja} fila ${a.fila}: se esperaba "${a.antes ?? '(sin ID)'}" y dice "${dice}"`)
  if (distintos.length) throw new Error(`No se borra ninguna fila: ${distintos.join(' · ')} (¿se movieron filas a mano?)`)
}

Deno.serve(async (req) => {
  const sync = req.headers.get('x-sync-token') ?? ''
  if (!sync || (await rpc('xero_sync_autorizado', { p_token: sync })) !== true) return responder({ error: 'No autorizado' }, 401)
  if ((await rpc('sheet_tomar_turno')) !== true) return responder({ ocupado: true })  // ya hay un escritor trabajando
  const hechos = []
  try {
    let token = ''
    for (let vuelta = 0; vuelta < 10; vuelta++) {           // lo que entre mientras se escribe se toma en la siguiente vuelta
      const plan = (await rpc('sheet_planear', { p_limite: 40 })) as Plan | null
      if (!plan) break
      if (!plan.asignaciones.length && !plan.sin_cambio.length) { hechos.push({ avisos: plan.avisos }); break }  // solo avisos: quedan para revisar
      token ||= await tokenGoogle()
      try {
        if (plan.requests.length) {
          await revisarAntesDeBorrar(token, plan)
          const lote = await conFiltros(token, plan.spreadsheet_id, plan.requests)
          await google(token, `${plan.spreadsheet_id}:batchUpdate`, 'POST', { requests: lote.requests })
          // queda en la bitácora (Integraciones → Sheet espejo) para que se sepa que la pestaña tenía un filtro
          for (const t of lote.filtros) plan.avisos.push(`"${t}" tenía un filtro: se quitó para escribir y se volvió a poner igual`)
        }
      } catch (e) {
        await rpc('sheet_registrar_error', { p_detalle: { error: (e as Error).message, registros: plan.asignaciones.length } })
        throw e
      }
      await rpc('sheet_confirmar', { p_plan: plan })
      const filas: Record<string, unknown[]> = {}
      if (plan.rangos.length) {
        const q = plan.rangos.map((r) => `ranges=${encodeURIComponent(r)}`).join('&')
        const leido = await google(token, `${plan.spreadsheet_id}/values:batchGet?${q}&valueRenderOption=UNFORMATTED_VALUE&dateTimeRenderOption=SERIAL_NUMBER`)
        ;(leido.valueRanges ?? []).forEach((vr: { values?: unknown[][] }, i: number) => {
          const m = /^'(.+)'!A(\d+):/.exec(plan.rangos[i])
          if (m) filas[`${m[1]}!${m[2]}`] = vr.values?.[0] ?? []
        })
      }
      const v = (await rpc('sheet_verificar', { p_plan: plan, p_filas: filas })) as { ok: boolean; filas: number; errores: string[] }
      hechos.push({ filas: v.filas, ok: v.ok })
      if (!v.ok) return responder({ hechos, error: 'La verificación encontró diferencias', errores: v.errores.slice(0, 10) }, 500)
    }
    return responder({ hechos })
  } catch (e) {
    return responder({ hechos, error: (e as Error).message }, 502)
  } finally {
    await rpc('sheet_soltar_turno')
  }
})
