-- pgTAP regression tests for direct order-write restrictions.
-- Run against a disposable/local Supabase database after migrations.
begin;

select plan(22);

select ok(
  (select relrowsecurity from pg_class where oid='public.orders'::regclass),
  'RLS remains enabled on orders'
);
select ok(
  (select relrowsecurity from pg_class where oid='public.order_items'::regclass),
  'RLS remains enabled on order_items'
);

select ok(not has_table_privilege('anon','public.orders','INSERT'),
  'anon cannot INSERT orders');
select ok(not has_table_privilege('authenticated','public.orders','INSERT'),
  'authenticated cannot INSERT orders');
select ok(not has_table_privilege('anon','public.order_items','INSERT'),
  'anon cannot INSERT order_items');
select ok(not has_table_privilege('authenticated','public.order_items','INSERT'),
  'authenticated cannot INSERT order_items');

-- Check the PUBLIC ACL explicitly; role privilege checks above cover the
-- effective anon/authenticated privileges but do not document the grant source.
select ok(not exists (
  select 1
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
  where n.nspname = 'public' and c.relname = 'orders'
    and a.grantee = 0 and a.privilege_type = 'INSERT'
), 'PUBLIC has no direct INSERT grant on orders');
select ok(not exists (
  select 1
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
  where n.nspname = 'public' and c.relname = 'order_items'
    and a.grantee = 0 and a.privilege_type = 'INSERT'
), 'PUBLIC has no direct INSERT grant on order_items');

select ok(has_table_privilege('service_role','public.orders','INSERT'),
  'service_role can INSERT orders');
select ok(has_table_privilege('service_role','public.order_items','INSERT'),
  'service_role can INSERT order_items');

select ok(not has_sequence_privilege('anon','public.orders_id_seq','USAGE'),
  'anon cannot consume orders identity sequence');
select ok(not has_sequence_privilege('authenticated','public.orders_id_seq','USAGE'),
  'authenticated cannot consume orders identity sequence');
select ok(not has_sequence_privilege('anon','public.order_items_id_seq','USAGE'),
  'anon cannot consume order_items identity sequence');
select ok(not has_sequence_privilege('authenticated','public.order_items_id_seq','USAGE'),
  'authenticated cannot consume order_items identity sequence');

select ok(not exists (
  select 1
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join lateral aclexplode(coalesce(c.relacl, acldefault('S', c.relowner))) a
  where n.nspname = 'public' and c.relname = 'orders_id_seq'
    and a.grantee = 0
), 'PUBLIC has no direct privileges on orders identity sequence');
select ok(not exists (
  select 1
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join lateral aclexplode(coalesce(c.relacl, acldefault('S', c.relowner))) a
  where n.nspname = 'public' and c.relname = 'order_items_id_seq'
    and a.grantee = 0
), 'PUBLIC has no direct privileges on order_items identity sequence');

select ok(has_sequence_privilege('service_role','public.orders_id_seq','USAGE'),
  'service_role retains orders identity sequence access');
select ok(has_sequence_privilege('service_role','public.order_items_id_seq','USAGE'),
  'service_role retains order_items identity sequence access');

select ok(not exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='orders'
    and policyname='orders_public_insert'
), 'permissive orders_public_insert policy is absent');
select ok(not exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='order_items'
    and policyname='order_items_public_insert'
), 'permissive order_items_public_insert policy is absent');

select * from finish();
rollback;
