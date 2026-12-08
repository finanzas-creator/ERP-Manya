-- R-73: conexión con una organización de Xero (OAuth 2.0 estándar).
-- El token de renovación vive cifrado en Vault; solo las funciones del servidor (service_role) lo leen.

create table xero_conexion (
  id             smallint primary key default 1 check (id = 1),     -- una sola organización (R-73)
  tenant_id      text not null,
  organizacion   text not null,
  conectado_por  uuid references usuario(id),
  conectado_en   timestamptz not null default now(),
  renovado_en    timestamptz,                                        -- última renovación del token (hecho)
  scopes         text,
  token_secreto  uuid not null,                                      -- id del secreto en vault.secrets
  caida_en       timestamptz,                                        -- última renovación fallida (hecho)
  caida_error    text
);
alter table xero_conexion enable row level security;
-- La app no lee la tabla: lee la vista, sin el id del secreto.

-- Autorizaciones en curso: el "state" de OAuth amarra la vuelta de Xero a quien la pidió.
create table xero_autorizacion (
  state       text primary key,
  usuario_id  uuid not null references usuario(id),
  volver      text not null,                                         -- dirección de la app a la que se vuelve
  creado_en   timestamptz not null default now()
);
alter table xero_autorizacion enable row level security;

-- Lo que la app muestra (R-73). Estado calculado: caída si la última falla es posterior a la última renovación.
create view v_xero_conexion with (security_invoker = false) as
select c.organizacion, c.conectado_en, u.email as conectado_por, c.renovado_en, c.scopes,
       case when c.caida_en is not null and c.caida_en > coalesce(c.renovado_en, c.conectado_en)
            then 'caida' else 'activa' end as estado,
       c.caida_en, c.caida_error
from xero_conexion c left join usuario u on u.id = c.conectado_por
where (select app_rol()) = 'admin';
revoke all on v_xero_conexion from anon;
grant select on v_xero_conexion to authenticated;

-- ---------- Solo para las funciones del servidor (service_role)
create function xero_iniciar(p_state text, p_usuario uuid, p_volver text) returns void
language sql security definer set search_path = public as $$
  delete from xero_autorizacion where creado_en < now() - interval '15 minutes';
  insert into xero_autorizacion (state, usuario_id, volver) values (p_state, p_usuario, p_volver);
$$;

-- Consume el state (una sola vez, válido 15 minutos) y devuelve quién lo pidió y a dónde volver.
create function xero_consumir_state(p_state text) returns table (usuario_id uuid, volver text)
language sql security definer set search_path = public as $$
  delete from xero_autorizacion a where a.state = p_state and a.creado_en >= now() - interval '15 minutes'
  returning a.usuario_id, a.volver;
$$;

create function xero_guardar_conexion(p_tenant text, p_organizacion text, p_usuario uuid, p_refresh text, p_scopes text)
returns void language plpgsql security definer set search_path = public as $$
declare v_secreto uuid;
begin
  select token_secreto into v_secreto from xero_conexion where id = 1;
  if v_secreto is null then
    v_secreto := vault.create_secret(p_refresh, 'xero_refresh_token', 'R-73: token de renovación de Xero');
  else
    perform vault.update_secret(v_secreto, p_refresh);
  end if;
  insert into xero_conexion (id, tenant_id, organizacion, conectado_por, conectado_en, renovado_en, scopes, token_secreto)
  values (1, p_tenant, p_organizacion, p_usuario, now(), now(), p_scopes, v_secreto)
  on conflict (id) do update set tenant_id = excluded.tenant_id, organizacion = excluded.organizacion,
    conectado_por = excluded.conectado_por, conectado_en = now(), renovado_en = now(), scopes = excluded.scopes,
    token_secreto = excluded.token_secreto, caida_en = null, caida_error = null;
end $$;

-- Token de renovación vigente y organización (para llamar a Xero).
create function xero_credencial() returns table (tenant_id text, refresh_token text)
language sql security definer set search_path = public as $$
  select c.tenant_id, s.decrypted_secret from xero_conexion c join vault.decrypted_secrets s on s.id = c.token_secreto
  where c.id = 1;
$$;

-- Xero rota el token en cada renovación: se guarda el nuevo (R-73).
create function xero_rotar(p_refresh text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform vault.update_secret((select token_secreto from xero_conexion where id = 1), p_refresh);
  update xero_conexion set renovado_en = clock_timestamp() where id = 1;
end $$;

create function xero_marcar_caida(p_error text) returns void
language sql security definer set search_path = public as $$
  update xero_conexion set caida_en = clock_timestamp(), caida_error = left(p_error, 500) where id = 1;
$$;

create function xero_desconectar() returns void
language sql security definer set search_path = public as $$
  delete from vault.secrets where id = (select token_secreto from xero_conexion where id = 1);
  delete from xero_conexion where id = 1;
$$;

do $$
declare f text;
begin
  foreach f in array array['xero_iniciar(text,uuid,text)', 'xero_consumir_state(text)',
    'xero_guardar_conexion(text,text,uuid,text,text)', 'xero_credencial()', 'xero_rotar(text)',
    'xero_marcar_caida(text)', 'xero_desconectar()'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;
