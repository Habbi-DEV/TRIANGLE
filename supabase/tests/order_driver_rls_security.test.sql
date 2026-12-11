-- Assertions for the order/driver RLS hardening migration.
do $$
declare failures text[] := array[]::text[];
begin
  if has_table_privilege('anon','public.orders','SELECT') then failures:=array_append(failures,'anon cannot SELECT orders'); end if;
  if has_table_privilege('anon','public.order_items','SELECT') then failures:=array_append(failures,'anon cannot SELECT order_items'); end if;
  if has_table_privilege('authenticated','public.orders','INSERT') or has_table_privilege('authenticated','public.orders','UPDATE') or has_table_privilege('authenticated','public.orders','DELETE') then failures:=array_append(failures,'authenticated cannot mutate orders directly'); end if;
  if has_table_privilege('authenticated','public.order_items','INSERT') or has_table_privilege('authenticated','public.order_items','UPDATE') or has_table_privilege('authenticated','public.order_items','DELETE') then failures:=array_append(failures,'authenticated cannot mutate order_items directly'); end if;
  if not has_table_privilege('service_role','public.orders','INSERT') or not has_table_privilege('service_role','public.orders','UPDATE') then failures:=array_append(failures,'service_role retains order writes'); end if;
  if has_function_privilege('authenticated','public.is_staff()','EXECUTE') is false then failures:=array_append(failures,'authenticated can execute is_staff'); end if;
  if has_table_privilege('anon','public.profiles','UPDATE') or has_table_privilege('authenticated','public.profiles','UPDATE') then failures:=array_append(failures,'browser roles cannot UPDATE profiles directly'); end if;
  if not has_table_privilege('authenticated','public.profiles','SELECT') then failures:=array_append(failures,'authenticated retains profile SELECT'); end if;
  if not has_table_privilege('service_role','public.profiles','UPDATE') then failures:=array_append(failures,'service_role retains profile UPDATE'); end if;
  if exists (select 1 from pg_tables t where t.schemaname='public' and (
    has_table_privilege('anon',format('public.%I',t.tablename),'INSERT') or has_table_privilege('anon',format('public.%I',t.tablename),'UPDATE') or has_table_privilege('anon',format('public.%I',t.tablename),'DELETE') or
    has_table_privilege('authenticated',format('public.%I',t.tablename),'INSERT') or has_table_privilege('authenticated',format('public.%I',t.tablename),'UPDATE') or has_table_privilege('authenticated',format('public.%I',t.tablename),'DELETE')
  )) then failures:=array_append(failures,'anon/authenticated have no direct DML on any public table'); end if;
  if not has_table_privilege('anon','public.products','SELECT') or not has_table_privilege('authenticated','public.orders','SELECT') then failures:=array_append(failures,'intended public menu and authenticated order SELECT remain'); end if;
  if exists (select 1 from information_schema.sequences s where s.sequence_schema='public' and (has_sequence_privilege('anon',format('public.%I',s.sequence_name),'USAGE') or has_sequence_privilege('authenticated',format('public.%I',s.sequence_name),'USAGE'))) then failures:=array_append(failures,'browser roles have no public sequence USAGE'); end if;
  if exists (select 1 from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a where d.defaclobjtype='r' and (d.defaclnamespace=0 or d.defaclnamespace='public'::regnamespace) and a.grantee in (0,(select oid from pg_roles where rolname='anon'),(select oid from pg_roles where rolname='authenticated')) and a.privilege_type in ('INSERT','UPDATE','DELETE','REFERENCES','TRIGGER')) then failures:=array_append(failures,'future public tables default closed to browser DML'); end if;
  if exists (select 1 from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a where d.defaclobjtype='S' and (d.defaclnamespace=0 or d.defaclnamespace='public'::regnamespace) and a.grantee in (0,(select oid from pg_roles where rolname='anon'),(select oid from pg_roles where rolname='authenticated')) and a.privilege_type in ('USAGE','SELECT','UPDATE')) then failures:=array_append(failures,'future public sequences default closed to browser roles'); end if;
  if not has_table_privilege('service_role','public.products','INSERT') or not has_table_privilege('service_role','public.products','UPDATE') or not has_table_privilege('service_role','public.products','DELETE') then failures:=array_append(failures,'service_role retains trusted server DML'); end if;
  if exists(select 1 from pg_policies where schemaname='public' and tablename='orders' and policyname in ('orders_driver_scope_update','orders_staff_update','orders_admin_delete','orders_public_insert')) then failures:=array_append(failures,'broad order mutation policies are removed'); end if;
  if exists(select 1 from pg_policies where schemaname='public' and tablename='orders' and policyname in ('orders_staff_read','orders_driver_scope_read') and roles <> '{authenticated}') then failures:=array_append(failures,'order read policies target authenticated only'); end if;
  if cardinality(failures)>0 then raise exception 'RLS hardening failed: %',array_to_string(failures,';'); end if;
end $$;

-- Managers see all orders.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $$
declare n integer;
begin
  if not public.is_staff() then raise exception 'cashier must be staff'; end if;
  select count(*) into n from public.orders;
  if n <> 4 then raise exception 'manager should see all 4 orders, saw %',n; end if;
end $$;
reset role;

-- Drivers see only ready unassigned deliveries and their own deliveries.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $$
declare ids text; changed integer;
begin
  if public.is_staff() then raise exception 'driver must not be classified as manager staff'; end if;
  select string_agg(id::text,',' order by id) into ids from public.orders;
  if ids <> '1,2' then raise exception 'driver should see only own + available deliveries, saw %',ids; end if;
  if exists(select 1 from public.order_items) then raise exception 'driver must not read order_items directly'; end if;
  update public.products set name='hacked' where id=1;
  get diagnostics changed = row_count;
  if changed <> 0 then raise exception 'driver must not update products'; end if;
end $$;
reset role;

-- A normal signed-in customer sees no orders.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
do $$
declare n integer;
begin
  select count(*) into n from public.orders;
  if n <> 0 then raise exception 'customer must not see orders, saw %',n; end if;
end $$;
reset role;

-- Anonymous callers have no direct order read capability.
set role anon;
do $$
begin
  if has_table_privilege(current_user,'public.orders','SELECT') then raise exception 'anon must not have SELECT privilege'; end if;
end $$;
reset role;

do $$ begin raise notice 'PASS: order visibility, driver scope, and mutation restrictions passed'; end $$;
