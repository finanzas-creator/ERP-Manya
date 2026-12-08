#!/usr/bin/env python3
"""R-72: el sistema escribe en el sheet administrativo (espejo) lo que se registra en él.

La escritura la hace quien corre esto con el conector de Google Sheets (no hay llaves de Google en el
repositorio), igual que la lectura (etl/sincronizar.py). Pasos:

  1. python3 etl/hacia_sheet.py planear
       Toma lo pendiente (sheet_pendiente), arma las celdas de cada fila y guarda en
       etl/out/hacia_sheet/plan.json el pedido a spreadsheets.batchUpdate. Imprime el spreadsheetId y
       el nombre del archivo con los `requests`. Si no hay nada pendiente, dice "Nada pendiente".
  2. Aplicar ese `requests` con la herramienta update_spreadsheet del conector (tal cual, en una llamada).
  3. python3 etl/hacia_sheet.py confirmar
       Registra la fila de cada registro nuevo, los códigos del sheet y saca lo escrito de la cola.
  4. python3 etl/hacia_sheet.py rangos-verificacion
       Imprime los rangos de las filas escritas; leerlos con get_spreadsheet (campos
       sheets.data.startRow y sheets.data.rowData.values.effectiveValue) y guardar la respuesta tal cual.
  5. python3 etl/hacia_sheet.py verificar <respuesta.json>
       Compara lo que dice el sheet con lo que se escribió. Si algo no coincide, lo registra como error
       en sheet_escritura y termina con código 1: no se sigue escribiendo hasta revisarlo.

Solo se escriben las columnas que antes se digitaban. Las fórmulas de cada fila se copian de la fila modelo
(sheet_destino.fila_modelo) y las de columna completa (ArrayFormula) no se tocan. En una fila que ya existía
no se reescriben el ID del contrato (fecha, marca, servicio) ni los nombres (razón social, partner, equipo):
así las fórmulas del sheet siguen enlazando. Un registro nuevo ocupa la primera fila libre (la de un
registro anulado, ya vaciada) y toma el formato de la fila modelo; si no hay libres, va al final.
"""
import datetime as dt
import json
import os
import re
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(AQUI)
sys.path.insert(0, os.path.join(RAIZ, "db"))
import supabase  # noqa: E402

REF = os.environ.get("SUPABASE_REF", "eiygcmpsbopcgfgnxwhr")
DIR = os.path.join(RAIZ, "etl", "out", "hacia_sheet")
PLAN = os.path.join(DIR, "plan.json")
MAX_REGISTROS = int(os.environ.get("HACIA_SHEET_MAX", "40"))  # por llamada al conector

# Columnas (0 = A) que se escriben en cada pestaña: (columna, campo de la vista, se escribe en filas existentes).
CONTRATOS = [(2, "c_fecha", False), (3, "d_razon_social", False), (4, "e_marca", False), (5, "f_tipo", False),
             (6, "g_servicio", False), (7, "h_detalle", True), (9, "j_siguiente_ciclo", True),
             (12, "m_entrega_final", True), (13, "n_monto", True), (14, "o_proveedores", True),
             (16, "q_pct_igv", True), (24, "y_partner", False), (25, "z_pct_partner", True),
             (27, "ab_equipo", False), (28, "ac_consumo_pauta", True)]
CONTRATOS_FORMULAS = [8, 10, 23]                  # I, K, X
PLAN_COLS = [(1, "b_contrato", True), (2, "c_concepto", True), (3, "d_monto", True), (4, "e_igv", True),
             (6, "g_emision", True), (7, "h_tipo", True), (8, "i_numero", True), (9, "j_limite_contrato", True),
             (10, "k_limite_cliente", True), (11, "l_pct_detraccion", True), (19, "t_detraccion_ingresada", False),
             (26, "aa_ultimo_pago", True)]
PLAN_FORMULAS = [5, 13, 18, 20]                   # F, N, S, U  (E va como fórmula o 0 según el IGV)
PAGOS = [(0, "a_codigo", True), (1, "b_fecha", True), (2, "c_monto", True), (3, "d_tc", True), (5, "f_banco", True)]
PAGOS_FORMULAS = [4]                              # E
# Campos numéricos (la API de Supabase entrega los numeric como texto).
NUMERICOS = {"c_fecha", "m_entrega_final", "n_monto", "o_proveedores", "q_pct_igv", "z_pct_partner", "ac_consumo_pauta",
             "d_monto", "g_emision", "j_limite_contrato", "k_limite_cliente", "l_pct_detraccion", "aa_ultimo_pago",
             "b_fecha", "c_monto", "d_tc"}
HOJAS = {"venta": ("Contratos", CONTRATOS, CONTRATOS_FORMULAS),
         "cuota": ("Plan de facturacion", PLAN_COLS, PLAN_FORMULAS),
         "pago": ("Pagos de facturas", PAGOS, PAGOS_FORMULAS)}


def q(sql):
    return supabase.consulta(REF, sql)


def lit(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"


def normal(codigo):
    """Dos códigos del sheet son el mismo si solo difieren en espacios o mayúsculas (D-19)."""
    return re.sub(r"\s+", "", codigo or "").casefold()


def celda(v):
    if v is None or v == "":
        return {}                                 # deja la celda vacía
    if isinstance(v, bool):
        return {"userEnteredValue": {"boolValue": v}}
    if isinstance(v, (int, float)):
        return {"userEnteredValue": {"numberValue": v}}
    if isinstance(v, str) and v.startswith("="):
        return {"userEnteredValue": {"formulaValue": v}}
    return {"userEnteredValue": {"stringValue": str(v)}}


def bloques(cols):
    """Agrupa columnas contiguas: un updateCells por bloque, sin tocar las columnas que no se escriben."""
    cols = sorted(cols)
    grupo = [cols[0]]
    for c in cols[1:]:
        if c[0] == grupo[-1][0] + 1:
            grupo.append(c)
        else:
            yield grupo
            grupo = [c]
    yield grupo


def pendientes():
    return q(f"""select tabla, registro_id::text id from sheet_pendiente
                 order by case tabla when 'venta' then 1 when 'cuota' then 2 else 3 end, desde
                 limit {MAX_REGISTROS}""")


def datos(tabla, ids):
    lista = ",".join(lit(i) for i in ids) or "null"
    if tabla == "venta":
        return q(f"select v.*, f.fila from v_sheet_contrato v left join fila_sheet f on f.tabla = 'venta' "
                 f"and f.registro_id = v.venta_id where v.venta_id in ({lista}) order by v.c_fecha, v.codigo")
    if tabla == "cuota":
        return q(f"""select c.*, f.fila,
                       case when c.codigo_legacy is not null
                                 and regexp_replace(lower(c.codigo_legacy), '\\s', '', 'g')
                                   = regexp_replace(lower(c.codigo_calculado), '\\s', '', 'g')
                            then c.codigo_legacy else c.codigo_calculado end as codigo_sheet
                     from v_sheet_cuota c left join fila_sheet f on f.tabla = 'cuota' and f.registro_id = c.cuota_id
                     join cuota q on q.id = c.cuota_id
                     where c.cuota_id in ({lista}) order by c.venta_id, q.orden""")
    return q(f"""select p.*, f.fila,
                   case when c.codigo_legacy is not null
                             and regexp_replace(lower(c.codigo_legacy), '\\s', '', 'g')
                               = regexp_replace(lower(c.codigo_calculado), '\\s', '', 'g')
                        then c.codigo_legacy else c.codigo_calculado end as a_codigo,
                   c.anulado as cuota_anulada
                 from v_sheet_pago p join v_sheet_cuota c on c.cuota_id = p.cuota_id
                 left join fila_sheet f on f.tabla = 'pago' and f.registro_id = p.pago_id
                 where p.pago_id in ({lista}) order by p.b_fecha, p.pago_id""")


def cmd_planear():
    os.makedirs(DIR, exist_ok=True)
    destino = {r["hoja"]: r for r in q("select * from sheet_destino")}
    if not destino:
        sys.exit("No hay sheet_destino: el sistema no tiene un sheet espejo configurado")
    pend = pendientes()
    if not pend:
        print("Nada pendiente")
        if os.path.exists(PLAN):
            os.remove(PLAN)
        return
    ultima = {h: d["ultima_fila"] for h, d in destino.items()}
    # R-72: filas libres (vaciadas por una anulación) entre la fila modelo y la última; se ocupan primero
    libres = {h: [] for h in destino}
    for r in q("""select d.hoja, g.fila from sheet_destino d cross join generate_series(d.fila_modelo + 1, d.ultima_fila) g(fila)
                  where not exists (select 1 from fila_sheet f where f.hoja = d.hoja and f.fila = g.fila) order by 1, 2"""):
        libres[r["hoja"]].append(r["fila"])
    requests, asign, sin_cambio, avisos = [], [], [], []
    codigos_venta = {r["codigo_legacy"].casefold() for r in q("select codigo_legacy from venta where codigo_legacy is not null")}
    for tabla in ("venta", "cuota", "pago"):
        ids = [p["id"] for p in pend if p["tabla"] == tabla]
        if not ids:
            continue
        hoja, cols, formulas = HOJAS[tabla]
        d = destino[hoja]
        for r in datos(tabla, ids):
            rid = r[{"venta": "venta_id", "cuota": "cuota_id", "pago": "pago_id"}[tabla]]
            anulado = bool(r.get("anulado") or r.get("cuota_anulada"))
            fila = r["fila"]
            if anulado and fila is None:
                sin_cambio.append((tabla, rid))       # nunca llegó al sheet: no hay nada que vaciar
                continue
            nueva = fila is None
            if tabla == "venta" and nueva and r["codigo"].casefold() in codigos_venta:
                avisos.append(f"venta {rid}: el ID '{r['codigo']}' ya existe en el sheet; no se escribe (revisar)")
                continue
            if nueva:
                if libres[hoja]:
                    fila = libres[hoja].pop(0)
                else:
                    ultima[hoja] += 1
                    fila = ultima[hoja]
                # R-72: la fila nueva toma el formato de la fila modelo (fechas, números, listas)
                requests.append({"copyPaste": {
                    "source": {"sheetId": d["sheet_id"], "startRowIndex": d["fila_modelo"] - 1, "endRowIndex": d["fila_modelo"]},
                    "destination": {"sheetId": d["sheet_id"], "startRowIndex": fila - 1, "endRowIndex": fila},
                    "pasteType": "PASTE_FORMAT"}})
            for k in NUMERICOS & r.keys():
                if r[k] is not None:
                    r[k] = float(r[k])
            if tabla == "cuota":
                r["e_igv"] = f"=D{fila}*18%" if float(r["pct_igv"] or 0) > 0 else 0
                r["t_detraccion_ingresada"] = False
            vals = {k: (None if anulado else r.get(k)) for _, k, _ in cols}
            escribir = [(c, k) for c, k, en_existente in cols if nueva or en_existente or anulado]
            for grupo in bloques(escribir):
                requests.append({"updateCells": {
                    "start": {"sheetId": d["sheet_id"], "rowIndex": fila - 1, "columnIndex": grupo[0][0]},
                    "rows": [{"values": [celda(vals[k]) for _, k in grupo]}],
                    "fields": "userEnteredValue"}})
            for c in formulas:
                if anulado:
                    requests.append({"updateCells": {
                        "start": {"sheetId": d["sheet_id"], "rowIndex": fila - 1, "columnIndex": c},
                        "rows": [{"values": [{}]}], "fields": "userEnteredValue"}})
                elif nueva:
                    requests.append({"copyPaste": {
                        "source": {"sheetId": d["sheet_id"], "startRowIndex": d["fila_modelo"] - 1,
                                   "endRowIndex": d["fila_modelo"], "startColumnIndex": c, "endColumnIndex": c + 1},
                        "destination": {"sheetId": d["sheet_id"], "startRowIndex": fila - 1, "endRowIndex": fila,
                                        "startColumnIndex": c, "endColumnIndex": c + 1},
                        "pasteType": "PASTE_FORMULA"}})
            esperado = {chr(65 + c) if c < 26 else "A" + chr(65 + c - 26): vals[k] for c, k in escribir}
            asign.append({"tabla": tabla, "id": rid, "hoja": hoja, "fila": fila, "nueva": nueva, "anulado": anulado,
                          "codigo": r.get("codigo") if tabla == "venta" else r.get("codigo_sheet"),
                          "codigo_previo": r.get("codigo_legacy"),
                          "esperado": esperado})
            if tabla == "venta" and nueva:
                codigos_venta.add(r["codigo"].casefold())
    plan = {"creado": dt.datetime.now(dt.timezone.utc).isoformat(), "spreadsheet_id": next(iter(destino.values()))["spreadsheet_id"],
            "requests": requests, "asignaciones": asign, "sin_cambio": sin_cambio, "ultima": ultima, "avisos": avisos,
            "pendientes": [(p["tabla"], p["id"]) for p in pend]}
    json.dump(plan, open(PLAN, "w"), ensure_ascii=False)
    json.dump(requests, open(os.path.join(DIR, "requests.json"), "w"), ensure_ascii=False, separators=(",", ":"))
    for a in avisos:
        print("AVISO", a)
    print(json.dumps({"spreadsheetId": plan["spreadsheet_id"], "registros": len(asign), "requests": len(requests),
                      "archivo": os.path.join(DIR, "requests.json")}))


def cmd_confirmar():
    plan = json.load(open(PLAN))
    sql = ["begin;", "set local manya.escritor_sheet = 'si';"]
    for a in plan["asignaciones"]:
        if a["anulado"]:
            # R-72: la fila ya quedó vacía en el sheet; se libera para el siguiente registro
            sql.append(f"delete from fila_sheet where tabla = {lit(a['tabla'])} and registro_id = {lit(a['id'])};")
        elif a["nueva"]:
            sql.append(f"insert into fila_sheet (tabla, registro_id, hoja, fila, escrito_en) values "
                       f"({lit(a['tabla'])}, {lit(a['id'])}, {lit(a['hoja'])}, {a['fila']}, now());")
        else:
            sql.append(f"update fila_sheet set escrito_en = now() where tabla = {lit(a['tabla'])} and registro_id = {lit(a['id'])};")
        if a["tabla"] in ("venta", "cuota") and a["codigo"] and not a["anulado"]:
            tabla = a["tabla"]
            sql.append(f"update {tabla} set codigo_legacy = {lit(a['codigo'])} where id = {lit(a['id'])} "
                       f"and codigo_legacy is distinct from {lit(a['codigo'])};")
            if tabla == "cuota" and a["codigo_previo"] and normal(a["codigo_previo"]) != normal(a["codigo"]):
                # cambió el código de la línea: sus pagos ya escritos deben seguirlo (columna A de Pagos)
                sql.append(f"insert into sheet_pendiente (tabla, registro_id) select 'pago', p.id from pago p "
                           f"join fila_sheet f on f.tabla = 'pago' and f.registro_id = p.id "
                           f"where p.cuota_id = {lit(a['id'])} on conflict do nothing;")
    for hoja, u in plan["ultima"].items():
        sql.append(f"update sheet_destino set ultima_fila = greatest(ultima_fila, {u}) where hoja = {lit(hoja)};")
    hechos = [(a["tabla"], a["id"]) for a in plan["asignaciones"]] + [tuple(x) for x in plan["sin_cambio"]]
    for t, i in hechos:
        sql.append(f"delete from sheet_pendiente where tabla = {lit(t)} and registro_id = {lit(i)} "
                   f"and desde <= {lit(plan['creado'])};")
    det = json.dumps({"registros": len(plan["asignaciones"]), "requests": len(plan["requests"]),
                      "avisos": plan["avisos"]}).replace("'", "''")
    sql.append(f"insert into sheet_escritura (accion, resultado, detalle) values ('escritura', 'ok', '{det}');")
    sql.append("commit;")
    q("\n".join(sql))
    print(f"CONFIRMADO: {len(plan['asignaciones'])} filas escritas")


def cmd_rangos():
    plan = json.load(open(PLAN))
    rangos = sorted({f"'{a['hoja']}'!A{a['fila']}:AC{a['fila']}" for a in plan["asignaciones"]})
    # Un bloque de relleno hace que la respuesta llegue como archivo y no en pantalla: no se muestran datos.
    rangos.append("'Pagos de facturas'!A2:F3000")
    print(json.dumps(rangos, ensure_ascii=False))


def leer_respuesta(path):
    d = json.load(open(path))
    d = d.get("content", d)
    filas = {}
    for s in d["sheets"]:
        t = s["properties"]["title"] if "properties" in s else None
        for b in s.get("data", []):
            r0 = b.get("startRow", 0)
            for i, rd in enumerate(b.get("rowData", [])):
                filas[(t, r0 + i + 1)] = [list((c.get("effectiveValue") or {}).values())[0]
                                          if c.get("effectiveValue") else None for c in rd.get("values", [])]
    return filas


def col_idx(letra):
    n = 0
    for ch in letra:
        n = n * 26 + ord(ch) - 64
    return n - 1


def igual(a, b):
    if a in (None, "") and b in (None, ""):
        return True
    if isinstance(a, str) and a.startswith("="):
        return True                               # fórmula: se revisa su resultado en la verificación completa
    try:
        return abs(float(a) - float(b)) < 1e-6
    except (TypeError, ValueError):
        return str(a).strip().casefold() == str(b).strip().casefold()   # "BCP: SOLES" = "BCP: Soles"


def cmd_verificar(path):
    plan = json.load(open(PLAN))
    filas = leer_respuesta(path)
    errores = []
    for a in plan["asignaciones"]:
        fila = filas.get((a["hoja"], a["fila"]), [])   # una fila vacía no viene en la respuesta
        for letra, esperado in a["esperado"].items():
            i = col_idx(letra)
            real = fila[i] if i < len(fila) else None
            if not igual(esperado, real):
                errores.append(f"{a['hoja']} {letra}{a['fila']}: se escribió {esperado!r} y el sheet dice {real!r}")
    res = "ok" if not errores else "error"
    det = json.dumps({"filas": len(plan["asignaciones"]), "errores": errores[:50]}, ensure_ascii=False).replace("'", "''")
    q(f"insert into sheet_escritura (accion, resultado, detalle) values ('verificacion', '{res}', '{det}')")
    if errores:
        print("VERIFICACIÓN CON DIFERENCIAS:")
        print("\n".join(errores[:50]))
        sys.exit(1)
    print(f"VERIFICACIÓN OK: {len(plan['asignaciones'])} filas coinciden con el sistema")


if __name__ == "__main__":
    accion, args = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    if accion == "planear":
        cmd_planear()
    elif accion == "confirmar":
        cmd_confirmar()
    elif accion == "rangos-verificacion":
        cmd_rangos()
    elif accion == "verificar":
        cmd_verificar(args[0])
    else:
        sys.exit(__doc__)
