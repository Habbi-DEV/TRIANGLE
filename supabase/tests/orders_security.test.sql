-- pgTAP regression tests for direct order-write restrictions.
-- Run against a disposable/local Supabase database after migrations.
begin;

select plan(12);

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

select * from finish();
rollback;
