-- 065 · Un cobro o pago que espera a que su documento se apruebe en Xero se envía solo, a lo más 5 minutos
-- después de aprobarlo (antes esperaba a la actualización de bancos de cada hora o al botón de Integraciones). R-78.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and to_regnamespace('net') is not null then
    perform cron.schedule('xero-sync', '* * * * *', $job$
      select net.http_post(
        url := (select decrypted_secret from vault.decrypted_secrets where name = 'proyecto_url') || '/functions/v1/xero-sync',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'xero_sync_token')),
        body := '{}'::jsonb, timeout_milliseconds := 60000)
      where (exists (select 1 from public.xero_documento where estado in ('pendiente', 'error', 'por_anular') and intentos < 5)
             or jsonb_array_length(public.xero_adjuntos_pendientes(1)) > 0
             or exists (select 1 from public.xero_pago x join public.xero_documento d
                          on d.comprobante_id = x.comprobante_id
                          or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED')))
             -- R-78: cada 5 minutos, si un cobro o pago espera a que aprueben su documento en Xero, se pregunta si ya se aprobó
             or (extract(minute from now())::int % 5 = 0
                 and exists (select 1 from public.xero_pago x join public.xero_documento d
                               on d.comprobante_id = x.comprobante_id
                               or d.documento_recibido_id = (select r.documento_id from public.pago_recibido r where r.id = x.pago_recibido_id)
                             where x.intentos < 5 and x.estado in ('pendiente', 'error') and d.estado = 'enviado'
                               and d.xero_estado in ('DRAFT', 'SUBMITTED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
