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
  for t in select c.oid, c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','p') loop
    if has_table_privilege('anon', t.oid, 'INSERT')
       or has_table_privilege('anon', t.oid, 'UPDATE')
       or has_table_privilege('anon', t.oid, 'DELETE')
       or has_table_privilege('authenticated', t.oid, 'INSERT')
       or has_table_privilege('authenticated', t.oid, 'UPDATE')
       or has_table_privilege('authenticated', t.oid, 'DELETE') then
      raise exception 'browser DML privilege remains on public.%', t.relname;
    end if;
  end loop;
end $$;

commit;
