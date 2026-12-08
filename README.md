# Manya ERP

Sistema de gestión de la agencia Manya. Cubre ventas, plan de pagos, comprobantes,
cobranza, renovaciones, comisiones, costos (planilla, herramientas, proveedores, pauta) y
rentabilidad. En producción: https://manya-erp.pages.dev

Pantallas: Resumen · Clientes · Ventas · Cobranza (con cobros esperados) · Renovaciones · Pauta ·
Estado de resultados · Rentabilidad · Planilla y gastos · Revisión de datos · Validación contra el
sheet · Configuración (tipo de cambio, cierre mensual, parámetros, pesos de Dirección). El CEO ve
Resumen y Estado de resultados.

- **Qué hace y por qué:** [`spec/`](spec/README.md). Es la fuente de verdad del negocio.
- **Reglas para quien programe (personas o IA):** [`CLAUDE.md`](CLAUDE.md).

## Correr en local

Requisitos: PostgreSQL 16, Python 3 con `openpyxl`, Node 22 y el binario de [PostgREST](https://postgrest.org) 12.

```bash
make db                      # crea la base y aplica migraciones + usuarios de prueba
cp <sheet>.xlsx data/sheet.xlsx
make migrate-data            # migra el sheet (reporte en etl/out/anomalias.md)
make test                    # pruebas de reglas + pruebas doradas contra el sheet
make api                     # API local (PostgREST) en :3001
cd app && npm install && cp .env.example .env.local && npm run dev   # interfaz en :5173
```

En local se entra eligiendo un rol de prueba: Administrador, Tesorería o CEO.

## Publicar (producción)

Producción: proyecto Supabase `manya-erp` (São Paulo, plan Free). No hay conexión directa a
Postgres: todo se envía por la Management API con `db/supabase.py` y la variable
`SUPABASE_ACCESS_TOKEN`.

1. **Base:** `python3 db/supabase.py <ref> db/migrations/*.sql` (en orden). No se aplica
   `db/local/` (Supabase ya trae `auth` y los roles). Una migración nueva se aplica igual,
   solo ese archivo.
2. **Datos (R-71):** se cargan siempre con `etl/sincronizar.py`, que nunca deja producción a
   medias: los lotes entran al esquema `carga` y `aplicar_carga()` reemplaza todo en una sola
   transacción, conservando lo que solo vive en el ERP (datos fiscales, cuentas, gestiones,
   autodetracciones, archivos, notas de crédito, TC de SUNAT).
   1. `python3 etl/sincronizar.py rangos` → plan de lectura (`etl/out/grid/plan.json`).
   2. Leer cada llamada con el conector de Google Sheets (`spreadsheets.get` con
      `includeGridData`, los campos del plan) y guardar cada respuesta, tal cual, como
      `etl/out/grid/NN.json`.
   3. `python3 etl/sincronizar.py verificar etl/out/grid` (si falta algo, dice qué leer).
   4. `python3 etl/sincronizar.py armar etl/out/grid` → `data/sheet.xlsx` y los lotes.
   5. `python3 etl/sincronizar.py cargar --revision "<modifiedTime del sheet en Drive>"`.
   La tarea programada (sesión "Manya ERP · actualización automática desde el sheet", cada 3 horas:
   8:07, 11:07, 14:07, 17:07 y 20:07, lunes a sábado, hora de Lima) hace esto (D-25, D-28); `python3 etl/sincronizar.py ultima` dice
   la revisión de la última carga para no recargar si el sheet no cambió. Para revisar a
   fondo, en local: `make db && make migrate-data && make test`.
3. **Usuarios (R-83):** solo por invitación (en Auth el registro público está desactivado). El
   Administrador invita, reenvía el acceso, cambia el rol y desactiva desde la pantalla **Usuarios**.
   Invitar necesita la llave de servicio de Auth, por eso pasa por la Edge Function
   `supabase/functions/usuarios` (D-26), que se publica con la Management API
   (`POST /v1/projects/<ref>/functions/deploy?slug=usuarios`, con `verify_jwt`). En Auth los enlaces
   duran 24 horas (`mailer_otp_exp` = 86400) y la contraseña mínima es de 8 caracteres. Las plantillas
   de correo en español requieren el plan Pro de Supabase (o un SMTP propio).
   En Auth, la *Site URL* debe ser la dirección de la app: el correo de invitación lleva a la
   app, donde la persona crea su contraseña. "Olvidé mi contraseña" usa el mismo flujo.
4. **App:** https://manya-erp.pages.dev — proyecto Cloudflare Pages `manya-erp` (subida
   directa, sin Git). Compilar `app/` con `VITE_SUPABASE_URL` y `VITE_SUPABASE_ANON_KEY` (la
   clave anon de Supabase), sin `VITE_DEV_AUTH`, y publicar: `make publicar-app` hace ambas
   cosas (usa `SUPABASE_ACCESS_TOKEN`, `CLOUDFLARE_API_TOKEN` y `CLOUDFLARE_ACCOUNT_ID`). En Supabase Auth, *Site URL* y la
   lista de redirecciones apuntan a esa dirección.
5. **Respaldos:** el plan Free no tiene respaldos diarios; pasar a Pro al usarlo a diario.

## Copia de pruebas y el sistema como fuente (R-72, D-31)

- **Copia:** proyecto Supabase `manya-erp-COPIA-PRUEBAS` (`qkpfsvoeullwxiaxickt`), app
  https://manya-erp-copia.pages.dev (se compila con `VITE_ENTORNO=copia`: franja roja en todas las
  pantallas) y el sheet "COPIA PRUEBAS – Manya.pe - Sheet Administrativo". La copia tiene
  `datos_desde_sheet = no`: todo se registra en el sistema.
- **Escritura al sheet espejo** (`etl/hacia_sheet.py`, con `SUPABASE_REF` del proyecto):
  1. `planear` → toma lo encolado en `sheet_pendiente` y deja `etl/out/hacia_sheet/requests.json`.
  2. Enviar esas peticiones con el conector de Google Sheets (`spreadsheets.batchUpdate`).
  3. `confirmar` → guarda la fila de cada registro (`fila_sheet`) y vacía la cola.
  4. `rangos-verificacion`, leer esas filas y `verificar <respuesta.json>`.
- **Ida y vuelta:** `SHEET_ID=<sheet espejo> ETL_SALIDA=etl/out/copia python3 etl/sincronizar.py comparar`
  (con los pasos de lectura de arriba) compara el sheet con el sistema sin cargar nada.

- **Xero (R-73, D-33):** funciones `supabase/functions/xero` (conectar, probar, desconectar; solo Administrador)
  y `xero-callback` (retorno de Xero, sin sesión: la protege el `state` de un solo uso). Se publican con
  `python3 db/funciones.py <ref> xero` y `python3 db/funciones.py <ref> xero-callback --sin-sesion`. Necesitan los
  secretos `XERO_CLIENT_ID` y `XERO_CLIENT_SECRET` (Edge Functions → Secrets); `XERO_SCOPES` opcional cambia los
  permisos pedidos. La app conecta en Configuración → Integraciones.

## Cambiar algo

1. Editar la regla en `spec/02-reglas.md`.
2. Escribir o ajustar su prueba en `db/tests/`.
3. Cambiar el código con una migración nueva (`db/migrations/00N_*.sql`). Una migración
   publicada nunca se edita.
4. Regenerar los tipos de la app: `cd app && npm run tipos`.
5. Correr `make test` y revisar en la vista previa.
