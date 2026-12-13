-- Assertions for 20261211171000_harden_security_definer_functions.sql
do $$
declare
  failures text[] := array[]::text[];
  fn record;
begin
  for fn in
    select p.oid, p.oid::regprocedure::text as name
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname in (
        'current_user_role','decrement_product_stock','handle_new_user',
        'is_admin','is_driver','is_staff','prevent_self_role_escalation',
        'recalc_order_totals','restore_order_stock',
        'sync_product_stock_from_variants','sync_table_occupancy',
        'guard_delivery_transition'
      )
  loop
    if not exists (
      select 1 from pg_proc
      where oid=fn.oid and proconfig @> array['search_path=""']
    ) then
      failures := array_append(failures, fn.name || ' must use an empty search_path');
    end if;
  end loop;

  if has_function_privilege('anon','public.is_driver()','EXECUTE') then
    failures := array_append(failures, 'anon must not execute is_driver()');
  end if;
  if not has_function_privilege('authenticated','public.is_driver()','EXECUTE') then
    failures := array_append(failures, 'authenticated must retain is_driver()');
  end if;
  if not has_function_privilege('service_role','public.is_driver()','EXECUTE') then
    failures := array_append(failures, 'service_role must retain is_driver()');
  end if;

  -- Check both global defaults (namespace OID 0) and schema-specific defaults.
  if exists (
    select 1 from pg_default_acl d
    left join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where (d.defaclnamespace=0 or n.nspname='public')
      and d.defaclobjtype='f'
      and d.defaclrole in (
        (select oid from pg_roles where rolname='postgres'),
        (select oid from pg_roles where rolname='supabase_admin')
      )
      and a.grantee in (
        0,
        (select oid from pg_roles where rolname='anon'),
        (select oid from pg_roles where rolname='authenticated')
      )
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'future public functions must not grant EXECUTE to PUBLIC/anon/authenticated');
  end if;

  if not exists (
    select 1 from pg_default_acl d
    join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname='public' and d.defaclnamespace<>0 and d.defaclobjtype='f'
      and d.defaclrole in (
        (select oid from pg_roles where rolname='postgres'),
        (select oid from pg_roles where rolname='supabase_admin')
      )
      and a.grantee=(select oid from pg_roles where rolname='service_role')
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'service_role future function EXECUTE default must remain');
  end if;

  -- The global PUBLIC revoke must not remove explicit API-role defaults
  -- configured for Supabase-managed schemas.
  if not exists (
    select 1 from pg_default_acl d
    join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname='storage' and d.defaclobjtype='f'
      and d.defaclrole=(select oid from pg_roles where rolname='postgres')
      and a.grantee=(select oid from pg_roles where rolname='anon')
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'storage anon future function EXECUTE default must remain');
  end if;

  if not exists (
    select 1 from pg_default_acl d
    join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname='graphql' and d.defaclobjtype='f'
      and d.defaclrole=(select oid from pg_roles where rolname='supabase_admin')
      and a.grantee=(select oid from pg_roles where rolname='authenticated')
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'graphql authenticated future function EXECUTE default must remain');
  end if;

  if not exists (
    select 1 from pg_default_acl d
    join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname='graphql_public' and d.defaclobjtype='f'
      and d.defaclrole=(select oid from pg_roles where rolname='supabase_admin')
      and a.grantee=(select oid from pg_roles where rolname='anon')
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'graphql_public anon future function EXECUTE default must remain');
  end if;

  if cardinality(failures)>0 then
    raise exception 'Function security regression checks failed: %', array_to_string(failures,'; ');
  end if;
end $$;

-- Runtime behavior checks: auth.uid()/auth.role() must still resolve with
-- an empty search_path, and the helpers must return the expected role result.
insert into public.profiles(id, role) values
  ('00000000-0000-0000-0000-000000000001','admin'),
  ('00000000-0000-0000-0000-000000000002','delivery_driver');

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
begin
  if public.current_user_role() <> 'admin' then raise exception 'current_user_role admin lookup failed'; end if;
  if not public.is_admin() then raise exception 'is_admin failed for admin'; end if;
  if not public.is_staff() then raise exception 'is_staff failed for admin'; end if;
  if public.is_driver() then raise exception 'is_driver must be false for admin'; end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
begin
  if public.current_user_role() <> 'delivery_driver' then raise exception 'current_user_role driver lookup failed'; end if;
  if public.is_admin() then raise exception 'is_admin must be false for driver'; end if;
  -- Delivery drivers are deliberately excluded from the manager/staff policy helper.
  if public.is_staff() then raise exception 'is_staff must be false for driver'; end if;
  if not public.is_driver() then raise exception 'is_driver failed for driver'; end if;
end $$;

select set_config('request.jwt.claim.role','service_role',false);
do $$
begin
  if auth.role() <> 'service_role' then raise exception 'auth.role qualification failed'; end if;
end $$;

do $$ begin raise notice 'PASS: function privilege, empty search_path, and runtime auth helper assertions passed'; end $$;
