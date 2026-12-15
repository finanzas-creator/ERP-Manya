# Corte: lo que hay que llevar al sistema original

> **Hecho el 15/12/2026 por otro camino (D-41):** la copia pasó a ser el sistema oficial. Las migraciones 040–069 ya
> estaban en ella, así que el §1 no se aplica al proyecto anterior. Pasos hechos: copia en modo carga → última carga del
> sheet original (`SUPABASE_REF=qkpfsvoeullwxiaxickt etl/sincronizar.py cargar --forzar`) → verificación (bancos, Caja
> chica, pagos a proveedores, usuarios, totales iguales al original) → `corte_sheet.py destinos/enlazar/revisar` contra
> el sheet original → fila modelo con fórmulas → `comparar` ok → sistema como fuente, escritura en segundos, Xero sin
> modo prueba, autodetracción desde el 15/12 → prueba de escritura real (verificación ok) → tarea de carga apagada →
> app oficial apuntando al sistema → sheet copia a la papelera. **Pendiente:** usuaria de tesorería, proteger las
> pestañas espejo, plan de pagos de las ventas sin plan.

Lista viva de todo lo que **ya funciona en la copia** (`qkpfsvoeullwxiaxickt`) y falta en el original
(`eiygcmpsbopcgfgnxwhr`). Está en el **orden en que se aplica** el día del corte (D-32). Se marca ✅ cuando queda
aplicado en el original. Ninguna migración se aplica al original antes del corte: hasta entonces el original se
sigue cargando desde el sheet (R-71).

## 0. Antes del corte (sin tocar el original)
- ✅ **Fórmula "Pago de detracción" (columna O del plan de facturación) en el sheet original.** Faltaba desde la
  fila 5650; el dueño la completó (revisado el 14/12: O5650 en adelante tiene la fórmula).
- ✅ ~~Cambiar los filtros por vistas de filtro~~: ya no bloquea. Si una pestaña espejo tiene un filtro que oculta
  filas, el sistema lo quita para escribir y lo vuelve a poner igual, y lo anota en Integraciones → Sheet espejo
  (probado en la copia el 14/12). Igual conviene usar **vistas de filtro** para no cambiar lo que ven los demás.
- ⬜ Revisión final del dueño de producto en la copia (viernes 11/12).

## 1. Correcciones de base (migraciones, en este orden)
| Migración | Qué hace | Probado en la copia |
|---|---|---|
| ⬜ 040 | Escritor al sheet: `fila_sheet`, `sheet_destino`, cola, vistas `v_sheet_*`, `comparar_espejo` (R-72) | 7/12 |
| ⬜ 041 | Conexión con Xero: tablas, Vault, vista (R-73) | 8/12 |
| ⬜ 042 | Código de venta correlativo, sin choques tras una carga (R-01) | 8/12 |
| ⬜ 043 | Una venta con cobros no se anula (R-14); filas vaciadas del sheet quedan libres | 8/12 |
| ⬜ 044 | Facturas emitidas → Xero, cuentas de ingreso (R-74, D-34) | 8/12 |
| ⬜ 045 | Ventas en soles al sheet convertidas con el TC de su mes (R-72, R-06) | 8/12 |
| ⬜ 046 | Templates y Manya Media en la misma organización de Xero, prefijo "MM " | 9/12 |
| ⬜ 047 | Espejo en segundos (plan de escritura en la base); el plan del sheet lleva solo lo facturado; fórmula O | 9/12 |
| ⬜ 048 | Venta nueva con equipo y partner obligatorios; comisión puede ser 0 (R-40) | 9/12 |
| ⬜ 049 | PDF del comprobante como adjunto en Xero; Kommo a 704122; bancos elegidos (R-74, R-76, D-38) | 9/12 |
| ⬜ 050 | Saldos de bancos como reflejo de Xero; dólares aproximados con el TC del mes (R-76, D-39) | 9/12 |
| ⬜ 051 | Cuentas por pagar: comprobantes recibidos, aprobación, pagos con constancia, bill en Xero con su archivo (R-77) | 9/12 (falta la prueba del dueño con un PDF) |
| ⬜ 052 | Cobros y pagos → Xero en su banco; anulados se eliminan; correspondencia de bancos (R-78) | 9/12 (se prueba al aprobar una factura en Xero) |
| ⬜ 053 | Plan de liquidez por quincena (R-79) | 9/12 |
| ⬜ 054 | Por pagar con su detalle (líneas impresas) y detracción; IGV repartido en el bill de Xero (R-77) | 14/12 |
| ⬜ 055 | Bitácora del sheet espejo a la vista del Administrador (Integraciones → Sheet espejo) (R-72) | 14/12 |
| ⬜ 056 | Caja chica (de las dos empresas): solo pagos a proveedores y compras, su banco en Xero "Caja Chica" (R-31, R-78) | 14/12 |
| ⬜ 057 | Un cobro es una operación: a Xero va un solo pago por depósito y factura (R-43, R-78) | 14/12 |
| ⬜ 058 | Sheet en orden: lo nuevo después del último registro; lo anulado se elimina (las filas de abajo suben) (R-72) | 14/12 |
| ⬜ 059 | Solo las cuentas en uso para cobros y pagos nuevos (Roy, Banco F, Banco Y, BBVA y NC inactivas); consultas de la app hasta 20 s | 14/12 |
| ⬜ 060 | Lo anulado en el sistema se anula también en Xero (borrador: se elimina; aprobado: Void, después de sus pagos) (R-74, R-77) | 14/12 |
| ⬜ 061 | Auditoría 14/12: servicios activos sin ventas anuladas; TC de SUNAT cada hora hasta tenerlo, con bitácora (R-06, R-81) | 14/12 |
| ⬜ 062 | Morosos: una deuda atrasada de hasta US$ 13 (config) se tolera y no cuenta como moroso (R-37) | 14/12 |
| ⬜ 063 | Un comprobante recibido anulado se puede registrar de nuevo (corregir cuenta u otro dato) (R-77) | 14/12 |
| ⬜ 064 | Por pagar: si se pagó el 100% al proveedor, la detracción no falta: avisa pedirle la constancia de su autodetracción (R-77) | 14/12 |
| ⬜ 065 | Un cobro o pago que espera la aprobación de su documento en Xero se envía solo, a lo más 5 minutos después (R-78) | 14/12 |
| ⬜ 066 | Pagos en Xero: N° de operación en la referencia; la constancia del pago a proveedor se adjunta a su bill (R-78) | 14/12 |
| ⬜ 067 | Constancia en los cobros (al registrar o después) y en pagos a proveedores después; se adjunta a su factura o bill en Xero (R-43, R-77, R-78) | 14/12 |
| ⬜ 068 | Sheet espejo: un cobro anulado junto con su factura se borra reconociendo su fila por el ID con el que se escribió (R-72) | 14/12 |
| ⬜ 069 | La carga desde el sheet conserva las cuentas que solo viven en el ERP (Caja chica) y lo que apunta a ellas (R-71) | 15/12 |
| ✅ 070 | Sheet espejo: la fila nueva toma la validación de la fila modelo (casillas, listas) (R-72) | 15/12 (en el oficial) |

`python3 db/supabase.py eiygcmpsbopcgfgnxwhr db/migrations/0NN_….sql`, una por una. 040 se puede aplicar con
`datos_desde_sheet` todavía en *sí* (no encola nada); 044 en adelante, **después de apagar la carga desde el
sheet** (la carga vacía las tablas que usan).

## 2. Cambio de fuente: el sistema manda, el sheet es espejo (R-72, D-32)
- ⬜ Última carga desde el sheet original y **apagar** la tarea programada "Actualiza el ERP desde el sheet" (R-71).
- ⬜ **Destinos y filas del sheet original** con `etl/corte_sheet.py` (versionado; probado el 9/12: en la copia sus
  19,478 enlaces coinciden con los hechos a mano y en el original el 100% de ventas, cuotas y pagos tiene fila):
  1. `python3 etl/corte_sheet.py revisar eiygcmpsbopcgfgnxwhr` (después de la última carga: 0 vigentes sin fila).
  2. Leer con el conector `sheets.properties.sheetId,sheets.properties.title` del sheet original y guardar la respuesta.
  3. `python3 etl/corte_sheet.py destinos eiygcmpsbopcgfgnxwhr 1J9uiNYgqa8ptMTD9s3GSgmW1QZe_a4D2g8LQhMfENsY <respuesta>`.
  4. `python3 etl/corte_sheet.py enlazar eiygcmpsbopcgfgnxwhr`.
  5. Leer las filas modelo (`userEnteredValue`) y `python3 etl/corte_sheet.py modelo eiygcmpsbopcgfgnxwhr <respuesta>`:
     debe decir que tienen todas sus fórmulas (incluida la O del plan, §0).
- ⬜ **Comparar ida y vuelta** (`etl/sincronizar.py comparar`) contra el sheet original: cero diferencias.
- ⬜ `update config set datos_desde_sheet = false` (decisión del dueño de producto).
- ⬜ `update config set autodetraccion_desde = '<fecha del corte>'` (decisión del 14/12: el aviso de autodetracción,
  R-36, empieza con el corte; lo anterior no se revisa en el sistema).
- ⬜ **Ventas sin plan de pagos** (39 al 14/12: contratos de oct–dic sin líneas en el plan): crearles su plan según
  su plantilla, o anularlas si no van; con el sistema como fuente no aparecen en "Por facturar" sin plan.
- ⬜ **Proteger las pestañas espejo** del sheet original: nadie las edita a mano.

## 3. Escritura al sheet en segundos (D-37)
- ⬜ Secreto `GOOGLE_SERVICE_ACCOUNT` en el original (el mismo JSON de la copia).
- ⬜ Compartir el **sheet original** como Editor con `erp-sheet@manya-erp.iam.gserviceaccount.com` (sin notificar).
- ⬜ En Vault del original: `proyecto_url` (https://eiygcmpsbopcgfgnxwhr.supabase.co) y `xero_sync_token`
  (aleatorio; lo usan también las funciones de Xero).
- ⬜ Publicar la función `sheet-sync` (`db/funciones.py eiygcmpsbopcgfgnxwhr sheet-sync --sin-sesion`).
- ⬜ `update config set sheet_en_segundos = true`.
- ⬜ Comprobar con un registro real que se escribe y se verifica solo (sheet_escritura: escritura ok + verificación ok).

## 4. Xero (R-73, R-74, R-76)
- ⬜ Secretos `XERO_CLIENT_ID` y `XERO_CLIENT_SECRET` en el original (los mismos de la copia).
- ⬜ Confirmar que la dirección de retorno del original está registrada en la app de Xero "Manya APP".
- ⬜ Publicar las funciones `xero`, `xero-callback` y `xero-sync` (`--sin-sesion` para las dos últimas).
- ⬜ **Desconectar Xero en la copia** y conectar Templates desde el original (el plan gratis permite una sola
  conexión). Marcar Templates y Manya Media en Integraciones.
- ⬜ `update config set xero_modo_prueba = false`: desde el original las facturas entran **aprobadas** con su número
  real (en la copia, borrador "PRUEBA-…").
- ⬜ **Antes de desconectar la copia:** anular en la copia los comprobantes de prueba (E001-5000 a 5004, MM E001-1290 y los que se agreguen): sus borradores "PRUEBA-…" se eliminan solos en Xero (migración 060). Después, archivar en Xero los contactos "PRUEBA …".
- ⬜ Confirmar con el contador las cuentas de ingreso (tabla `xero_cuenta_venta`).
- ⬜ Revisar en Integraciones → Bancos de Xero que se vean las 8 cuentas elegidas con su saldo.

## 5. App del original (`make publicar-app`)
Todo esto ya está publicado y probado en https://manya-erp-copia.pages.dev:
- ⬜ **Monedas a la vista (R-08):** selector "Ver totales en US$ | S/", cada documento en su moneda con su equivalente,
  filtro por moneda y subtotal por moneda (Cobranza y Facturación; el resto de módulos se completa en la copia).
- ⬜ **Nueva venta** con equipo y partner obligatorios (R-40).
- ⬜ **Facturación → "Por facturar"**: cuotas cuya fecha prevista llegó o llega en 30 días, con botón Emitir (R-75).
- ⬜ **Configuración → Integraciones**: Xero (conectar, empresas, facturas enviadas y su PDF) y **Bancos de Xero**
  (elegir cuentas, empresa, uso, saldo).
- ⬜ **Resumen → "Saldos en bancos"**: disponible por empresa, detracciones y pauta aparte (R-76).
- ⬜ **Gerencia → Liquidez** por quincena, firme y con lo estimado (R-79). **Soles y dólares** en todas las pantallas (R-08).
- ⬜ **Por pagar** (menú Operación): registrar comprobante recibido con su archivo, aprobar, pagar con constancia (R-77).
- ⬜ **Tema claro por defecto** con selector Claro/Oscuro; la franja de la copia ya no tapa los paneles.
- ⬜ **Por pagar con su detalle** (líneas impresas, IGV incluido o no), **detracción** y pago marcado como detracción;
  panel del comprobante más ancho (R-77). Caja chica entre las cuentas para pagar (R-31).
- ⬜ **Integraciones → Sheet espejo**: bitácora de escrituras, verificaciones y avisos (filtro quitado y repuesto) (R-72).
- ⬜ **Integraciones → botón de actualizar bancos**: además de los saldos, envía al momento los cobros y pagos que esperaban
  un documento aprobado en Xero y lo que haya que anular (R-76, R-78).
- ⬜ Encabezado: con el sistema como fuente dice "Fuente: el sistema (el sheet es su espejo)".
- ⬜ Solo las cuentas en uso al registrar cobros y pagos (migración 059).
- ⬜ **Auditoría del 14/12:** Gerencia y tarjetas legibles en el celular; Liquidez separa lo firme de lo estimado; Ingreso
  cobrado en la moneda elegida; Ventas por categoría distingue mensual y proyecto; Facturación muestra el vencimiento;
  plan de pagos de la venta compacto; Configuración muestra el último intento del TC de SUNAT.

## 6. Datos de prueba que NO pasan al original
- HOLDINGD (V-008979, E001-5000) y los clientes "PRUEBA …" (V-008980 a V-008985, E001-5001 a 5004, MM E001-1290):
  solo existen en la copia y en el sheet copia (filas en amarillo).
- Las correcciones hechas a mano en la copia (Sypsoft y Aekansa al 0% de IGV, HOLDINGD con equipo y partner) ya
  están en el original por el sheet o son solo de prueba.
