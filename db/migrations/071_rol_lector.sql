-- 071 · Rol Lector (R-80): ve todo lo que ve Tesorería (operación, análisis, costos, archivos), sin registrar,
-- editar ni anular nada. No ve Configuración, Usuarios ni la bitácora (siguen solo del Administrador).
set client_min_messages = warning;
alter type rol add value if not exists 'lector';

-- Una política de lectura más por cada tabla que hoy lee Tesorería (las de escritura no cambian: el Lector no tiene).
do $$
declare t text;
begin
  for t in select distinct tablename from pg_policies
           where schemaname = 'public' and cmd in ('SELECT', 'ALL') and qual like '%tesoreria%' loop
    execute format('drop policy if exists lector_lee on public.%I', t);
    execute format('create policy lector_lee on public.%I for select to authenticated using ((select app_rol())::text = %L)', t, 'lector');
  end loop;
  -- y los archivos (comprobantes, recibidos, constancias), solo para verlos
  if to_regclass('storage.objects') is not null then
    execute 'drop policy if exists lector_archivos on storage.objects';
    execute $p$create policy lector_archivos on storage.objects for select to authenticated
             using (bucket_id in ('constancias', 'comprobantes', 'recibidos') and (select public.app_rol())::text = 'lector')$p$;
  end if;
end $$;
