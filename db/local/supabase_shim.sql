-- Solo para desarrollo local con Postgres puro: replica lo mínimo que Supabase ya trae
-- (roles anon/authenticated y auth.uid()). En Supabase NO se aplica.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then
    create role authenticator login password 'authenticator' noinherit;
  end if;
end $$;
grant anon, authenticated to authenticator;
create schema if not exists auth;
grant usage on schema auth to anon, authenticated;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(coalesce(current_setting('request.jwt.claim.sub', true),
                (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')), '')::uuid
$$;
-- Lo mínimo de auth.users que leen las vistas de usuarios (R-83).
create table if not exists auth.users (id uuid primary key, email text, invited_at timestamptz,
  email_confirmed_at timestamptz, last_sign_in_at timestamptz);
grant usage on schema public to anon, authenticated;
-- Igual que Supabase: sin JIT (en estas consultas su compilación cuesta más de lo que ahorra).
do $$ begin execute format('alter database %I set jit = off', current_database()); end $$;
-- Lo mínimo de Vault (R-73): en local el secreto no se cifra; en Supabase sí.
create schema if not exists vault;
create table if not exists vault.secrets (id uuid primary key default gen_random_uuid(), name text, description text, secret text);
create or replace view vault.decrypted_secrets as select id, name, description, secret, secret as decrypted_secret from vault.secrets;
create or replace function vault.create_secret(new_secret text, new_name text default null, new_description text default '')
returns uuid language sql as $$ insert into vault.secrets (secret, name, description) values (new_secret, new_name, new_description) returning id $$;
create or replace function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null, new_description text default null, new_key_id uuid default null)
returns void language sql as $$ update vault.secrets set secret = coalesce(new_secret, secret) where id = secret_id $$;
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin; end if;
end $$;
