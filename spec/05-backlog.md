# Backlog

Estado: ✅ hecho · 🔄 en curso · ⬜ pendiente. Cada ítem se acepta cuando su regla tiene
prueba y la vista previa fue validada por el dueño de producto.

## R0 · Fundaciones
- ✅ Rendimiento: permisos evaluados una vez por consulta (la lista de ventas bajó de 13 s a 0.1 s en Supabase)
- ✅ Spec v1 (glosario, reglas, modelo, decisiones)
- ✅ Esquema de datos con catálogos, anulación y cierre mensual
- ✅ Vistas de cálculo únicas (saldos, estados, ventas, ingresos, comisiones, GP)
- ✅ Roles y permisos en la base (Administrador, Tesorería, CEO) + bitácora
- ✅ Migración del sheet con reporte de anomalías
- ✅ Pantalla Validación: cada mes, sistema vs sheet (ventas, planilla, herramientas, comisiones, consumo de pauta)
- ✅ Pruebas de reglas + pruebas doradas contra el sheet (ventas, cobranza por cuota y por contrato, renovaciones, consumo de pauta, costos)
- ✅ Pruebas automáticas en GitHub en cada cambio (reglas + compilación de la app)
- ✅ Repositorio GitHub · ✅ proyecto Supabase con migraciones y datos (igual a local) · 🔄 usuarios en Auth (administrador invitado; faltan Tesorería y CEO) · ✅ hosting Cloudflare Pages (https://manya-erp.pages.dev) · ⬜ respaldos (plan Pro)

## R1 · Ventas y plan de pagos
- ✅ Clientes (alta desde la venta) · ✅ lista y ficha de cliente (deuda, servicios, ventas) · ✅ edición de clientes y marcas · ✅ consulta de RUC en SUNAT · ✅ razones sociales de facturación por cliente, cargadas del registro de ventas SUNAT (R-24) · 🔄 faltan los registros de Manya Media 2023, 2025 y 2026
- ✅ Registrar venta (servicio contratado + ciclo) con plantilla de pago → cuotas
- ✅ Editar, agregar y anular cuotas; lo facturado solo lo corrige el administrador (R-13, R-14)
- ✅ Renovaciones: lista por vencer + renovar en un clic (R-51) · ✅ estados vigente / por vencer / vencida / caída, ciclos y aviso de deuda (R-55)
- ✅ Finalizar servicio contratado (R-52)
- ✅ Generar plan de pagos para ventas que no lo tienen
- ✅ Modalidad por venta (R-02, D-21) · ✅ elegirla al registrar la venta

- ✅ Actualización automática desde el sheet (cada 3 horas, D-28), en una transacción y conservando lo que solo vive en el ERP (R-71)

## R2 · Facturación y cobranza
- ✅ Emitir comprobante agrupando cuotas (detracción sugerida por R-22) · ✅ serie y número siguiente por empresa
- ✅ Facturación: todos los comprobantes por empresa, mes y estado; detalle con cuotas, pagos, notas y archivos PDF/XML
- ✅ Notas de crédito total y parcial (R-27, R-28) · ✅ una factura sin efecto se puede volver a facturar
- ✅ Datos fiscales de cada empresa (dirección, ubigeo, series, cuentas) y del cliente (tipo de documento, dirección, correo)
- ✅ Registrar pago de cuota / de comprobante completo (R-32)
- ✅ Ingreso cobrado base caja (= Cash Summary) y cuentas por cobrar por contrato (= balance y "Pagos pendientes" del sheet) (R-45, R-46)
- ✅ Cobranza: cartera por antigüedad · ✅ por cliente ("¿Quién nos debe?")
- ✅ Gestión de cobranza: morosos (+60 días) en el dashboard con su plan de acción; registro de llamadas, acuerdos y próximos pasos (R-37, R-38)
- ✅ Autodetracción (R-36): alerta cuando el cliente paga el total sin detracción, hasta subir la constancia · ⬜ revisar las 681 de 2021–2025 que el sheet marca sin detracción ingresada
- ✅ Revisión de datos: lista de ventas con plan descuadrado (426 al migrar)
- ✅ Anular pagos registrados por error · ✅ por operación completa (R-43) · ✅ devoluciones al cliente (R-44) · ✅ N° de operación bancaria
- ✅ Dos empresas (R-39): razón social y RUC; al pagar se proponen las cuentas de la empresa emisora; Revisión lista los 223 pagos que entraron a la cuenta de la otra empresa · ⬜ corregirlos en el sheet o regularizarlos
- ⬜ ¿Estado de resultados y cobranza por empresa? (hoy consolidado, D-06)

## R3 · Rentabilidad
- ✅ GP agencia y por línea (cálculo)
- ✅ Pantallas de GP agencia / línea / venta
- ✅ Planilla y gastos: ver, agregar, editar, anular y copiar del mes anterior (planilla, herramientas, comisiones pagadas)
- ✅ Cierre mensual y tipo de cambio desde Configuración (R-70) · ✅ TC venta SUNAT automático cada día a las 7:00 (D-14) · ✅ pesos de Dirección validados en la base (R-62)
- ✅ Estado de resultados de 12 meses (lo leen los tres roles)
- ✅ Pauta: facturada vs consumida por mes y por contrato (R-64) · ⬜ cargar el consumo real desde mar 2026 (el sheet llega a feb 2026; ya se puede registrar en cada venta)
- ⬜ GP por equipo y cliente (requiere unificar equipos de planilla y contratos)

## R4 · Insights
- ✅ Gerencia (R-66): alertas y qué hacer, agencia, equipo (R-65), líneas, clientes, cobranza por etapa (R-47) y renovaciones · ⬜ reparto del costo por equipo u horas para la rentabilidad por cliente · ⬜ correo semanal
- ✅ Dashboard: ventas, ingresos, recurrente, facturado, cobrado, GP, margen, cartera en dos miradas, ventas por categoría, top clientes, estructura de costos; cada tarjeta muestra cómo se calcula
- ✅ Cobros esperados 13 semanas (Cobranza), DSO y concentración top 5 (Resumen) · ✅ retención de clientes y clientes caídos (R-53, R-54) · ✅ evolución de ventas desde 2021 · ⬜ proyección que incluya renovaciones aún no registradas

## Después
- ⬜ Integración SUNAT API SIRE (RVIE): importar comprobantes emitidos de ambas empresas
- ⬜ Reclasificación del catálogo a la taxonomía BD_MAD
- ⬜ Control de pauta con consumo real (ManyaPulse)
- ✅ Registrar costos de proveedor (influencers, producción) y consumo de pauta desde la venta, con su GP o control de pauta
- ⬜ Alertas (vencimientos, renovaciones)
- ✅ Usuarios: invitar, reenviar acceso, cambiar rol y desactivar desde la app (R-83) · ⬜ correos de acceso en español (al pasar a Supabase Pro)
- 🔄 Invertir la fuente (R-72, D-31, D-32): el ERP registra y escribe el sheet administrativo como espejo · ✅ escritor y verificación ida y vuelta probados en la copia · 🔄 Xero en la copia: app creada, conexión (R-73) ✅ facturas emitidas de Templates y Manya Media como borrador (R-74) ⬜ cobros ⬜ bills con plan de cuentas ⬜ adjuntos ⬜ saldos de bancos · ⬜ corte el lunes 14/12 tras el visto bueno del viernes 11 · ⬜ Nubefact · ⬜ cuentas por pagar a Xero (bills) · ⬜ correo al cliente desde administracion@manya.pe · ⬜ guía para la asistente
- ⬜ **Monedas a la vista (R-08)**, pedido del 9/12 (primero una vista previa en la copia para aprobar): selector "Ver en US$ | S/" en todas las pantallas (US$ por defecto, TC del mes del sistema) · cada documento en su moneda con su equivalente · filtro por moneda en comprobantes emitidos y recibidos (facturas, boletas, recibos) · cuentas por cobrar y por pagar con subtotal en soles, subtotal en dólares y total equivalente
- ⬜ **Plan de cuentas de Xero en el sistema** (pedido del 9/12; cuentas confirmadas en D-36; IA propone la cuenta de cada factura o recibo y el financista autoriza cambios, aviso por correo; documentos por pagar con su adjunto: a Xero al aprobarse el documento y el pago al pagarse, contra su banco): traer el plan de cuentas de Xero como catálogo (código, nombre, tipo, impuesto), marcar las cuentas "en uso" y que cada registro lleve su cuenta (sugerida por servicio, tipo de gasto, herramienta, persona o comisión; editable al registrar), para ingresos y gastos: ventas, proveedores, herramientas, planilla, comisiones y gastos fijos. Lo emitido y lo recibido va a Xero con esa cuenta
- ⬜ **Pendientes de la prueba del 8/12 en la copia:** cobros a Xero (aprobar una factura de prueba, registrar el cobro y anularla) · confirmar con el contador las cuentas de ingreso de D-34 · facturas recibidas → Xero con su plan de cuentas y adjunto · saldos de bancos de Xero eligiendo cuáles · comisiones automáticas verificadas contra el sheet (R-41, sin pauta) · fecha de próximo cobro en herramientas · corregir en el catálogo la línea "Proformace" → "Performance" · la detracción en soles enteros deja céntimos de diferencia en USD (revisar tolerancia)
- ✅ Mientras el sheet sea la fuente, la app no ofrece registrar lo que viene del sheet y la base lo rechaza (R-71, D-27)
- ✅ Catálogos editables en Configuración (servicios, categorías, líneas, cuentas, personas, equipos, sub-áreas, tipos de gestión) · ⬜ plantillas de plan de pagos
- ⬜ Tipo de recibo y forma de pago de la planilla como catálogos (hoy texto con sugerencias)
- ✅ Ventas y Facturación: periodo por mes, año o toda la historia, y búsqueda en toda la historia; Clientes busca también entre los inactivos · ⬜ pulir la estética del selector de periodo
- ⬜ **Recordatorio por correo de lo por facturar (R-75)** a la administradora, junto con el envío de correos (avisos al financista, resumen semanal a la CEO).
- ⬜ **Lectura de PDF con IA (Por pagar)** — decidido el 14/12, se hace después del corte, en el original: botón "Leer con IA" al registrar un comprobante recibido; llena proveedor, número, fechas, moneda, importe, IGV, detracción, retención y todas las líneas, y sugiere la cuenta; tesorería revisa antes de guardar. Modelo Claude Opus 5.5 (≈ US$ 0.02–0.06 por factura). Requiere la clave `ANTHROPIC_API_KEY` en los secretos de Supabase del original (platform.claude.com → API Keys). Después, lo mismo para comprobantes emitidos con Nubefact.
- ⬜ **Correo semanal a la CEO** (liquidez, GP, KPIs, alertas) y avisos por correo (financista: cambio de cuenta; administradora: lo por facturar). Requiere un proveedor de correo (p. ej. Resend) con su clave en los secretos de Supabase: decisión del dueño de producto.
- ⬜ **Utilidad neta** en Gerencia: GP − gastos fijos (alquiler, contabilidad, servicios…) − impuestos. Los gastos fijos entran desde Por pagar (R-77) desde el corte; con un mes registrado se puede mostrar.
- ⬜ **Propuesta:** en un proyecto con cuota "al finalizar", pedir la fecha de entrega al registrar la venta (hoy, sin ella, la cuota final toma la fecha del contrato y aparece atrasada en "Por facturar"; p. ej. la prueba Constructora Andina).
- ⬜ **Prueba de cobros → Xero (R-78):** aprobar en Xero una factura PRUEBA (p. ej. PRUEBA-E001-5000); en la hora siguiente el sistema registra su cobro en BCP - USD. Luego anular la factura en Xero.

- ⬜ **Cuenta sugerida al registrar un comprobante recibido (R-77, D-35, D-36), para todos los tipos de gasto, no solo herramientas:** 1) la del último comprobante aprobado del mismo proveedor; 2) si es nuevo en el sistema, la que Xero usó en sus bills anteriores (traer el historial de Xero por RUC); 3) si no hay historial, la del **tipo de gasto** como catálogo con su cuenta: planilla por concepto y área (operativo 9311/93214/93215/93291, administrativo 94211/94214/94215/94291, Marcom 95211/95314/95215/95291), mensajería y mantenimiento 94219, comisiones (mensual 91411, proyecto 91311, hosting 91211), herramientas (uso interno de Manya 94324, proveedores de internet 93331, hosting 91212, herramientas a vender 91215), gastos de oficina y servicios 94110/94366, contador y legales 94342/94343, bancos e ITF 94390/94412. YUCA (Google Workspace) quedó aprobada en la copia con 94366: corresponde 93331.
- ⬜ **Cobrar varias facturas con un depósito:** hoy se registra factura por factura con el mismo N° de operación (cada factura se reparte entre sus servicios, R-32, y a Xero va un pago por factura). Propuesta: un solo formulario que elija las facturas y reparta el depósito.
- ⬜ **Confirmar Caja chica** (pedido del 14/12): hoy es solo para pagos y compras, de las dos empresas (migración 056). El dueño de producto la confirma después (recordatorio programado).
- **Decisiones de la auditoría del 14/12 (dueño de producto):** 1) ✅ **Autodetracciones:** el aviso empieza con el corte (copia: 14/12/2026; original: paso del corte). 2) ⬜ **Grupo Norte V-008707 (Pauta):** contrato USD 15,905 y sus líneas facturadas suman USD 17,403.50: lo corrigen en el sheet. 3) ⬜ **39 ventas sin plan de pagos** (oct 6, nov 6, dic 27): crear su plan al corte (06-corte §2). 4) ⬜ **Catálogo:** "Paid Media" está en la categoría "Producción audiovisual" y la línea "Proformace" debe decir "Performance". 5) ✅ **Morosos:** una deuda de hasta USD 13 se tolera (R-37, migración 062). 6) ⬜ Planilla de diciembre parcial: 9 personas de noviembre aún sin registrar en diciembre; el GP del mes en curso es provisional.

## Nubefact — segunda etapa (R-86)
- Notas de crédito y débito **a Xero** (hoy solo se registran en el sistema): como *Credit Note* aplicada a su factura, con el **mismo prefijo "MM " en Manya Media** (todo documento de Manya Media en Xero lleva "MM ": facturas, boletas, notas y bills).
- Notas de crédito y débito electrónicas. Series (Templates y Manya Media): nota de crédito de factura **FC01**, nota de débito de factura **FD01**, nota de crédito de boleta **BC01**, nota de débito de boleta **BD01**.
- Anulación en SUNAT (comunicación de baja) al anular en el sistema un comprobante electrónico.
- Comprobantes con IGV 0% (exportación / no domiciliados).
