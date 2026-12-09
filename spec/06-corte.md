# Corte: lo que hay que llevar al sistema original

Lista viva de todo lo que se probó en la copia (`qkpfsvoeullwxiaxickt`) y falta en el original
(`eiygcmpsbopcgfgnxwhr`). Se marca ✅ cuando queda aplicado en el original. Orden: primero lo que es
corrección y no cambia la fuente; al final, el cambio de fuente (D-32).

## 1. Correcciones (se pueden aplicar antes del corte)
- ⬜ **042 · Código de venta correlativo (R-01).** En el original la carga deja el contador de códigos en
  el número de ventas; la primera venta registrada en el sistema chocaría con un código existente.
  `python3 db/supabase.py eiygcmpsbopcgfgnxwhr db/migrations/042_codigo_venta_correlativo.sql`.
  Probado en la copia (8/12) y con una carga completa en local.

- ⬜ **043 · Una venta con cobros no se anula (R-14)** y las filas del sheet que vació una anulación quedan
  libres para el siguiente registro. Aplicarla después de 040 (usa sus tablas).
  En la copia se encontró una venta de prueba anulada con su pago vigente; ahora la base lo impide.
- ✅ **Escritor al sheet** (`etl/hacia_sheet.py`, no se publica: lo corre la tarea): ocupa primero la fila libre
  y copia el formato de la fila modelo (fechas como fecha). Vale para copia y original.

- ⬜ **045 · Ventas en soles en el sheet (R-72, R-06).** El sheet lleva contratos y plan en USD: una venta en
  soles se escribe convertida con el TC de su mes y sus pagos en soles con ese TC. Aplicarla después de 040.

## 2. Sistema como fuente y sheet espejo (R-72, D-31, D-32)
- ⬜ **040 · Escritor al sheet** (`fila_sheet`, `sheet_destino`, cola `sheet_pendiente`, vistas `v_sheet_*`,
  `comparar_espejo`). Aplicarlo con `datos_desde_sheet` todavía en *sí*: no encola nada hasta el corte.
- ⬜ **Destinos del sheet original** en `sheet_destino` (ID del sheet administrativo original, `sheetId` de
  Contratos, Plan de facturación y Pagos de facturas, última fila y fila modelo). En la copia se cargaron
  a mano: hay que hacerlo con un script versionado antes del corte.
- ⬜ **Enlazar cada registro con su fila** del sheet original (`fila_sheet`; en la copia, 19.482 filas).
  En la copia se hizo a mano: versionarlo como script y correrlo contra el original.
- ⬜ **Comparar ida y vuelta** (`etl/sincronizar.py comparar`) contra el sheet original: cero diferencias.
- ⬜ **Cambiar la fuente:** `update config set datos_desde_sheet = false` (decisión del dueño de producto).
- ⬜ **Tareas programadas:** apagar "Actualiza el ERP desde el sheet" (R-71) y crear la que escribe en el
  sheet original (o la escritura en segundos, abajo).
- ⬜ **Proteger las pestañas espejo** del sheet original (nadie las edita a mano, R-72). Usar **vistas de filtro**
  en vez de filtros: con un filtro que oculta filas, Google rechaza copiar formato y fórmulas a la fila nueva.
- ⬜ **Fórmula "Pago de detracción" (columna O del plan) en el sheet original:** falta desde la fila 5650 (la de la
  fila 5649 no se arrastró). Sin ella el sheet muestra como pendiente la detracción ya pagada al BN. Arrastrarla
  hasta la última fila antes del corte (la fila modelo debe tenerla: el sistema copia de ahí las fórmulas,
  incluida la O desde el 9/12). En la copia se completó a mano el 9/12.

## 3. Escritura al sheet en segundos (D-37; probada en la copia el 9/12)
- ⬜ **047 · Espejo en segundos:** el plan de escritura en la base (`sheet_planear`, `sheet_confirmar`,
  `sheet_verificar`, catálogo `sheet_columna`), cola con versión y disparo automático. Aplicarla después de 040 y 043.
- ⬜ Función `sheet-sync` (`db/funciones.py eiygcmpsbopcgfgnxwhr sheet-sync --sin-sesion`).
- ⬜ Secreto `GOOGLE_SERVICE_ACCOUNT` en el original (el mismo JSON de la copia) y el **sheet original** compartido
  como Editor con `erp-sheet@manya-erp.iam.gserviceaccount.com` (sin notificar).
- ⬜ En Vault del original `proyecto_url` y `xero_sync_token` (los usa también Xero, sección 4).
- ⬜ `update config set sheet_en_segundos = true` en el original, recién después de cambiar la fuente.
- ⬜ Apagar las tareas programadas que escriben cada hora (ya no hacen falta).

- ⬜ **048 · Venta nueva con equipo y partner (R-40)** y la app con los dos campos obligatorios.
- ⬜ En 047 viene también: el plan del sheet lleva solo lo facturado (R-72) y `fila_sheet.creada_por_sistema`
  (en el original todas las filas vienen del sheet: quedan en *no*).

## 4. Xero (R-73, D-33)
- ⬜ **041 · Conexión con Xero** (tablas, Vault, vista).
- ⬜ **Funciones** `xero` y `xero-callback` (`db/funciones.py`).
- ⬜ **Secretos** `XERO_CLIENT_ID` y `XERO_CLIENT_SECRET` en el original (los mismos de la copia).
- ⬜ Confirmar que la dirección de retorno del original está registrada en la app de Xero ("Manya APP").
- ⬜ Desconectar Xero en la copia y conectar Templates desde el original (el plan gratis permite una
  organización).
- ⬜ Desde el original, lo que se escribe en Xero entra **aprobado** (en la copia, borrador "PRUEBA").
- ⬜ **044 · Facturas emitidas → Xero (R-74, D-34)**, función `xero-sync` (`--sin-sesion`) y en Vault del original
  `proyecto_url` (https://eiygcmpsbopcgfgnxwhr.supabase.co) y `xero_sync_token` (aleatorio). Aplicarla **después
  de apagar la carga desde el sheet** (vacía las tablas que usa). Elegir la empresa (Templates) en Integraciones.
- ⬜ **046 · Templates y Manya Media en la misma organización de Xero:** marcar las dos empresas en
  Integraciones; las de Manya Media van con el prefijo "MM ".
- ⬜ `update config set xero_modo_prueba = false` en el original (facturas aprobadas con su número real).
- ⬜ Confirmar con el contador las cuentas de ingreso de D-34 (tabla `xero_cuenta_venta`).
- ⬜ En Xero, borrar los borradores "PRUEBA-…" creados desde la copia y archivar los contactos "PRUEBA …".

- ⬜ **049 · PDF como adjunto en Xero, Kommo a 704122 y saldos de bancos (R-74, R-76, D-38)**; publicar de nuevo
  `xero` y `xero-sync`. La selección de bancos viene en la migración (misma organización de Xero).

- ⬜ **050 · Bancos en su moneda (R-76):** movimientos en dólares y calibración. Es la misma organización de Xero:
  las aperturas calibradas en la copia el 9/12 (BCP - USD −13,904.26; Media BCP USD 6.25; Pauta 0) valen para el
  original; copiarlas o recalibrar desde Integraciones con el saldo que muestre Xero ese día.

## 5. App
- ⬜ **Monedas a la vista (R-08)** en el original: selector "Ver en US$ | S/", cada documento en su moneda con su
  equivalente, filtro por moneda en emitidos y recibidos, y por cobrar / por pagar con subtotal por moneda.
  Se construye y prueba en la copia y se publica en el original con la app.
- ⬜ Publicar la app del original con la pantalla **Configuración → Integraciones** (`make publicar-app`).

## 6. Datos de la prueba que no pasan al original
- HOLDINGD (V-008979, factura E001-5000, pago BCP USD del 8/12) solo existe en la copia y en el sheet
  copia (filas marcadas en amarillo).
