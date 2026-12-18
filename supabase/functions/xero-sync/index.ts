// R-74: lleva a Xero las facturas emitidas que la base dejó pendientes (xero_facturas_pendientes).
// También adjunta a cada factura de Xero el PDF del comprobante (R-74) y, con { accion: 'bancos' }, trae los
// saldos de las cuentas bancarias (R-76, cada hora).
// La llama la base cada minuto si hay pendientes (pg_cron + pg_net, D-34) con el token guardado en Vault;
// se publica sin sesión y se protege con ese token. La base arma cada factura; aquí solo se resuelve el
// contacto en Xero, se envía y se guarda el resultado. Nada se envía dos veces: antes de crear se busca
// la factura por su número.
import { acceso, actualizarBancos, adjuntar, procesarAnulaciones, procesarPagos, responder, rpc, textoDe, xero, type PagoX } from '../_shared/xero.ts'

type Acceso = { token: string; tenant: string }
type Adjunto = { documento: number; xero_id: string; ruta: string; nombre: string; carpeta: string }
type Doc = { documento: number; ruc: string | null; contacto: string; sin_cuenta: string | null; factura: Record<string, unknown> }
type Nota = { nota: number; ruc: string | null; contacto: string; factura_xero_id: string | null; total: number; credito: Record<string, unknown> }
const comillas = (t: string) => t.replace(/"/g, '\\"')
/** Contacto de Xero del receptor: por RUC (o nombre) en la memoria de la base, luego en Xero; si no existe, se crea. */
async function contacto(a: Acceso, ruc: string | null, nombre: string) {
  const clave = ruc ? `ruc:${ruc}` : `nombre:${nombre.trim().toLowerCase()}`
  const guardado = await rpc('xero_contacto_buscar', { p_clave: clave })
  if (guardado) return String(guardado)
  const buscar = async (filtro: string) =>
    ((await xero(`Contacts?where=${encodeURIComponent(filtro)}`, a)).Contacts as Record<string, string>[] ?? [])[0]?.ContactID
  let id = (ruc ? await buscar(`TaxNumber=="${comillas(ruc)}"`) : undefined) ?? await buscar(`Name=="${comillas(nombre.trim())}"`)
  if (!id) {
    const r = await xero('Contacts', a, 'POST', { Contacts: [{ Name: nombre.trim(), ...(ruc ? { TaxNumber: ruc } : {}) }] })
    id = (r.Contacts as Record<string, string>[])[0].ContactID
  }
  await rpc('xero_contacto_guardar', { p_clave: clave, p_contact: id })
  return id
}

Deno.serve(async (req) => {
  const token = req.headers.get('x-sync-token') ?? ''
  if (!token || (await rpc('xero_sync_autorizado', { p_token: token })) !== true) return responder({ error: 'No autorizado' }, 401)
  const p = (await req.json().catch(() => ({}))) as Record<string, unknown>
  if (p.accion === 'bancos') {
    // cada hora: saldos de bancos y los pagos que esperaban (p. ej. un borrador que se aprobó en Xero)
    try { const a = await acceso(); return responder({ ...(await actualizarBancos(a)), pagos: await procesarPagos(a), anulados: await procesarAnulaciones(a) }) }
    catch (e) { return responder({ error: (e as Error).message }, 502) }
  }
  // Facturas emitidas (R-74) y bills de comprobantes recibidos aprobados (R-77): la misma cola y el mismo envío.
  const docs = [...((await rpc('xero_facturas_pendientes', { p_limite: 10 })) ?? []) as Doc[],
                ...((await rpc('xero_bills_pendientes', { p_limite: 10 })) ?? []) as Doc[]]
  const adjuntos = ((await rpc('xero_adjuntos_pendientes', { p_limite: 10 })) ?? []) as Adjunto[]
  const hayPagos = ((await rpc('xero_pagos_pendientes', { p_limite: 1 })) ?? []) as PagoX[]
  const hayAnulaciones = ((await rpc('xero_anulaciones_pendientes', { p_limite: 1 })) ?? []) as unknown[]
  const hayConstancias = ((await rpc('xero_pago_adjuntos_pendientes', { p_limite: 1 })) ?? []) as unknown[]
  const notas = ((await rpc('xero_notas_pendientes', { p_limite: 10 })) ?? []) as Nota[]   // R-90
  const notasAnular = ((await rpc('xero_notas_por_anular', { p_limite: 10 })) ?? []) as { nota: number; xero_id: string; numero: string }[]
  if (!docs.length && !adjuntos.length && !hayPagos.length && !hayAnulaciones.length && !hayConstancias.length && !notas.length && !notasAnular.length)
    return responder({ procesados: 0 })

  let a: Acceso
  try { a = await acceso() } catch (e) {
    for (const d of docs) await rpc('xero_documento_resultado', { p_documento: d.documento, p_ok: false, p_xero_id: null, p_numero: null, p_estado: null, p_error: (e as Error).message })
    return responder({ error: (e as Error).message }, 502)
  }
  const resultado = []
  for (const d of docs) {
    try {
      if (d.sin_cuenta) throw new Error(`Falta la cuenta de ingreso de Xero para: ${d.sin_cuenta} (Configuración → Integraciones).`)
      const numero = String(d.factura.InvoiceNumber)
      const tipo = String(d.factura.Type)
      const contactId = await contacto(a, d.ruc, d.contacto)
      // nada se envía dos veces: se busca antes por número (en los bills, el número es del proveedor)
      const filtro = `Type=="${tipo}" AND InvoiceNumber=="${comillas(numero)}"` + (tipo === 'ACCPAY' ? ` AND Contact.ContactID==guid("${contactId}")` : '')
      const previa = ((await xero(`Invoices?where=${encodeURIComponent(filtro)}`, a))
        .Invoices as Record<string, string>[] ?? []).find((i) => i.Status !== 'DELETED' && i.Status !== 'VOIDED')
      // PUT solo crea: si existe una anulada (VOIDED) con el mismo número (se anuló y se registró de nuevo), Xero
      // tomaría un POST como "modificar la anulada" y lo rechaza; con PUT se crea la nueva (R-74)
      const inv = previa ?? ((await xero('Invoices', a, 'PUT', {
        Invoices: [{ ...d.factura, Contact: { ContactID: contactId } }],
      })).Invoices as Record<string, string>[])[0]
      await rpc('xero_documento_resultado', { p_documento: d.documento, p_ok: true, p_xero_id: inv.InvoiceID,
        p_numero: inv.InvoiceNumber, p_estado: inv.Status, p_error: null })
      resultado.push({ documento: d.documento, xero: inv.InvoiceNumber, estado: inv.Status })
    } catch (e) {
      const msg = (e as Error).message || textoDe(e)
      await rpc('xero_documento_resultado', { p_documento: d.documento, p_ok: false, p_xero_id: null, p_numero: null, p_estado: null, p_error: msg })
      resultado.push({ documento: d.documento, error: msg })
    }
  }
  // R-74: el PDF del comprobante, adjunto a su factura en Xero (también los de facturas que se acaban de enviar)
  for (const x of [...adjuntos, ...(docs.length ? ((await rpc('xero_adjuntos_pendientes', { p_limite: 10 })) ?? []) as Adjunto[] : [])]
    .filter((x, i, l) => l.findIndex((y) => y.documento === x.documento) === i)) {
    try {
      await adjuntar(a, x.carpeta ?? 'comprobantes', x.ruta, x.xero_id, x.nombre)
      await rpc('xero_adjunto_resultado', { p_documento: x.documento, p_ruta: x.ruta, p_ok: true, p_error: null })
      resultado.push({ documento: x.documento, adjunto: x.nombre })
    } catch (e) {
      await rpc('xero_adjunto_resultado', { p_documento: x.documento, p_ruta: x.ruta, p_ok: false, p_error: (e as Error).message })
      resultado.push({ documento: x.documento, error_adjunto: (e as Error).message })
    }
  }
  // R-90: notas de crédito como Credit Note aplicada a su factura; nada se envía dos veces (se busca por número)
  for (const n of notas) {
    const numero = String(n.credito.CreditNoteNumber)
    try {
      const contactId = await contacto(a, n.ruc, n.contacto)
      const previa = ((await xero(`CreditNotes?where=${encodeURIComponent(`CreditNoteNumber=="${comillas(numero)}"`)}`, a))
        .CreditNotes as Record<string, unknown>[] ?? []).find((c) => c.Status !== 'DELETED' && c.Status !== 'VOIDED')
      const cn = previa ?? ((await xero('CreditNotes', a, 'PUT', { CreditNotes: [{ ...n.credito, Contact: { ContactID: contactId } }] }))
        .CreditNotes as Record<string, unknown>[])[0]
      let aplicada = !!(previa && (previa.Allocations as unknown[] | undefined)?.length)
      let errorAplicar: string | null = null
      if (!aplicada && n.factura_xero_id && cn.Status === 'AUTHORISED') {
        try {
          await xero(`CreditNotes/${cn.CreditNoteID}/Allocations`, a, 'PUT',
            { Allocations: [{ Invoice: { InvoiceID: n.factura_xero_id }, Amount: Number(cn.Total ?? n.total), Date: n.credito.Date }] })
          aplicada = true
        } catch (e) { errorAplicar = (e as Error).message }
      }
      await rpc('xero_nota_resultado', { p_nota: n.nota, p_ok: true, p_xero_id: cn.CreditNoteID, p_numero: cn.CreditNoteNumber ?? numero,
        p_aplicada: aplicada, p_aplicacion_error: errorAplicar, p_error: null })
      resultado.push({ nota: n.nota, xero: numero, aplicada })
    } catch (e) {
      await rpc('xero_nota_resultado', { p_nota: n.nota, p_ok: false, p_xero_id: null, p_numero: null, p_aplicada: null,
        p_aplicacion_error: null, p_error: (e as Error).message })
      resultado.push({ nota: n.nota, error: (e as Error).message })
    }
  }
  // R-90: nota anulada en el sistema: se quita su aplicación y se anula en Xero
  for (const n of notasAnular) {
    try {
      const cn = ((await xero(`CreditNotes/${n.xero_id}`, a)).CreditNotes as Record<string, unknown>[])?.[0]
      for (const al of (cn?.Allocations as { AllocationID?: string }[] | undefined) ?? [])
        if (al.AllocationID) await xero(`CreditNotes/${n.xero_id}/Allocations/${al.AllocationID}`, a, 'DELETE')
      if (cn && cn.Status !== 'VOIDED' && cn.Status !== 'DELETED')
        await xero('CreditNotes', a, 'POST', { CreditNotes: [{ CreditNoteID: n.xero_id, Status: cn.Status === 'AUTHORISED' ? 'VOIDED' : 'DELETED' }] })
      await rpc('xero_nota_anulada', { p_nota: n.nota, p_ok: true, p_error: null })
    } catch (e) {
      await rpc('xero_nota_anulada', { p_nota: n.nota, p_ok: false, p_error: (e as Error).message })
    }
  }
  // primero los pagos (Xero no anula un documento con pagos), luego lo anulado en el sistema
  const pagos = await procesarPagos(a)
  return responder({ procesados: docs.length + notas.length, resultado, pagos, anulados: await procesarAnulaciones(a) })
})

/** R-78: cobros y pagos a proveedores como pagos de su factura o bill en Xero, contra su banco. */
