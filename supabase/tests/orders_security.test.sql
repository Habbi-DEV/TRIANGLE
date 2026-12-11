-- Database regression checks for the order-write restriction migration.
-- This file uses plain PostgreSQL so it can run without the pgTAP extension.
-- The GitHub Actions job prepares an isolated fixture, applies the migration,
-- then executes this file with psql and ON_ERROR_STOP=1.

DO $$
DECLARE
  failures text[] := ARRAY[]::text[];
BEGIN
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.orders'::regclass) THEN
    failures := array_append(failures, 'RLS remains enabled on orders');
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.order_items'::regclass) THEN
    failures := array_append(failures, 'RLS remains enabled on order_items');
  END IF;

  IF has_table_privilege('anon', 'public.orders', 'INSERT') THEN
    failures := array_append(failures, 'anon cannot INSERT orders');
  END IF;
  IF has_table_privilege('authenticated', 'public.orders', 'INSERT') THEN
    failures := array_append(failures, 'authenticated cannot INSERT orders');
  END IF;
  IF has_table_privilege('anon', 'public.order_items', 'INSERT') THEN
    failures := array_append(failures, 'anon cannot INSERT order_items');
  END IF;
  IF has_table_privilege('authenticated', 'public.order_items', 'INSERT') THEN
    failures := array_append(failures, 'authenticated cannot INSERT order_items');
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    WHERE n.nspname = 'public' AND c.relname = 'orders'
      AND a.grantee = 0 AND a.privilege_type = 'INSERT'
  ) THEN
    failures := array_append(failures, 'PUBLIC has no direct INSERT grant on orders');
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    WHERE n.nspname = 'public' AND c.relname = 'order_items'
      AND a.grantee = 0 AND a.privilege_type = 'INSERT'
  ) THEN
    failures := array_append(failures, 'PUBLIC has no direct INSERT grant on order_items');
  END IF;

  IF NOT has_table_privilege('service_role', 'public.orders', 'INSERT') THEN
    failures := array_append(failures, 'service_role can INSERT orders');
  END IF;
  IF NOT has_table_privilege('service_role', 'public.order_items', 'INSERT') THEN
    failures := array_append(failures, 'service_role can INSERT order_items');
  END IF;

  IF has_sequence_privilege('anon', 'public.orders_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'anon cannot consume orders identity sequence');
  END IF;
  IF has_sequence_privilege('authenticated', 'public.orders_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'authenticated cannot consume orders identity sequence');
  END IF;
  IF has_sequence_privilege('anon', 'public.order_items_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'anon cannot consume order_items identity sequence');
  END IF;
  IF has_sequence_privilege('authenticated', 'public.order_items_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'authenticated cannot consume order_items identity sequence');
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('S', c.relowner))) a
    WHERE n.nspname = 'public' AND c.relname = 'orders_id_seq'
      AND a.grantee = 0
  ) THEN
    failures := array_append(failures, 'PUBLIC has no direct privileges on orders identity sequence');
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('S', c.relowner))) a
    WHERE n.nspname = 'public' AND c.relname = 'order_items_id_seq'
      AND a.grantee = 0
  ) THEN
    failures := array_append(failures, 'PUBLIC has no direct privileges on order_items identity sequence');
  END IF;

  IF NOT has_sequence_privilege('service_role', 'public.orders_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'service_role retains orders identity sequence access');
  END IF;
  IF NOT has_sequence_privilege('service_role', 'public.order_items_id_seq', 'USAGE') THEN
    failures := array_append(failures, 'service_role retains order_items identity sequence access');
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'orders'
      AND policyname = 'orders_public_insert'
  ) THEN
    failures := array_append(failures, 'orders_public_insert policy is absent');
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'order_items'
      AND policyname = 'order_items_public_insert'
  ) THEN
    failures := array_append(failures, 'order_items_public_insert policy is absent');
  END IF;

  IF cardinality(failures) > 0 THEN
    RAISE EXCEPTION 'Order security regression checks failed: %', array_to_string(failures, '; ');
  END IF;

  RAISE NOTICE 'PASS: all 20 order security regression checks passed';
END
$$;
