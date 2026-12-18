-- 086 · Nuevo tipo de comprobante: nota de débito (R-90). Va solo: el valor nuevo se usa desde la siguiente migración.
alter type tipo_comprobante add value if not exists 'nota_debito';
