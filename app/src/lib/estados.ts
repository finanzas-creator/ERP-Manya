// Etiquetas y tonos de los estados que calculan las vistas. Único lugar donde se traducen.
export type Tono = 'good' | 'warning' | 'critical' | 'neutral' | 'info'

export const ESTADOS: Record<string, { label: string; tono: Tono }> = {
  // cuota / cobro (R-34)
  pagada: { label: 'Pagada', tono: 'good' },
  por_cobrar: { label: 'Por cobrar', tono: 'warning' },
  vencida: { label: 'Vencida', tono: 'critical' },
  por_facturar: { label: 'Por facturar', tono: 'neutral' },
  sin_plan: { label: 'Sin plan de pagos', tono: 'critical' },
  // plan de pagos (R-10)
  cuadra: { label: 'Plan completo', tono: 'good' },
  falta_planificar: { label: 'Falta planificar', tono: 'warning' },
  sobre_planificado: { label: 'Plan excede venta', tono: 'critical' },
  // servicio contratado (R-52)
  activo: { label: 'Activo', tono: 'good' },
  finalizado: { label: 'Finalizado', tono: 'neutral' },
  // renovación (R-55); 'vencida' usa la etiqueta de arriba
  vigente: { label: 'Vigente', tono: 'good' },
  por_vencer: { label: 'Por vencer', tono: 'warning' },
  caida: { label: 'Caída', tono: 'neutral' },
  // conexión con Xero (R-73)
  xero_activa: { label: 'Conectado', tono: 'good' },
  xero_caida: { label: 'Conexión caída', tono: 'critical' },
  // comprobante (R-27, R-81)
  sin_efecto: { label: 'Sin efecto (NC)', tono: 'neutral' },
  anulado: { label: 'Anulado', tono: 'neutral' },
  // comprobante recibido (R-77); 'anulado' usa la etiqueta de arriba
  por_aprobar: { label: 'Por aprobar', tono: 'info' },
  // comisión de venta del mes (R-91)
  aprobado: { label: 'Aprobado', tono: 'good' },
  sheet: { label: 'Del sheet', tono: 'neutral' },
  en_curso: { label: 'En curso', tono: 'neutral' },
  por_pagar: { label: 'Por pagar', tono: 'warning' },
  pago_parcial: { label: 'Pago parcial', tono: 'warning' },
  vencido: { label: 'Vencido', tono: 'critical' },
  pagado: { label: 'Pagado', tono: 'good' },
  // gestión de cobranza (R-38)
  sin_gestion: { label: 'Sin gestión', tono: 'critical' },
  compromiso_incumplido: { label: 'Compromiso incumplido', tono: 'critical' },
  seguimiento_atrasado: { label: 'Seguimiento atrasado', tono: 'warning' },
  en_gestion: { label: 'En gestión', tono: 'good' },
  // usuario (R-83); 'activo' usa la etiqueta de arriba
  invitado: { label: 'Invitado', tono: 'warning' },
  desactivado: { label: 'Desactivado', tono: 'neutral' },
  // antigüedad (v_cobranza)
  al_dia: { label: 'Al día', tono: 'good' },
  '1-30': { label: '1–30 días', tono: 'warning' },
  '31-60': { label: '31–60 días', tono: 'warning' },
  '61-90': { label: '61–90 días', tono: 'critical' },
  '>90': { label: 'Más de 90 días', tono: 'critical' },
}

export const TRAMOS = ['al_dia', '1-30', '31-60', '61-90', '>90'] as const

export const ROLES = {
  admin: 'Administrador',
  tesoreria: 'Tesorería',
  ceo: 'CEO',
  lector: 'Lector',
} as const

/** R-24: tipos de documento de una razón social (catálogo 06 SUNAT). */
export const DOCUMENTO: Record<'RUC' | 'DNI' | 'CE' | 'PASAPORTE' | 'SIN_DOCUMENTO', string> = {
  RUC: 'RUC', DNI: 'DNI', CE: 'Carné de extranjería', PASAPORTE: 'Pasaporte', SIN_DOCUMENTO: 'Sin documento',
}

/** Tipos de comprobante emitido, con su nombre para mostrar (un solo lugar para todas las pantallas). */
export const TIPO_COMPROBANTE: Record<string, string> = {
  factura: 'Factura', boleta: 'Boleta', nota_debito: 'Nota de débito', recibo_honorarios: 'Recibo por honorarios', comanda: 'Comanda',
}
