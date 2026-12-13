-- Regression tests for 20261211170000_revoke_public_truncate.sql.
-- Uses plain PostgreSQL so no pgTAP extension is required.

do $$
declare
  failures text[] := array[]::text[];
begin
  if has_table_privilege('anon', 'public.orders', 'TRUNCATE') then
    failures := array_append(failures, 'anon must not TRUNCATE orders');
  end if;
  if has_table_privilege('authenticated', 'public.orders', 'TRUNCATE') then
    failures := array_append(failures, 'authenticated must not TRUNCATE orders');
  end if;
  if has_table_privilege('anon', 'public.products', 'TRUNCATE') then
    failures := array_append(failures, 'anon must not TRUNCATE products');
  end if;
  if has_table_privilege('authenticated', 'public.products', 'TRUNCATE') then
    failures := array_append(failures, 'authenticated must not TRUNCATE products');
  end if;

  if exists (
    select 1
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
      and a.grantee = 0
      and a.privilege_type = 'TRUNCATE'
  ) then
    failures := array_append(failures, 'PUBLIC must have no direct TRUNCATE grant on public tables');
  end if;

  if exists (
    select 1
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where n.nspname = 'public'
      and c.relkind in ('r', 'p')
      and a.grantee in (
        (select oid from pg_roles where rolname = 'anon'),
        (select oid from pg_roles where rolname = 'authenticated')
      )
      and a.privilege_type = 'TRUNCATE'
  ) then
    failures := array_append(failures, 'anon/authenticated must have no direct TRUNCATE grants');
  end if;

  if exists (
    select 1
    from pg_default_acl d
    join pg_namespace n on n.oid = d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname = 'public'
      and d.defaclobjtype = 'r'
      and d.defaclrole in (
        (select oid from pg_roles where rolname = 'postgres'),
        (select oid from pg_roles where rolname = 'supabase_admin')
      )
      and a.grantee in (
        0,
        (select oid from pg_roles where rolname = 'anon'),
        (select oid from pg_roles where rolname = 'authenticated')
      )
      and a.privilege_type = 'TRUNCATE'
  ) then
    failures := array_append(failures, 'future public tables must not grant TRUNCATE to PUBLIC/anon/authenticated');
  end if;

  if not has_table_privilege('service_role', 'public.orders', 'TRUNCATE') then
    failures := array_append(failures, 'service_role existing-table privileges must remain unchanged');
  end if;
  if not has_table_privilege('service_role', 'public.products', 'TRUNCATE') then
    failures := array_append(failures, 'service_role products privilege must remain unchanged');
  end if;

  if exists (
    select 1
    from pg_default_acl d
    join pg_namespace n on n.oid = d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname = 'public'
      and d.defaclobjtype = 'r'
      and d.defaclrole in (
        (select oid from pg_roles where rolname = 'postgres'),
        (select oid from pg_roles where rolname = 'supabase_admin')
      )
      and a.grantee = (select oid from pg_roles where rolname = 'service_role')
      and a.privilege_type = 'TRUNCATE'
  ) is false then
    failures := array_append(failures, 'service_role default table privilege check unexpectedly failed');
  end if;

  if cardinality(failures) > 0 then
    raise exception 'TRUNCATE security regression checks failed: %', array_to_string(failures, '; ');
  end if;

  raise notice 'PASS: all public TRUNCATE privilege regression checks passed';
end
$$;
