-- 060 · Lo que se anula en el sistema también se anula en Xero (R-74, R-77, R-81).
-- Un comprobante emitido o recibido que se anula en el sistema: si ya está en Xero, se anula allá (un borrador se elimina,
-- uno aprobado se anula con Void) después de que se eliminen sus pagos (R-78); si nunca llegó, se descarta su envío.

alter table xero_documento drop constraint xero_documento_estado_check,
  add constraint xero_documento_estado_check
    check (estado in ('pendiente', 'enviado', 'error', 'por_anular', 'anulado'));

create function xero_encolar_anulacion() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.anulado_en is not null and old.anulado_en is null then
    update xero_documento x
    set estado = case when x.estado = 'enviado' then 'por_anular' else 'anulado' end, intentos = 0, ultimo_error = null
    where x.estado <> 'anulado'
      and ((tg_table_name = 'comprobante' and x.comprobante_id = new.id)
        or (tg_table_name = 'documento_recibido' and x.documento_recibido_id = new.id));
  end if;
  return null;
end $$;
create trigger comprobante_xero_anular after update of anulado_en on comprobante
  for each row execute function xero_encolar_anulacion();
create trigger documento_recibido_xero_anular after update of anulado_en on documento_recibido
  for each row execute function xero_encolar_anulacion();

-- Lo que hay que anular en Xero; espera mientras alguno de sus pagos siga por eliminar (Xero no anula con pagos).
create function xero_anulaciones_pendientes(p_limite int default 10) returns jsonb
language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('documento', x.id, 'xero_id', x.xero_id, 'numero', x.xero_numero) order by x.id), '[]')
  from (select * from xero_documento x
        where x.estado = 'por_anular' and x.intentos < 5 and x.xero_id is not null
          and not exists (select 1 from xero_pago p where p.estado = 'por_eliminar'
                            and (p.comprobante_id = x.comprobante_id
                                 or p.pago_recibido_id in (select r.id from pago_recibido r where r.documento_id = x.documento_recibido_id)))
        order by x.id limit p_limite) x
$$;

create function xero_anulacion_resultado(p_documento bigint, p_ok boolean, p_estado text, p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_documento set
    estado = case when p_ok then 'anulado' else 'por_anular' end,
    xero_estado = coalesce(p_estado, xero_estado),
    intentos = case when p_ok then 0 else intentos + 1 end,
    ultimo_error = case when p_ok then null else left(p_error, 500) end
  where id = p_documento
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_anulaciones_pendientes(int)', 'xero_anulacion_resultado(bigint,boolean,text,text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- xero-sync cada minuto también si hay algo por anular en Xero.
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
                        where x.intentos < 5 and (x.estado = 'por_eliminar' or (x.estado in ('pendiente', 'error') and d.xero_estado = 'AUTHORISED'))))
        and exists (select 1 from vault.decrypted_secrets where name = 'xero_sync_token')
    $job$);
  end if;
end $$;
