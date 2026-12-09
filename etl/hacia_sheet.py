#!/usr/bin/env python3
"""R-72: el sistema escribe en el sheet administrativo (espejo) lo que se registra en él.

Con la cuenta de servicio de Google configurada, esto lo hace solo la función sheet-sync (en segundos).
Este script es la vía manual con el conector de Google Sheets; el plan lo arma la base (sheet_planear,
sheet_confirmar, sheet_verificar: migración 047), así ambas vías siguen la misma regla. Pasos:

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
import json
import os
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(AQUI)
sys.path.insert(0, os.path.join(RAIZ, "db"))
import supabase  # noqa: E402

REF = os.environ.get("SUPABASE_REF", "eiygcmpsbopcgfgnxwhr")
DIR = os.path.join(RAIZ, "etl", "out", "hacia_sheet")
PLAN = os.path.join(DIR, "plan.json")
MAX_REGISTROS = int(os.environ.get("HACIA_SHEET_MAX", "40"))  # por llamada al conector


def q(sql):
    return supabase.consulta(REF, sql)


def lit(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"


def valor(filas):
    return filas[0][next(iter(filas[0]))] if filas else None


def cmd_planear():
    os.makedirs(DIR, exist_ok=True)
    plan = valor(q(f"select sheet_planear({MAX_REGISTROS}) as plan"))   # R-72: el plan lo arma la base (047)
    if isinstance(plan, str):
        plan = json.loads(plan)
    if not plan:
        print("Nada pendiente")
        if os.path.exists(PLAN):
            os.remove(PLAN)
        return
    json.dump(plan, open(PLAN, "w"), ensure_ascii=False)
    json.dump(plan["requests"], open(os.path.join(DIR, "requests.json"), "w"), ensure_ascii=False, separators=(",", ":"))
    for a in plan["avisos"]:
        print("AVISO", a)
    print(json.dumps({"spreadsheetId": plan["spreadsheet_id"], "registros": len(plan["asignaciones"]),
                      "requests": len(plan["requests"]), "archivo": os.path.join(DIR, "requests.json")}))


def cmd_confirmar():
    plan = json.load(open(PLAN))
    n = valor(q(f"select sheet_confirmar({lit(json.dumps(plan, ensure_ascii=False))}::jsonb) as n"))
    print(f"CONFIRMADO: {n} filas escritas")


def cmd_rangos():
    plan = json.load(open(PLAN))
    # Un bloque de relleno hace que la respuesta llegue como archivo y no en pantalla: no se muestran datos.
    print(json.dumps(plan["rangos"] + ["'Pagos de facturas'!A2:F3000"], ensure_ascii=False))


def leer_respuesta(path):
    """Respuesta de get_spreadsheet → {"<hoja>!<fila>": [valores desde A]} (lo que espera sheet_verificar)."""
    d = json.load(open(path))
    d = d.get("content", d)
    filas = {}
    for s in d["sheets"]:
        t = s["properties"]["title"] if "properties" in s else None
        for b in s.get("data", []):
            r0 = b.get("startRow", 0)
            for i, rd in enumerate(b.get("rowData", [])):
                filas[f"{t}!{r0 + i + 1}"] = [list((c.get("effectiveValue") or {}).values())[0]
                                              if c.get("effectiveValue") else None for c in rd.get("values", [])]
    return filas


def cmd_verificar(path):
    plan = json.load(open(PLAN))
    filas = leer_respuesta(path)
    filas = {k: v for k, v in filas.items() if k in {f"{a['hoja']}!{a['fila']}" for a in plan["asignaciones"]}}
    res = valor(q(f"select sheet_verificar({lit(json.dumps(plan, ensure_ascii=False))}::jsonb, "
                  f"{lit(json.dumps(filas, ensure_ascii=False))}::jsonb) as r"))
    if isinstance(res, str):
        res = json.loads(res)
    if not res["ok"]:
        print("VERIFICACIÓN CON DIFERENCIAS:")
        print("\n".join(res["errores"][:50]))
        sys.exit(1)
    print(f"VERIFICACIÓN OK: {res['filas']} filas coinciden con el sistema")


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
