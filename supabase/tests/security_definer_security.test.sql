-- Assertions for 20261211171000_harden_security_definer_functions.sql
do $$
declare
  failures text[] := array[]::text[];
  fn record;
  path_setting text;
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
    select option_value into path_setting
    from pg_options_to_table((select proconfig from pg_proc where oid=fn.oid))
    where option_name='search_path';

    if path_setting is distinct from '' then
      failures := array_append(failures, fn.name || ' must use an empty search_path');
    end if;
  end loop;

  if has_function_privilege('anon','public.is_driver()','EXECUTE') then
    failures := array_append(failures, 'anon must not execute is_driver()');
  end if;
  if has_function_privilege('authenticated','public.is_driver()','EXECUTE') is false then
    failures := array_append(failures, 'authenticated must retain is_driver()');
  end if;
  if has_function_privilege('service_role','public.is_driver()','EXECUTE') is false then
    failures := array_append(failures, 'service_role must retain is_driver()');
  end if;

  if exists (
    select 1 from pg_default_acl d
    join pg_namespace n on n.oid=d.defaclnamespace
    cross join lateral aclexplode(d.defaclacl) a
    where n.nspname='public' and d.defaclobjtype='f'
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
    where n.nspname='public' and d.defaclobjtype='f'
      and d.defaclrole in (
        (select oid from pg_roles where rolname='postgres'),
        (select oid from pg_roles where rolname='supabase_admin')
      )
      and a.grantee=(select oid from pg_roles where rolname='service_role')
      and a.privilege_type='EXECUTE'
  ) then
    failures := array_append(failures, 'service_role future function EXECUTE default must remain');
  end if;

  if cardinality(failures)>0 then
    raise exception 'Function security regression checks failed: %', array_to_string(failures,'; ');
  end if;
  raise notice 'PASS: function security hardening assertions passed';
end $$;
