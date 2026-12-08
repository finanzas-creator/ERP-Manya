-- R-73: conexión con Xero. El token vive en Vault; la app solo ve la vista y solo el Administrador.
insert into usuario (id, email, rol) values
  ('00000000-0000-0000-0000-0000000000f1', 'admin-x@manya.pe', 'admin'),
  ('00000000-0000-0000-0000-0000000000f2', 'teso-x@manya.pe', 'tesoreria');

-- el state se usa una sola vez
select xero_iniciar('st-1', '00000000-0000-0000-0000-0000000000f1', 'https://app');
do $$ begin
  assert (select count(*) from xero_consumir_state('st-1')) = 1, 'R-73 el state vale una vez';
  assert (select count(*) from xero_consumir_state('st-1')) = 0, 'R-73 el state no se reutiliza';
end $$;
-- un state vencido no sirve
insert into xero_autorizacion values ('st-viejo', '00000000-0000-0000-0000-0000000000f1', 'https://app', now() - interval '20 minutes');
do $$ begin assert (select count(*) from xero_consumir_state('st-viejo')) = 0, 'R-73 state vencido'; end $$;

-- conectar guarda el token cifrado y rota en cada renovación
select xero_guardar_conexion('t-1', 'Templates', '00000000-0000-0000-0000-0000000000f1', 'r-1', 'offline_access');
select xero_rotar('r-2');
do $$ begin
  assert (select refresh_token from xero_credencial()) = 'r-2', 'R-73 se guarda el token rotado';
  assert (select count(*) from vault.secrets) = 1, 'R-73 un solo secreto';
  assert not exists (select 1 from information_schema.columns where table_name = 'v_xero_conexion' and column_name in ('token_secreto', 'tenant_id')), 'R-73 la vista no expone el secreto';
end $$;
-- reconectar reemplaza, no duplica
select xero_guardar_conexion('t-2', 'Templates', '00000000-0000-0000-0000-0000000000f1', 'r-3', 'offline_access');
do $$ begin assert (select count(*) from vault.secrets) = 1 and (select refresh_token from xero_credencial()) = 'r-3', 'R-73 reconectar'; end $$;

-- una falla deja la conexión caída hasta la siguiente renovación buena
select xero_marcar_caida('invalid_grant');

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000f1"}', false);
do $$ begin
  assert (select estado from v_xero_conexion) = 'caida', 'R-73 conexión caída';
  assert (select conectado_por from v_xero_conexion) = 'admin-x@manya.pe', 'R-73 quién conectó';
end $$;
-- la app no puede leer el token ni llamar a las funciones del servidor
do $$ begin
  begin perform * from xero_credencial(); assert false, 'R-73 la app no lee el token';
  exception when insufficient_privilege then null; end;
  begin perform * from xero_conexion; assert false, 'R-73 la app no lee la tabla';
  exception when insufficient_privilege then null; end;
end $$;
-- Tesorería no ve la conexión
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000f2"}', false);
do $$ begin assert (select count(*) from v_xero_conexion) = 0, 'R-73 solo el Administrador'; end $$;
reset role;

select xero_rotar('r-4');
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000f1"}', false);
do $$ begin assert (select estado from v_xero_conexion) = 'activa', 'R-73 una renovación buena la levanta'; end $$;
reset role;

select xero_desconectar();
do $$ begin assert not exists (select 1 from xero_conexion) and not exists (select 1 from vault.secrets), 'R-73 desconectar borra el token'; end $$;
