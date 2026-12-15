#!/usr/bin/env python3
"""Corte (spec/06-corte.md §2): deja al sistema listo para escribir en el sheet administrativo (R-72).

En la copia esto se hizo a mano; aquí queda versionado para el original. Usa lo que deja la última carga desde el
sheet (etl/sincronizar.py armar): etl/out/filas_sheet.json = (tabla, id, hoja, fila real) de cada venta, cuota y pago.

  python3 etl/corte_sheet.py revisar <REF>
      Sin escribir nada: cuántos registros del sistema tienen fila, cuáles no, y en qué coincide con lo que ya
      está enlazado en esa base. Úsalo primero contra la copia (debe coincidir) y luego contra el original.

  python3 etl/corte_sheet.py destinos <REF> <SPREADSHEET_ID> <propiedades.json>
      Guarda sheet_destino: el sheet, el sheetId de cada pestaña espejo (de la respuesta de get_spreadsheet con
      fields sheets.properties.sheetId,sheets.properties.title) y, como última fila y fila modelo, la última fila
      con datos de cada pestaña.

  python3 etl/corte_sheet.py enlazar <REF>
      Guarda fila_sheet de cada registro (las filas vienen del sheet: creada_por_sistema = no).

  python3 etl/corte_sheet.py modelo <REF> <respuesta.json>
      Revisa que la fila modelo de cada pestaña tenga sus fórmulas por fila (catálogo sheet_columna), leyendo la
      respuesta de get_spreadsheet (fields sheets.properties.title,sheets.data.startRow,
      sheets.data.rowData.values.userEnteredValue) de esas filas. Sin ellas, las filas nuevas saldrían sin fórmula.
"""
import json
import os
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(AQUI)
sys.path.insert(0, os.path.join(RAIZ, "db"))
import supabase  # noqa: E402

FILAS = os.path.join(RAIZ, "etl", "out", "filas_sheet.json")
HOJAS = ("Contratos", "Plan de facturacion", "Pagos de facturas")


def lit(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"


def filas():
    return [tuple(f) for f in json.load(open(FILAS))]


def ultimas(fs):
    u = {}
    for _, _, hoja, fila in fs:
        u[hoja] = max(u.get(hoja, 0), fila)
    return u


def cmd_revisar(ref):
    fs = filas()
    por_tabla = {}
    for t, i, _, _ in fs:
        por_tabla.setdefault(t, set()).add(i)
    q = lambda s: supabase.consulta(ref, s)
    for t in ("venta", "cuota", "pago"):
        ids = por_tabla.get(t, set())
        vivos = {r["id"] for r in q(f"select id::text from {t} where anulado_en is null")}
        print(f"{t}: {len(ids)} con fila en el sheet · {len(vivos)} vigentes en el sistema · "
              f"{len(vivos - ids)} vigentes sin fila · {len(ids - vivos)} con fila que no están vigentes")
    ya = {(r["tabla"], r["registro_id"]): (r["hoja"], r["fila"]) for r in q("select tabla, registro_id::text, hoja, fila from fila_sheet")} \
        if q("select to_regclass('fila_sheet') is not null as hay")[0]["hay"] else {}
    if ya:
        iguales = sum(1 for t, i, h, f in fs if ya.get((t, i)) == (h, f))
        distintas = sum(1 for t, i, h, f in fs if (t, i) in ya and ya[(t, i)] != (h, f))
        print(f"ya enlazadas en esta base: {len(ya)} · coinciden {iguales} · en otra fila {distintas}")
    print("última fila con datos:", ultimas(fs))


def cmd_destinos(ref, spreadsheet, propiedades):
    d = json.load(open(propiedades))
    d = d.get("content", d)
    ids = {s["properties"]["title"]: s["properties"]["sheetId"] for s in d["sheets"]}
    faltan = [h for h in HOJAS if h not in ids]
    if faltan:
        sys.exit(f"El sheet no tiene las pestañas {faltan}")
    u = ultimas(filas())
    # se actualiza (no se borra): fila_sheet apunta a cada pestaña de sheet_destino
    sql = ["begin;"]
    for h in HOJAS:
        sql.append(f"insert into sheet_destino (hoja, spreadsheet_id, sheet_id, ultima_fila, fila_modelo) values "
                   f"({lit(h)}, {lit(spreadsheet)}, {ids[h]}, {u[h]}, {u[h]}) on conflict (hoja) do update set "
                   f"spreadsheet_id = excluded.spreadsheet_id, sheet_id = excluded.sheet_id, "
                   f"ultima_fila = excluded.ultima_fila, fila_modelo = excluded.fila_modelo;")
    sql.append("commit;")
    supabase.consulta(ref, "\n".join(sql))
    print("sheet_destino:", {h: {"sheet_id": ids[h], "ultima_fila": u[h], "fila_modelo": u[h]} for h in HOJAS})


def cmd_enlazar(ref):
    fs = filas()
    supabase.consulta(ref, "delete from fila_sheet")
    for k in range(0, len(fs), 2000):
        valores = ",".join(f"({lit(t)}, {lit(i)}, {lit(h)}, {f}, false)" for t, i, h, f in fs[k:k + 2000])
        supabase.consulta(ref, "insert into fila_sheet (tabla, registro_id, hoja, fila, creada_por_sistema) values "
                               f"{valores} on conflict (tabla, registro_id) do update set hoja = excluded.hoja, fila = excluded.fila")
    n = supabase.consulta(ref, "select count(*) n from fila_sheet")[0]["n"]
    print(f"fila_sheet: {n} registros enlazados con su fila")


def cmd_modelo(ref, respuesta):
    d = json.load(open(respuesta))
    d = d.get("content", d)
    destino = {r["hoja"]: r["fila_modelo"] for r in supabase.consulta(ref, "select hoja, fila_modelo from sheet_destino")}
    formulas = {}
    for r in supabase.consulta(ref, "select hoja, columna from sheet_columna where campo is null"):
        formulas.setdefault(r["hoja"], []).append(r["columna"])
    faltan = []
    for s in d["sheets"]:
        hoja = s["properties"]["title"]
        for b in s.get("data", []):
            for i, rd in enumerate(b.get("rowData", [])):
                fila = b.get("startRow", 0) + i + 1
                if destino.get(hoja) != fila:
                    continue
                vals = rd.get("values", [])
                for c in formulas.get(hoja, []):
                    v = (vals[c].get("userEnteredValue") or {}) if c < len(vals) else {}
                    if "formulaValue" not in v:
                        faltan.append(f"{hoja} fila {fila}, columna {chr(65 + c)}")
    if faltan:
        print("A LA FILA MODELO LE FALTAN FÓRMULAS:", "; ".join(faltan))
        sys.exit(1)
    print("Fila modelo con todas sus fórmulas:", destino)


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["revisar"] and len(a) == 2:
        cmd_revisar(a[1])
    elif a[:1] == ["destinos"] and len(a) == 4:
        cmd_destinos(a[1], a[2], a[3])
    elif a[:1] == ["enlazar"] and len(a) == 2:
        cmd_enlazar(a[1])
    elif a[:1] == ["modelo"] and len(a) == 3:
        cmd_modelo(a[1], a[2])
    else:
        sys.exit(__doc__)
