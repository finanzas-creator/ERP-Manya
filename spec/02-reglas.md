# Reglas de negocio

Cada regla tiene un ID. El código y las pruebas citan el ID. Los valores marcados
como *(config)* se cambian en Configuración, no en el código.

## Ventas e ingresos
- **R-01** Una venta es un ciclo mensual o un proyecto de un servicio contratado. Su monto es el **precio al cliente**, **neto** (sin IGV), en su moneda (USD o PEN): es lo que se planifica, factura y cobra. Si parte del trabajo lo hace un proveedor, su costo se registra aparte como **costo de proveedor** de la venta.
- **R-02** La modalidad (mensual / proyecto) y la naturaleza (propio / terceros) son atributos del **servicio en el catálogo**. Nunca se deducen del nombre. La modalidad del catálogo es la sugerida: cada venta puede fijar otra (decisión del contrato; p. ej. un sitio web por suscripción mensual), y al renovar se conserva.
- **R-03** Servicios de **terceros** (Pauta, Influencers) se planifican, facturan y cobran, pero **no son venta ni ingreso**. Las comisiones sobre ellos sí lo son.
- **R-04** **Ventas del mes** = suma de la **venta neta** en USD (monto − costos de proveedor) de las ventas no anuladas y de naturaleza propia cuya **fecha de contrato** cae en ese mes.
- **R-05** **Ingresos del mes** (devengado), ventas no anuladas y propias:
  - mensual → todo en su **periodo de servicio** (por defecto, el mes de la fecha de contrato; editable);
  - proyecto → el monto se reparte en partes iguales entre los meses desde la fecha de inicio hasta la fecha de entrega (ambos incluidos). Sin fecha de entrega, todo cae en el mes de inicio.
- **R-06** Conversión a USD: ventas en PEN se dividen entre el **tipo de cambio del mes** (tabla de TC mensual).
- **R-07** La categoría y la línea de negocio de una venta vienen del catálogo (servicio → categoría → línea).

## Plan de pagos (cuotas)
- **R-10** Cada venta tiene una o más cuotas. La suma del neto de sus cuotas debe igualar el neto de la venta; la diferencia se muestra como **falta planificar**. Una diferencia dentro de la tolerancia de redondeo de R-33 cuenta como plan completo (y no se cobra); una venta de monto 0 no necesita cuotas.
- **R-11** Al crear una venta se elige una **plantilla de pago** (100% al inicio, 50/50, 60/40, 100% al finalizar…) que genera las cuotas. Después se pueden editar.
- **R-12** IGV de una cuota = neto × % IGV de la venta (18% por defecto *(config)*; 0% para clientes no domiciliados/exportación).
- **R-13** Lo facturado es un documento legal: el monto de una cuota con comprobante, y el % IGV o la moneda de una venta con cuotas facturadas, solo los puede corregir el **administrador**.
- **R-14** Una cuota con pagos registrados no se anula; primero se anulan sus pagos. Agregar una cuota sin monto la crea por lo que falta planificar.

## Comprobantes
- **R-20** Un comprobante pertenece a una empresa emisora. Su identidad es empresa + tipo + serie-número y no se repite.
- **R-21** Un comprobante agrupa una o más cuotas (pueden ser de varias ventas del mismo cliente). Su total es la suma de sus cuotas (neto + IGV): **nunca se digita**.
- **R-27** Un comprobante emitido no se borra ni se edita: se corrige con una **nota de crédito** (catálogo 09 SUNAT). Una nota **total** (anulación de la operación, error en el RUC, devolución total) deja la factura **sin efecto** y sus cuotas vuelven a *por facturar*: se vuelven a facturar o, si la venta se cayó, se anula la venta. "Anular" un comprobante (R-81) queda solo para registros hechos por error en el sistema.
- **R-28** Una nota **parcial** (descuento, devolución de una parte, ajuste) no puede superar lo que queda de la factura; se reparte entre sus cuotas en proporción a su neto, baja la deuda del cliente (con IGV) y baja el **ingreso** del mes en que se emite. Si luego la factura queda sin efecto, las parciales dejan de aplicar.
- **R-22** Detracción: aplica a facturas con IGV cuyo total supera **S/ 700** *(config)*; el porcentaje es **12%** *(config)* por servicios empresariales. El % se fija en el comprobante al emitirlo (es un dato legal impreso).
- **R-24** **Razones sociales de facturación:** un cliente es la cuenta comercial (p. ej. un grupo de empresas) y se le puede facturar a una o varias razones sociales, cada una con su tipo y N° de documento (RUC), nombre legal, dirección fiscal y correo para enviar comprobantes. Un documento pertenece a un solo cliente. Cada comprobante guarda la razón social a la que se **emitió** (dato legal impreso) y debe ser una del cliente de sus cuotas; el RUC que muestra un comprobante es el de esa razón social, nunca se deduce. Ventas, cobranza y rentabilidad siguen siendo por cliente. Las razones sociales y a cuál se emitió cada comprobante se toman del **registro de ventas** de SUNAT de cada empresa (cruce exacto por empresa + tipo + serie-número) o se registran en la app.
- **R-23** Vencimiento de una cuota: la fecha límite del comprobante (según cliente); si no tiene comprobante, la fecha límite de la cuota (según contrato).

## Pagos y cobranza
- **R-30** Un pago se registra contra una **cuota**, en una **cuenta bancaria**, con el monto recibido en la moneda de la cuenta y su tipo de cambio (1 si es USD). Monto USD = monto / TC.
- **R-31** Si la cuenta es de detracciones (Banco de la Nación), el pago cuenta como detracción. Es un atributo de la cuenta, no del nombre del banco.
- **R-32** Pagar un comprobante completo reparte el monto entre sus cuotas con saldo, en proporción a su saldo (se guardan pagos por cuota).
- **R-43** Un pago a una factura completa es **una operación bancaria** aunque se reparta entre cuotas: lleva su N° de operación y se anula entera (solo si se registró por error).
- **R-44** Una **devolución** es dinero que la empresa devuelve al cliente (p. ej. tras una nota de crédito): sale de una cuenta de la empresa emisora, no puede superar lo cobrado de la factura, cuenta en negativo en lo cobrado del mes y vuelve a abrir el saldo. Una cuota se puede anular cuando lo cobrado neto es cero.
- **R-33** Saldo de una cuota = total (neto + IGV) − pagos. Se considera pagada si el saldo es ≤ **5 USD** *(config)* y además ≤ **2.5% del total** *(config)*: absorbe diferencias de cambio y redondeo, pero nunca una detracción pendiente (12%).
- **R-34** Estado de una cuota: *por facturar* (sin comprobante) · *por cobrar* · *vencida* (hoy > vencimiento) · *pagada*.
- **R-35** Un comprobante está pagado al 100% cuando todas sus cuotas están pagadas. Su **fecha de pago completo** es la del pago que lo completó.
- **R-39** Manya son dos empresas independientes: **Templates Art SAC** (RUC 20524981042) y **Manya Media EIRL** (RUC 20606381132). Cada comprobante es de una de ellas (las series del sheet con prefijo "MM" son de Manya Media) y su pago debe entrar a una cuenta de esa misma empresa. Un pago que entró a la cuenta de la otra empresa se registra igual, pero queda marcado para regularizar entre empresas.
- **R-36** Si el cliente paga al banco el total de una factura con detracción (sin depositar la detracción), la agencia debe **autodetraerse**: depositar ella la detracción, en soles redondeados al sol. Queda como alerta pendiente hasta registrar el depósito con su **constancia de pago**. No cambia el saldo del cliente (ya pagó todo). Se exige para facturas emitidas desde una fecha *(config)*.
- **R-37** Un cliente es **moroso** si tiene deuda con más de **60 días** *(config)* de atraso. El dashboard muestra los morosos con su última gestión de cobranza. Cobranza muestra también la cartera **por cliente** ("¿quién nos debe?"): total por cobrar, vencido, mayor atraso y estado de la gestión; suma lo mismo que la cartera por comprobante.
- **R-38** Cada acción de cobranza (llamada, correo, acuerdo de pago…) se registra con fecha, detalle y, si lo hay, el compromiso de pago y el próximo paso. Estado de la gestión: *sin gestión* · *compromiso incumplido* (pasó la fecha prometida) · *seguimiento atrasado* (pasó la fecha del próximo paso) · *en gestión*.
- **R-47** **Etapa de cobranza** de un cliente, según el mayor atraso de su deuda vencida: *recordatorio* (1–30 días) · *gestión* (31 hasta el umbral de moroso, R-37) · *moroso* · *carta notarial* (más de **90** días *(config)*) · *cobranza judicial / demanda* (más de **180** *(config)*) · *evaluar provisión o castigo* (más de **365** *(config)*). Es una sugerencia para gerencia: no cambia la deuda ni registra gestiones.
- **R-45** **Ingreso cobrado (base caja):** lo cobrado en el mes, de las dos empresas, **sin IGV** y **sin la pauta de clientes** (ventas de naturaleza *terceros*), en soles. Es el "ingreso" del Cash Summary. Lo cobrado total se explica así: ingreso cobrado + IGV de lo propio + pauta de clientes (con su IGV) = todo lo que entró al banco, incluidas las detracciones. Los pagos en soles cuentan por su monto; los pagos en dólares, con el TC del mes (R-60). Cada concepto se muestra también por empresa.
- **R-46** **Cuentas por cobrar** (como en el balance) = por cada contrato firmado hasta hoy, su total con IGV menos lo cobrado; un saldo dentro de la tolerancia (R-33) no cuenta. Incluye lo que aún no se factura y la pauta de clientes. Se separa en: *facturado vencido* · *facturado por vencer* · *por facturar* (firmado, sin comprobante o sin plan de pagos). Es lo mismo que la columna "Pagos pendientes" de la pestaña Contratos del sheet.

## Comisiones
- **R-40** El % de comisión del partner se guarda en la venta (por defecto, el del servicio contratado).
- **R-41** Comisión de una cuota = neto USD de la cuota × %. Se **gana** en el mes en que su comprobante queda pagado al 100%, incluida la detracción.
- **R-42** Las comisiones pagadas se registran por persona y mes. Pendiente = ganado − pagado.

## Renovaciones
- **R-50** Un servicio contratado mensual activo vence en la **fecha fin** de su último ciclo (antes "Siguiente ciclo"). Los días para renovar se calculan contra hoy.
- **R-51** Renovar crea la siguiente venta copiando la anterior, con inicio = fin del ciclo anterior.
- **R-52** Un servicio contratado se marca *finalizado* cuando no se renueva.
- **R-55** **Estado de una renovación** (servicio mensual activo), según los días para vencer:
  *vigente* (faltan más de `renovacion_aviso_dias`, 30), *por vencer* (faltan 0 a 30),
  *vencida* (venció hace hasta `renovacion_gracia_dias`, 30, sin renovar: hay que decidir) y
  *caída* (venció hace más de 30 sin renovar: el cliente cuenta como caído, R-53). Se muestra cuántos
  ciclos lleva el servicio (ventas del servicio) y la deuda vencida del cliente, porque renovar a un
  cliente con deuda vencida es un riesgo. Las dos ventanas de días son configuración, no números en el código.

- **R-53** **Cliente caído:** tuvo ingreso en los últimos 12 meses y hoy no tiene ingreso este mes ni en adelante (proyectos en curso) ni servicios mensuales vigentes; un servicio vencido hace más de 30 días sin renovar ya no cuenta. Se muestra desde cuándo (el mes siguiente a su último ingreso), si era **recurrente** o de **proyecto**, y su ingreso mensual promedio de los últimos 3 meses (lo que se dejó de facturar).
- **R-54** **Retención mensual** (clientes recurrentes): de los clientes con ingreso recurrente el mes anterior, cuántos siguen este mes. Retenidos + perdidos = activos del mes anterior.

## Costos y rentabilidad (de macro a micro)
- **R-60** Los costos en PEN (planilla, comisiones, herramientas en soles) se convierten con el TC del mes.
- **R-61** **GP agencia** = ingresos − costos directos de ventas (costos de proveedor) − planilla − herramientas − comisiones pagadas. El costo de proveedor se resta una sola vez: aquí, no en los ingresos.
- **R-62** **GP por línea**: ingresos por línea; costos directos a la línea de su venta; planilla por sub-área → línea; Dirección se reparte por pesos *(config)*; herramientas por participación en el ingreso; el overhead (Administración, Comercial, RR.HH.) queda a nivel agencia.
- **R-63** **GP por equipo, cliente y venta**: el costo de planilla de cada equipo se reparte entre las ventas del equipo según su participación en el ingreso del mes. Ventas sin equipo quedan en "Sin equipo".
- **R-64** Diferencia de pauta = pauta facturada − consumo real. Es un control, no entra al GP.
- **R-65** **Equipo del mes:** cada persona de la planilla se cuenta **una sola vez** por mes, en su **modalidad principal** = el tipo de recibo (planilla, honorarios, factura…) por el que más cobra ese mes. **Costo promedio por persona** = costo de personal del mes ÷ personas; **ingreso por persona** = ingresos del mes (R-05) ÷ personas.
- **R-66** **Tablero de gerencia** (de lo macro a lo micro: agencia → equipo → líneas → clientes → cobranza → renovaciones). Metas *(config)*: margen ≥ **30%**, planilla ≤ **60%** de los ingresos, ventas del mes no más de **15%** bajo el promedio de los 6 meses anteriores, cobrado ≥ **85%** de los ingresos del mes. **Alertas** del mes, cada una con su dato, su meta y qué hacer: resultado negativo · planilla sobre la meta (cuánto ingreso falta o cuánta planilla sobra para llegar) · margen bajo la meta · planilla creciendo más que los ingresos en 12 meses · línea con resultado negativo · ventas bajo el promedio · cobrado bajo la meta · clientes en etapa de carta notarial o demanda (R-47) · clientes recurrentes perdidos en el mes (R-54). Se ordenan de lo macro a lo micro y por gravedad.

## Cierre, seguridad y trazabilidad
- **R-70** El cierre mensual bloquea la creación y modificación de registros de ese mes y fija su TC. Mientras el sheet sea la fuente (R-71) no se cierran meses en el ERP: cada carga reescribe la historia desde el sheet.
- **R-71** **Actualización desde el sheet** (mientras el sheet administrativo sea la fuente): el ERP se recarga desde el sheet automáticamente, en una sola transacción; si algo falla, nada cambia y el error queda en la bitácora de cargas. Se conserva lo que **solo vive en el ERP**: datos fiscales de las empresas, N° de cuenta y CCI, activo/inactivo de cuentas, las razones sociales de facturación de los clientes y a cuál se emitió cada comprobante (R-24), marcas agregadas, gestiones de cobranza, autodetracciones registradas y sus constancias, archivos PDF/XML de comprobantes, notas de crédito y el TC de los meses que el sheet no tiene. Lo demás (contratos, cuotas, comprobantes, pagos, planilla, herramientas, comisiones, catálogos) se registra **en el sheet**. No se aplica una carga que trae más de 2% *(config)* menos clientes, ventas, comprobantes, cuotas o pagos que los que hay. La app muestra la hora de la última carga. Mientras el sheet sea la fuente *(config)*, lo que viene de él **no se registra ni se edita en el ERP**: la base lo rechaza y la app no ofrece esos botones; solo se registra lo que vive en el ERP (datos fiscales, razones sociales de los clientes, N° de cuenta y CCI, marcas nuevas, gestiones, autodetracciones, archivos y notas de crédito).
- **R-72** **El sistema como fuente (y espejo en el sheet).** Cuando el negocio decide que el ERP es la fuente (`datos_desde_sheet` = no, D-32), **todo se registra en el sistema**: contratos, cuotas, comprobantes, pagos, planilla, herramientas y comisiones; la carga desde el sheet (R-71) se apaga. Durante la transición el sistema mantiene el **sheet administrativo como espejo** de lo comercial: cada venta, cuota, comprobante y pago registrado, cambiado o anulado se escribe en su pestaña (Contratos, Plan de facturación, Pagos de facturas) a más tardar en la siguiente hora. Solo se escriben las columnas que antes se digitaban; las fórmulas de cada fila se copian de la fila anterior y las fórmulas de columna completa no se tocan, así los IDs del sheet ("Marca - Servicio - dd/mm/aa" y "… : N° de recibo") siguen enlazando. Lo anulado se vacía de su fila. Cada escritura se verifica releyendo el sheet: lo que el sheet dice debe coincidir con el sistema (conteos y montos por contrato y por mes); si no coincide, se avisa y no se sigue escribiendo hasta revisarlo. Planilla, herramientas y comisiones viven solo en el sistema (el archivo "Profit and Loss" ya no se actualiza). Las pestañas espejo se protegen: nadie las edita a mano.
- **R-80** Roles: **Administrador** (todo, incluida configuración), **Tesorería** (clientes, ventas, cuotas, comprobantes, pagos y costos), **CEO** (solo lectura de KPIs).
- **R-81** Nada se borra: se anula con motivo. Lo anulado no suma en ningún cálculo.
- **R-82** Todo cambio queda en la bitácora: quién, cuándo, valor anterior y nuevo.
- **R-83** **Usuarios**: solo el Administrador invita (correo, nombre y rol), reenvía el acceso, cambia el rol y desactiva o reactiva. Nadie se borra (R-81): quien está desactivado no ve ningún dato. El estado se calcula: *invitado* (aún no creó su contraseña), *activo* (ya entró) o *desactivado*. Siempre debe quedar al menos un Administrador activo. Reenviar a un invitado repite la invitación; a uno activo le envía un enlace para crear una contraseña nueva. Los enlaces vencen a las 24 horas y la contraseña tiene al menos 8 caracteres.
