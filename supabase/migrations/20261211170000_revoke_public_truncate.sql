-- Remove TRUNCATE from public API roles.
-- TRUNCATE bypasses row-level security, so it must not be granted to
-- anon/authenticated on existing tables or future public tables.
-- Keep service_role and owner privileges unchanged.

begin;

revoke truncate on all tables in schema public
  from public, anon, authenticated;

alter default privileges for role postgres in schema public
  revoke truncate on tables from public, anon, authenticated;

alter default privileges for role supabase_admin in schema public
  revoke truncate on tables from public, anon, authenticated;

commit;
