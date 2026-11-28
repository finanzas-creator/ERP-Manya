#!/usr/bin/env python3
"""R-24: carga las razones sociales de facturación desde el registro de ventas SUNAT de una empresa.

Uso: SUPABASE_ACCESS_TOKEN=... python3 etl/registro_ventas.py --empresa <RUC emisor> archivo.xlsx [...]
         [--sunat] [--reporte data/ventas/reporte.xlsx] [--aplicar]

Cada fila del registro (factura o boleta) se cruza con su comprobante del ERP por empresa + tipo +
serie-número (exacto, nunca por nombre). Con el RUC del cliente impreso en el comprobante:
  · si ese RUC aún no está en el ERP, se crea como razón social del cliente del comprobante;
  · el comprobante queda emitido a esa razón social, si todavía no tiene una.
No se toca: un RUC que ya es de otro cliente, un comprobante que ya tiene otra razón social, ni los
documentos que no son RUC (se listan en el reporte para asignarlos en la app).
--sunat completa nombre legal y dirección fiscal desde SUNAT y avisa si el RUC no está activo y habido.
Sin --aplicar solo muestra lo que haría. Todo se aplica en una sola transacción.
"""
import argparse
import collections
import json
import os
import re
import sys
import time

import openpyxl

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(AQUI), "db"))
import supabase  # noqa: E402

REF = os.environ.get("SUPABASE_REF", "eiygcmpsbopcgfgnxwhr")
# Registro de ventas SUNAT: tipo de comprobante (tabla 10) y de documento de identidad (tabla 2 / catálogo 06)
TIPO_COMPROBANTE = {"01": "factura", "03": "boleta"}
DOC_RUC = "6"


def q(sql):
    return supabase.consulta(REF, sql)


def lit(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"


def ruc_valido(r):
    """Dígito verificador del RUC (módulo 11)."""
    if not re.fullmatch(r"(10|15|17|20)\d{9}", r or ""):
        return False
    d = 11 - sum(int(a) * b for a, b in zip(r[:10], [5, 4, 3, 2, 7, 6, 5, 4, 3, 2])) % 11
    return int(r[10]) == {10: 0, 11: 1}.get(d, d)


def clave(serie, numero):
    m = re.fullmatch(r"\s*([A-Z0-9]{4})\s*-?\s*0*(\d+)\s*", f"{serie}-{numero}")
    return (m.group(1), int(m.group(2))) if m else None


def leer_registro(ruta):
    """Filas del registro: el primer par Doc/Número es el comprobante; el segundo, el documento del cliente."""
    filas = list(openpyxl.load_workbook(ruta, read_only=True, data_only=True).worksheets[0].iter_rows(values_only=True))
    cab = [str(c or "").strip() for c in filas[0]]
    doc = [i for i, c in enumerate(cab) if c == "Doc"]
    num = [i for i, c in enumerate(cab) if c == "Número"]
    if len(doc) < 2 or len(num) < 2 or "Serie" not in cab or "Razón Social" not in cab:
        raise SystemExit(f"{ruta}: no tiene las columnas del registro de ventas SUNAT (Doc, Serie, Número, Razón Social)")
    i_serie, i_razon, i_fecha = cab.index("Serie"), cab.index("Razón Social"), cab.index("Fecha D.") if "Fecha D." in cab else None
    for r in filas[1:]:
        if not r or r[i_serie] is None:
            continue
        yield {"archivo": os.path.basename(ruta), "tipo": str(r[doc[0]]).strip().zfill(2), "serie": str(r[i_serie]).strip(),
               "numero": str(r[num[0]]).strip(), "doc": str(r[doc[1]]).strip(), "nro": str(r[num[1]] or "").strip(),
               "razon": str(r[i_razon] or "").strip(), "fecha": r[i_fecha] if i_fecha is not None else None}


def sunat(ruc):
    r = q(f"select status, content from extensions.http_get('https://api.apis.net.pe/v1/ruc?numero={ruc}')")[0]
    return json.loads(r["content"]) if r["status"] == 200 else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--empresa", required=True, help="RUC de la empresa emisora del registro")
    ap.add_argument("archivos", nargs="+")
    ap.add_argument("--sunat", action="store_true")
    ap.add_argument("--reporte")
    ap.add_argument("--aplicar", action="store_true")
    a = ap.parse_args()

    emp = q(f"select id, nombre from empresa where ruc = {lit(a.empresa)}")
    if not emp:
        raise SystemExit(f"No hay una empresa con RUC {a.empresa}")
    emp_id = emp[0]["id"]
    comp = {}
    for c in q(f"select id, tipo, serie_numero, cliente_id, cliente, razon_social_id from v_facturacion "
               f"where empresa_id = {emp_id} and tipo in ('factura', 'boleta') and estado <> 'anulado'"):
        k = clave(*(c["serie_numero"] or "-").split("-", 1)) if "-" in (c["serie_numero"] or "") else None
        if k:
            comp[(c["tipo"], *k)] = c
    razones = {r["numero"]: r for r in q("select id, cliente_id, numero from razon_social "
                                         "where anulado_en is null and tipo_documento = 'RUC'")}

    nuevas = {}                  # ruc -> {cliente_id, cliente, nombres}
    asignar = []                 # (comprobante_id, ruc)
    obs = []                     # (archivo, comprobante, cliente, documento, razon, observación)
    for f in (x for ruta in a.archivos for x in leer_registro(ruta)):
        t, k = TIPO_COMPROBANTE.get(f["tipo"]), clave(f["serie"], f["numero"])
        if not t or not k:
            continue                                     # notas de crédito y otros documentos
        ref = f"{f['serie']}-{f['numero']}"
        c = comp.get((t, *k))
        if not c:
            obs.append((f["archivo"], ref, "", f["nro"], f["razon"], "No está en el ERP"))
            continue
        if f["doc"] != DOC_RUC or not ruc_valido(f["nro"]):
            obs.append((f["archivo"], ref, c["cliente"], f["nro"], f["razon"], "Sin RUC válido: asignar en la app"))
            continue
        ruc = f["nro"]
        duenio = razones.get(ruc, {}).get("cliente_id") or nuevas.get(ruc, {}).get("cliente_id")
        if duenio and duenio != c["cliente_id"]:
            obs.append((f["archivo"], ref, c["cliente"], ruc, f["razon"], "Ese RUC ya es de otro cliente"))
            continue
        if ruc not in razones:
            n = nuevas.setdefault(ruc, {"cliente_id": c["cliente_id"], "cliente": c["cliente"], "nombres": collections.Counter()})
            n["nombres"][f["razon"]] += 1
        if c["razon_social_id"] and c["razon_social_id"] != razones.get(ruc, {}).get("id"):
            obs.append((f["archivo"], ref, c["cliente"], ruc, f["razon"], "El comprobante ya tiene otra razón social"))
        elif not c["razon_social_id"]:
            asignar.append((c["id"], ruc))

    for ruc, n in nuevas.items():
        n["nombre"], n["direccion"] = n["nombres"].most_common(1)[0][0], None
        if a.sunat:
            d = sunat(ruc)
            time.sleep(0.3)
            if not d:
                obs.append(("SUNAT", "", n["cliente"], ruc, n["nombre"], "SUNAT no encuentra el RUC"))
                continue
            n["nombre"], n["direccion"] = d.get("nombre") or n["nombre"], (d.get("direccion") or "").strip() or None
            if (d.get("estado"), d.get("condicion")) != ("ACTIVO", "HABIDO"):
                obs.append(("SUNAT", "", n["cliente"], ruc, n["nombre"], f"{d.get('estado')} · {d.get('condicion')}"))

    clientes = collections.Counter(n["cliente_id"] for n in nuevas.values())
    print(json.dumps({"empresa": emp[0]["nombre"], "razones_sociales_nuevas": len(nuevas), "clientes": len(clientes),
                      "clientes_con_varias": sum(1 for v in clientes.values() if v > 1),
                      "comprobantes_por_asignar": len(asignar),
                      "observaciones": collections.Counter(o[5] for o in obs)}, ensure_ascii=False))

    if a.reporte:
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "Razones sociales nuevas"
        ws.append(["Cliente en el ERP", "RUC", "Nombre legal", "Dirección fiscal"])
        for ruc, n in sorted(nuevas.items(), key=lambda x: (x[1]["cliente"].lower(), x[0])):
            ws.append([n["cliente"], ruc, n["nombre"], n["direccion"]])
        ws2 = wb.create_sheet("Observaciones")
        ws2.append(["Archivo", "Comprobante", "Cliente en el ERP", "Documento", "Razón social", "Observación"])
        for o in obs:
            ws2.append(list(o))
        wb.save(a.reporte)

    if a.aplicar and (nuevas or asignar):
        sql = ["begin;"]
        for ruc, n in nuevas.items():
            sql.append(f"insert into razon_social (cliente_id, numero, nombre, direccion_fiscal) values "
                       f"({lit(n['cliente_id'])}, {lit(ruc)}, {lit(n['nombre'])}, {lit(n['direccion'])});")
        for cid, ruc in asignar:
            sql.append(f"update comprobante set razon_social_id = (select id from razon_social where tipo_documento = 'RUC' "
                       f"and numero = {lit(ruc)} and anulado_en is null) where id = {lit(cid)} and razon_social_id is null;")
        sql.append("commit;")
        q("\n".join(sql))
        print("APLICADO")


if __name__ == "__main__":
    main()
