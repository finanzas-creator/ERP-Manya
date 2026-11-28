# Modelo de datos

**Regla de oro:** se guardan **hechos** (lo que pasó o lo que alguien decidió). Todo lo
demás se **calcula** en vistas. Si un número se puede calcular, no tiene columna.

## Qué se guarda

```
CATÁLOGOS (los edita el administrador)
  empresa                Templates · Manya Media
  linea_negocio          Performance · Proyectos · Inbound
  categoria  → línea     Performance, Gestión de medios, UX/UI, Soporte…
  servicio   → categoría  + modalidad (mensual/proyecto) + naturaleza (propio/terceros)
  equipo · persona · cuenta_bancaria (+ es_detraccion) · plantilla_pago
  tipo_cambio_mensual (+ fuente) · tipo_cambio_sunat (diario, automático) · sub_area (+ grupo de costo) · peso_direccion · config

OPERACIÓN (registra tesorería)
  cliente ─< marca
  cliente ─< razon_social (documento, nombre legal, dirección fiscal, correo)   [solo ERP, R-24]
  comprobante ── razon_social (a quién se emitió)                              [solo ERP, R-24]
  servicio_contratado (cliente, marca, servicio, estado)
    ├─< gestion_cobranza (fecha, tipo, detalle, compromiso, próximo paso)   [por cliente]
    └─< venta (fecha_contrato, fecha_fin, periodo_servicio, moneda, monto_neto, %IGV,
               equipo, partner, %comisión)
          ├─< costo_directo (proveedor | consumo de pauta)
          └─< cuota (concepto, monto_neto, fecha_límite) ──> comprobante (empresa, tipo,
                │                                              serie-número, emisión,
                │                                              vencimiento, %detracción)
                └─< pago (fecha, cuenta, monto, TC)

COSTOS
  planilla (persona, sub-área, equipo, costo) · herramienta_gasto · comision_pago

CONTROL
  usuario (rol, activo; estado calculado con Auth: invitado / activo / desactivado, R-83) · auditoria · cierre_mensual
  referencia_sheet (totales que reportaba el sheet al migrar: un hecho, para validar)
```

## Qué se calcula (vistas)

| Vista | Responde | Reglas |
|---|---|---|
| `v_venta_base` | Venta con catálogo y monto en USD | R-02, R-06, R-07 |
| `v_cuota` | Total, pagado (banco/detracción), saldo, vencimiento, estado | R-12, R-23, R-30–R-34 |
| `v_comprobante` | Totales, detracción, pagado al 100% y cuándo | R-21, R-22, R-35 |
| `v_venta` | Planificado, falta planificar, facturado, cobrado, estados | R-10 |
| `v_cobranza` | Cartera pendiente con antigüedad | R-34 |
| `v_renovacion` | Servicios mensuales activos, días para vencer, estado (vigente, por vencer, vencida, caída), ciclos y deuda vencida del cliente | R-50, R-55 |
| `v_ventas_mes` | Ventas por fecha de contrato | R-03, R-04 |
| `v_ingreso_venta_mes` / `v_ingresos_mes` | Ingresos por mes de ejecución | R-05 |
| `v_comision_cuota` / `v_comision_persona_mes` | Comisión ganada vs pagada | R-41, R-42 |
| `v_costo_directo` | Cada costo de proveedor o consumo de pauta con su monto en USD (única conversión) | R-01, R-61, R-64 |
| `v_costos_mes` | Planilla, herramientas, comisiones y directos en USD | R-60 |
| `v_gp_agencia_mes` → `v_gp_linea_mes` → `v_gp_venta` | GP de macro a micro (cuadran entre sí) | R-61–R-63 |
| `v_control_pauta` | Pauta facturada vs consumida | R-64 |
| `v_planilla_usd`, `v_herramienta_usd`, `v_comision_pago_usd` | Detalle de cada costo con su monto en USD (única conversión) | R-60 |
| `v_planilla_grupo_mes` | Planilla del mes por tipo de recibo y por área | R-60 |
| `v_ventas_cliente_mes` | Ventas del mes por cliente (top clientes) | R-04 |
| `v_control_pauta_mes` | Pauta facturada vs consumida por mes | R-64 |
| `v_validacion_mes` | Cada mes, el total del sistema vs el que reportaba el sheet (`referencia_sheet`) | R-04, R-60, R-64 |
| `v_proyeccion_cobros` | Saldo por cobrar por semana de vencimiento (vencido, facturado, por facturar) | R-23, R-33 |
| `v_morosidad` | Clientes con deuda vencida, su última gestión y estado (sin gestión, compromiso incumplido…) | R-37, R-38 |
| `v_cliente_mes` · `v_retencion_mes` · `v_cliente_caido` | Ingreso por cliente y mes; retención mensual de recurrentes; clientes caídos | R-53, R-54 |
| `carga_sheet` · `preparar_carga()` · `aplicar_carga()` | Bitácora de actualizaciones desde el sheet; esquema de carga y reemplazo en una transacción conservando lo que solo vive en el ERP | R-71 |
| `v_cobrado_mes` | Ingreso cobrado base caja por mes y empresa (sin IGV ni pauta), y su cuadre con lo cobrado total: + IGV + pauta de clientes; detracciones | R-45 |
| `v_cxc_venta` | Cuentas por cobrar por contrato: total con IGV − cobrado, en vencido, por vencer y por facturar | R-46 |
| `v_cobranza_cliente` | Cartera por cliente ("¿Quién nos debe?"): por cobrar, vencido, mayor atraso, gestión | R-37 |
| `v_cliente` | Ficha del cliente: servicios activos, ventas 12 meses, por cobrar, vencido | R-33, R-52 |
| `v_kpi_mes`, `v_kpi_hoy`, `v_kpi_linea_mes`, `v_kpi_gp_mes`, `v_kpi_ingresos_mes`, `v_kpi_ventas_categoria_mes`, `v_kpi_ventas_cliente_mes`, `v_kpi_pauta_mes` | Indicadores de lectura para los tres roles (el CEO no lee tablas operativas) | R-80 |

## Equivalencias con el sheet

| Sheet | Sistema |
|---|---|
| Contratos (fila) | `venta` |
| ID del servicio contratado | `servicio_contratado` |
| Tipo de servicio / Servicio contratado | `categoria` / `servicio` |
| Plan de facturación (fila) | `cuota` |
| N° de recibo | `comprobante` (una factura agrupa varias cuotas) |
| Pagos de facturas | `pago` |
| Siguiente ciclo | `venta.fecha_fin` |
| Estado de renovación, Pagos hechos, Falta planificar, ¿Factura cancelada?… | calculados en vistas |
| Ventas / Ventas por mes | `v_ventas_mes` |
| Cobranzas pendientes / según factura | `v_cobranza` |
| Ganancia y pérdida | `v_gp_*` |
| Pauta / Comisión sobre la pauta | `v_control_pauta`, servicios de terceros |
