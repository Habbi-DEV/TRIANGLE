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
  if exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','p') and (
    has_table_privilege('anon',c.oid,'INSERT') or has_table_privilege('anon',c.oid,'UPDATE') or has_table_privilege('anon',c.oid,'DELETE') or
    has_table_privilege('authenticated',c.oid,'INSERT') or has_table_privilege('authenticated',c.oid,'UPDATE') or has_table_privilege('authenticated',c.oid,'DELETE')
  )) then failures:=array_append(failures,'anon/authenticated have no direct DML on any public table'); end if;
  if not has_table_privilege('anon','public.products','SELECT') or not has_table_privilege('authenticated','public.orders','SELECT') then failures:=array_append(failures,'intended public menu and authenticated order SELECT remain'); end if;
  if exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='S' and (has_sequence_privilege('anon',c.oid,'USAGE') or has_sequence_privilege('authenticated',c.oid,'USAGE'))) then failures:=array_append(failures,'browser roles have no public sequence USAGE'); end if;
  if exists (select 1 from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a where d.defaclrole='postgres'::regrole and d.defaclobjtype='r' and (d.defaclnamespace=0 or d.defaclnamespace='public'::regnamespace) and a.grantee in (0,(select oid from pg_roles where rolname='anon'),(select oid from pg_roles where rolname='authenticated')) and a.privilege_type in ('INSERT','UPDATE','DELETE','REFERENCES','TRIGGER')) then failures:=array_append(failures,'future public tables default closed to browser DML'); end if;
  if exists (select 1 from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a where d.defaclrole='postgres'::regrole and d.defaclobjtype='S' and (d.defaclnamespace=0 or d.defaclnamespace='public'::regnamespace) and a.grantee in (0,(select oid from pg_roles where rolname='anon'),(select oid from pg_roles where rolname='authenticated')) and a.privilege_type in ('USAGE','SELECT','UPDATE')) then failures:=array_append(failures,'future public sequences default closed to browser roles'); end if;
  if not has_table_privilege('service_role','public.products','INSERT') or not has_table_privilege('service_role','public.products','UPDATE') or not has_table_privilege('service_role','public.products','DELETE') then failures:=array_append(failures,'service_role retains trusted server DML'); end if;
  if exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname in ('menu_images_admin_insert','menu_images_admin_update','menu_images_admin_delete')) then failures:=array_append(failures,'browser storage write policies are removed'); end if;
  if not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='menu_images_public_read' and cmd='SELECT') then failures:=array_append(failures,'public storage image reads remain'); end if;
  if not exists(select 1 from storage.buckets where id='menu-images' and public=true and file_size_limit=3145728 and allowed_mime_types=array['image/webp','image/gif']::text[]) then failures:=array_append(failures,'storage bucket enforces 3 MB WebP/GIF limits'); end if;
  if not has_table_privilege('service_role','storage.objects','INSERT') then failures:=array_append(failures,'service_role retains storage uploads'); end if;
  if exists(select 1 from pg_policies where schemaname='public' and tablename='orders' and policyname in ('orders_driver_scope_update','orders_staff_update','orders_admin_delete','orders_public_insert')) then failures:=array_append(failures,'broad order mutation policies are removed'); end if;
  if exists(select 1 from pg_policies where schemaname='public' and tablename='orders' and policyname='orders_staff_read' and roles <> '{authenticated}') then failures:=array_append(failures,'staff order read policy targets authenticated only'); end if;
  if exists(select 1 from pg_policies where schemaname='public' and tablename='orders' and policyname='orders_driver_scope_read') then failures:=array_append(failures,'drivers must not have direct row SELECT that exposes secret order columns'); end if;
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

-- Drivers receive order data only from the sanitized /api/driver-orders route.
-- Direct RLS row reads are disabled because a row policy cannot hide OTP/token columns.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $$
declare n integer;
begin
  if public.is_staff() then raise exception 'driver must not be classified as manager staff'; end if;
  select count(*) into n from public.orders;
  if n <> 0 then raise exception 'driver must not directly read orders (secret columns would be exposed), saw %',n; end if;
  if exists(select 1 from public.order_items) then raise exception 'driver must not read order_items directly'; end if;
  if has_table_privilege(current_user,'public.products','UPDATE') then raise exception 'driver must not have direct UPDATE privilege on products'; end if;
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
