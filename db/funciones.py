"""Publica una Edge Function de supabase/functions con la Management API (sin la CLI de Supabase).

    SUPABASE_ACCESS_TOKEN=... python3 db/funciones.py <ref> <nombre> [--sin-sesion]

Sube supabase/functions/<nombre>/ y supabase/functions/_shared/ (lo común). --sin-sesion publica sin
verificar la sesión (verify_jwt = no), solo para funciones que se protegen solas (p. ej. xero-callback).
"""
import json
import os
import sys
import urllib.request
import uuid
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent / "supabase" / "functions"
SIEMPRE_SIN_SESION = {"xero-sync", "sheet-sync", "xero-callback"}


def main():
    ref, nombre, *resto = sys.argv[1:]
    archivos = sorted(p for d in (RAIZ / nombre, RAIZ / "_shared") if d.exists() for p in d.rglob("*.ts"))
    # Las que llaman los cron o servicios externos se protegen solas (token propio): siempre sin sesión, para que un
    # olvido del parámetro no las deje rechazando todo (pasó con xero-sync el 18/12).
    sin_sesion = "--sin-sesion" in resto or nombre in SIEMPRE_SIN_SESION
    meta = {"entrypoint_path": f"{nombre}/index.ts", "name": nombre, "verify_jwt": not sin_sesion}
    limite = uuid.uuid4().hex
    partes = [f'--{limite}\r\nContent-Disposition: form-data; name="metadata"\r\n'
              f'Content-Type: application/json\r\n\r\n{json.dumps(meta)}\r\n'.encode()]
    for p in archivos:
        partes.append(f'--{limite}\r\nContent-Disposition: form-data; name="file"; filename="{p.relative_to(RAIZ)}"\r\n'
                      f'Content-Type: application/typescript\r\n\r\n'.encode() + p.read_bytes() + b"\r\n")
    partes.append(f"--{limite}--\r\n".encode())
    req = urllib.request.Request(
        f"https://api.supabase.com/v1/projects/{ref}/functions/deploy?slug={nombre}", data=b"".join(partes), method="POST",
        headers={"Authorization": f"Bearer {os.environ['SUPABASE_ACCESS_TOKEN']}",
                 "Content-Type": f"multipart/form-data; boundary={limite}"})
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            d = json.loads(r.read())
            print(f"publicada {d.get('slug')} v{d.get('version')} ({d.get('status')}), verify_jwt={d.get('verify_jwt')}")
    except urllib.error.HTTPError as e:
        sys.exit(f"error {e.code}: {e.read().decode()[:500]}")


if __name__ == "__main__":
    main()
