-- Browser clients use the server API for every table mutation.
-- Keep existing SELECT grants (public menu reads and authenticated realtime/profile
-- reads), but remove direct DML/DDL-adjacent table capabilities from API roles.
-- service_role remains the trusted server-side data path.
begin;

revoke insert, update, delete, references, trigger
  on all tables in schema public
  from public, anon, authenticated;

-- No browser endpoint writes with nextval/setval directly. All sequence-backed
-- inserts happen in server routes using service_role.
revoke all on all sequences in schema public
  from public, anon, authenticated;

-- Future tables and sequences created by either schema owner must be closed by
-- default; an intentional public SELECT can be granted explicitly per table.
alter default privileges for role postgres in schema public
  revoke all on tables from public, anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke all on tables from public, anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all on sequences from public, anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke all on sequences from public, anon, authenticated;

do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname='public' loop
    if has_table_privilege('anon', format('public.%I', t.tablename), 'INSERT')
       or has_table_privilege('anon', format('public.%I', t.tablename), 'UPDATE')
       or has_table_privilege('anon', format('public.%I', t.tablename), 'DELETE')
       or has_table_privilege('authenticated', format('public.%I', t.tablename), 'INSERT')
       or has_table_privilege('authenticated', format('public.%I', t.tablename), 'UPDATE')
       or has_table_privilege('authenticated', format('public.%I', t.tablename), 'DELETE') then
      raise exception 'browser DML privilege remains on public.%', t.tablename;
    end if;
  end loop;
end $$;

commit;
