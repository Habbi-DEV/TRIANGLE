-- TRIANGLE / resto — COMPLETE CLEAN-BOOTSTRAP SQL
-- Generated: 2026-12-13
-- PostgreSQL: 17 / Supabase-compatible environment required
--
-- PURPOSE:
--   Recreates the production-derived application schema, then applies all
--   16 timestamped security, inventory, checkout, delivery and lifecycle
--   migrations in their exact chronological order.
--
-- IMPORTANT:
--   * Intended for a NEW / EMPTY Supabase-compatible database only.
--   * DO NOT run against the existing production database.
--   * Requires Supabase-managed roles and auth/storage platform schemas.
--   * Contains schema and policies only; no customer/order/product data,
--     auth users, storage objects, secrets or credentials.
--   * For an existing project, use the individual timestamped migrations
--     with a reviewed backup and migration ledger; do not replay this bundle.
--   * The authoritative upgrade history remains supabase/migrations/.
--
-- SOURCES (ordered exactly as executed below):
--   1) supabase/schema.sql (production catalog baseline, pre-hardening)
--   2) supabase/migrations/20261209041700_restrict_public_order_inserts.sql
--   3) supabase/migrations/20261211170000_revoke_public_truncate.sql
--   4) supabase/migrations/20261211171000_harden_security_definer_functions.sql
--   5) supabase/migrations/20261211180000_restrict_order_driver_rls.sql
--   6) supabase/migrations/20261211190000_restrict_profile_updates.sql
--   7) supabase/migrations/20261211200000_revoke_browser_table_writes.sql
--   8) supabase/migrations/20261211210000_harden_menu_storage.sql
--   9) supabase/migrations/20261211220000_reject_overselling_stock.sql
--   10) supabase/migrations/20261211230000_pack_component_stock_snapshots.sql
--   11) supabase/migrations/20261211240000_atomic_cancel_delete_stock_restore.sql
--   12) supabase/migrations/20261211250000_atomic_checkout_stock_reservation.sql
--   13) supabase/migrations/20261211260000_delivery_otp_attempt_limits.sql
--   14) supabase/migrations/20261211270000_atomic_inventory_adjustments.sql
--   15) supabase/migrations/20261211280000_atomic_staff_role_changes.sql
--   16) supabase/migrations/20261211290000_dine_in_table_lifecycle.sql
--   17) supabase/migrations/20261212010000_harden_table_occupancy_trigger.sql
--
-- The baseline and all migrations are included verbatim below. Each file's
-- own transaction boundaries are preserved.
--


-- ============================================================================
-- BEGIN SOURCE supabase/schema.sql
-- ============================================================================

-- TRIANGLE / resto — PRODUCTION SCHEMA BASELINE SNAPSHOT
-- Generated from read-only catalog inspection of the live Supabase database.
-- Snapshot date: 2026-12-13
-- PostgreSQL major version: 17
--
-- IMPORTANT:
-- 1) This is a schema-only BASELINE snapshot of the CURRENT production state.
--    It intentionally preserves the current policies, functions and grants,
--    including known insecure permissions, so migration regression tests can
--    reproduce the starting point accurately.
-- 2) DO NOT apply this file to the live production database.
-- 3) This file contains no application rows, auth users, orders, products,
--    storage objects, secrets, API keys or other business data.
-- 4) Supabase-managed auth/storage schemas, roles and auth.uid()/auth.role()
--    are prerequisites supplied by Supabase; this file does not recreate them.
-- 5) Apply the subsequent supabase/migrations/*.sql files separately and in
--    timestamp order when testing the security/inventory migration chain.
-- 6) The legacy SQL files under docs/sql-archive are historical inputs, not
--    a script bundle to concatenate/replay. Some are superseded or rollback
--    scripts. Their final effects are represented here only where present in
--    the live catalog snapshot.
--
-- Live baseline inventory: 18 public tables, 7 public enum types, 14 public
-- sequences (created by IDENTITY columns), public functions/triggers/indexes,
-- public RLS policies, current role grants/default ACLs, menu-images bucket
-- metadata and its current storage.objects policies.
--
-- Requires Supabase platform schemas and roles: anon, authenticated,
-- service_role, postgres, supabase_admin; auth.users; auth.uid(); auth.role();
-- storage.buckets; storage.objects.

BEGIN;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;
SET search_path = public, extensions, auth, storage;

-- 1. Application enum types and extension prerequisites
CREATE TYPE public.delivery_status AS ENUM ('unassigned', 'accepted', 'picked_up', 'on_the_way', 'delivered');

CREATE TYPE public.inventory_reason AS ENUM ('initial', 'restock', 'sale', 'waste', 'correction');

CREATE TYPE public.order_status AS ENUM ('pending', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'completed', 'cancelled');

CREATE TYPE public.order_type AS ENUM ('dine_in', 'takeaway', 'delivery');

CREATE TYPE public.payment_method AS ENUM ('cash', 'card', 'mobile');

CREATE TYPE public.table_status AS ENUM ('available', 'occupied', 'reserved', 'cleaning');

CREATE TYPE public.user_role AS ENUM ('admin', 'cashier', 'kitchen', 'delivery_driver', 'pending');

-- REQUIRED EXTENSION: CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions; current version '1.3'.

-- REQUIRED EXTENSION: CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions; current version '1.1'.

-- 2. Public tables and constraints (all tables first, then constraints)
CREATE TABLE public.audit_logs (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  actor_id uuid,
  action text NOT NULL,
  entity text,
  entity_id text,
  meta jsonb
);

CREATE TABLE public.categories (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  name text NOT NULL,
  icon text DEFAULT '🍽️'::text NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  image_url text
);

CREATE TABLE public.inventory_logs (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  product_id bigint NOT NULL,
  change integer NOT NULL,
  reason inventory_reason DEFAULT 'correction'::inventory_reason NOT NULL,
  notes text,
  created_by uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  variant_id bigint
);

CREATE TABLE public.order_items (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  order_id bigint NOT NULL,
  product_id bigint,
  product_name text NOT NULL,
  unit_price numeric(10,2) NOT NULL,
  quantity integer NOT NULL,
  line_total numeric(10,2) GENERATED ALWAYS AS ((unit_price * (quantity)::numeric)) STORED,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  sauces jsonb DEFAULT '[]'::jsonb NOT NULL,
  supplements jsonb DEFAULT '[]'::jsonb NOT NULL,
  variant_id bigint,
  variant_name text,
  pack_contents text
);

CREATE TABLE public.orders (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  order_type order_type NOT NULL,
  status order_status DEFAULT 'pending'::order_status NOT NULL,
  table_number integer,
  customer_name text,
  customer_phone text,
  delivery_address text,
  notes text,
  subtotal numeric(10,2) DEFAULT 0 NOT NULL,
  discount numeric(10,2) DEFAULT 0 NOT NULL,
  total numeric(10,2) DEFAULT 0 NOT NULL,
  payment_method payment_method DEFAULT 'cash'::payment_method NOT NULL,
  created_by uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  delivery_fee numeric(10,2) DEFAULT 0 NOT NULL,
  driver_id uuid,
  delivery_status delivery_status DEFAULT 'unassigned'::delivery_status NOT NULL,
  delivered_at timestamp with time zone,
  delivery_lat double precision,
  delivery_lng double precision,
  cancel_reason text,
  access_token uuid DEFAULT gen_random_uuid(),
  delivery_otp text,
  cancelled_by text,
  stock_restored_at timestamp with time zone
);

CREATE TABLE public.pack_items (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  pack_id bigint NOT NULL,
  product_id bigint NOT NULL,
  quantity integer DEFAULT 1 NOT NULL,
  variant_id bigint
);

CREATE TABLE public.product_images (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  product_id bigint NOT NULL,
  url text NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.product_sauces (
  product_id bigint NOT NULL,
  sauce_id bigint NOT NULL
);

CREATE TABLE public.product_supplements (
  product_id bigint NOT NULL,
  supplement_id bigint NOT NULL
);

CREATE TABLE public.product_variants (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  product_id bigint NOT NULL,
  name text NOT NULL,
  price numeric(10,2) NOT NULL,
  is_available boolean DEFAULT true NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  image_url text,
  stock integer DEFAULT 0 NOT NULL
);

CREATE TABLE public.products (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  category_id bigint,
  name text NOT NULL,
  description text DEFAULT ''::text NOT NULL,
  price numeric(10,2) NOT NULL,
  image_url text DEFAULT ''::text NOT NULL,
  is_available boolean DEFAULT true NOT NULL,
  stock integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  badge text,
  is_pack boolean DEFAULT false NOT NULL
);

CREATE TABLE public.profiles (
  id uuid NOT NULL,
  email text NOT NULL,
  full_name text,
  avatar_url text,
  role user_role DEFAULT 'cashier'::user_role NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  is_online boolean DEFAULT false NOT NULL
);

CREATE TABLE public.promotions (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  image_url text NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  link_product_id bigint
);

CREATE TABLE public.push_subscriptions (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  order_id bigint NOT NULL,
  endpoint text NOT NULL,
  p256dh text NOT NULL,
  auth text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sauces (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  name text NOT NULL,
  price numeric(10,2) DEFAULT 0 NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  image_url text
);

CREATE TABLE public.settings (
  id smallint DEFAULT 1 NOT NULL,
  restaurant_name text DEFAULT 'Restolink'::text NOT NULL,
  logo_url text DEFAULT ''::text NOT NULL,
  address text DEFAULT ''::text NOT NULL,
  phone text DEFAULT ''::text NOT NULL,
  contact_email text DEFAULT ''::text NOT NULL,
  opening_hours text DEFAULT ''::text NOT NULL,
  delivery_fee numeric(10,2) DEFAULT 0 NOT NULL,
  delivery_min_order numeric(10,2) DEFAULT 0 NOT NULL,
  new_order_sound_enabled boolean DEFAULT true NOT NULL,
  low_stock_threshold integer DEFAULT 8 NOT NULL,
  brand_color text DEFAULT '#f97316'::text NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  all_category_image_url text,
  light_logo_url text DEFAULT ''::text NOT NULL,
  dark_logo_url text DEFAULT ''::text NOT NULL,
  free_delivery_threshold numeric DEFAULT 0 NOT NULL,
  brand_color_2 text,
  default_theme text DEFAULT 'system'::text NOT NULL
);

CREATE TABLE public.supplements (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  name text NOT NULL,
  price numeric(10,2) DEFAULT 0 NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  image_url text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.tables (
  id bigint GENERATED ALWAYS AS IDENTITY NOT NULL,
  table_number integer NOT NULL,
  seats integer DEFAULT 2 NOT NULL,
  status table_status DEFAULT 'available'::table_status NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL
);

-- Constraints are added in dependency order: primary/unique, checks, then foreign keys.
ALTER TABLE public.audit_logs ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (id);
ALTER TABLE public.categories ADD CONSTRAINT categories_pkey PRIMARY KEY (id);
ALTER TABLE public.inventory_logs ADD CONSTRAINT inventory_logs_pkey PRIMARY KEY (id);
ALTER TABLE public.order_items ADD CONSTRAINT order_items_pkey PRIMARY KEY (id);
ALTER TABLE public.orders ADD CONSTRAINT orders_pkey PRIMARY KEY (id);
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_pkey PRIMARY KEY (id);
ALTER TABLE public.product_images ADD CONSTRAINT product_images_pkey PRIMARY KEY (id);
ALTER TABLE public.product_sauces ADD CONSTRAINT product_sauces_pkey PRIMARY KEY (product_id, sauce_id);
ALTER TABLE public.product_supplements ADD CONSTRAINT product_supplements_pkey PRIMARY KEY (product_id, supplement_id);
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_pkey PRIMARY KEY (id);
ALTER TABLE public.products ADD CONSTRAINT products_pkey PRIMARY KEY (id);
ALTER TABLE public.profiles ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);
ALTER TABLE public.promotions ADD CONSTRAINT promotions_pkey PRIMARY KEY (id);
ALTER TABLE public.push_subscriptions ADD CONSTRAINT push_subscriptions_pkey PRIMARY KEY (id);
ALTER TABLE public.sauces ADD CONSTRAINT sauces_pkey PRIMARY KEY (id);
ALTER TABLE public.settings ADD CONSTRAINT settings_pkey PRIMARY KEY (id);
ALTER TABLE public.supplements ADD CONSTRAINT supplements_pkey PRIMARY KEY (id);
ALTER TABLE public.tables ADD CONSTRAINT tables_pkey PRIMARY KEY (id);
ALTER TABLE public.categories ADD CONSTRAINT categories_name_key UNIQUE (name);
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_unique_name_per_product UNIQUE (product_id, name);
ALTER TABLE public.push_subscriptions ADD CONSTRAINT push_subscriptions_endpoint_key UNIQUE (endpoint);
ALTER TABLE public.sauces ADD CONSTRAINT sauces_name_key UNIQUE (name);
ALTER TABLE public.supplements ADD CONSTRAINT supplements_name_key UNIQUE (name);
ALTER TABLE public.tables ADD CONSTRAINT tables_table_number_key UNIQUE (table_number);
ALTER TABLE public.order_items ADD CONSTRAINT order_items_quantity_check CHECK (quantity > 0);
ALTER TABLE public.order_items ADD CONSTRAINT order_items_unit_price_check CHECK (unit_price >= 0::numeric);
ALTER TABLE public.orders ADD CONSTRAINT orders_cancelled_by_check CHECK (cancelled_by IS NULL OR (cancelled_by = ANY (ARRAY['customer'::text, 'driver'::text, 'staff'::text])));
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_not_self CHECK (pack_id <> product_id);
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_quantity_check CHECK (quantity >= 1 AND quantity <= 20);
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_name_len CHECK (char_length(name) >= 1 AND char_length(name) <= 80);
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_price_check CHECK (price >= 0::numeric);
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_stock_check CHECK (stock >= 0);
ALTER TABLE public.products ADD CONSTRAINT products_badge_check CHECK (badge IS NULL OR (badge = ANY (ARRAY['popular'::text, 'new'::text, 'limited'::text])));
ALTER TABLE public.products ADD CONSTRAINT products_price_check CHECK (price >= 0::numeric);
ALTER TABLE public.products ADD CONSTRAINT products_price_nonneg CHECK (price >= 0::numeric);
ALTER TABLE public.products ADD CONSTRAINT products_stock_check CHECK (stock >= 0);
ALTER TABLE public.products ADD CONSTRAINT products_stock_nonneg CHECK (stock >= 0);
ALTER TABLE public.sauces ADD CONSTRAINT sauces_price_check CHECK (price >= 0::numeric);
ALTER TABLE public.sauces ADD CONSTRAINT sauces_price_nonneg CHECK (price >= 0::numeric);
ALTER TABLE public.settings ADD CONSTRAINT settings_brand_color_2_check CHECK (brand_color_2 IS NULL OR brand_color_2 ~ '^#[0-9a-fA-F]{6}$'::text);
ALTER TABLE public.settings ADD CONSTRAINT settings_default_theme_check CHECK (default_theme = ANY (ARRAY['system'::text, 'dark'::text, 'light'::text]));
ALTER TABLE public.settings ADD CONSTRAINT settings_delivery_fee_check CHECK (delivery_fee >= 0::numeric);
ALTER TABLE public.settings ADD CONSTRAINT settings_delivery_min_order_check CHECK (delivery_min_order >= 0::numeric);
ALTER TABLE public.settings ADD CONSTRAINT settings_id_check CHECK (id = 1);
ALTER TABLE public.settings ADD CONSTRAINT settings_low_stock_threshold_check CHECK (low_stock_threshold >= 0);
ALTER TABLE public.supplements ADD CONSTRAINT supplements_price_check CHECK (price >= 0::numeric);
ALTER TABLE public.supplements ADD CONSTRAINT supplements_price_nonneg CHECK (price >= 0::numeric);
ALTER TABLE public.tables ADD CONSTRAINT tables_seats_check CHECK (seats > 0);
ALTER TABLE public.tables ADD CONSTRAINT tables_table_number_check CHECK (table_number > 0);
ALTER TABLE public.inventory_logs ADD CONSTRAINT inventory_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.inventory_logs ADD CONSTRAINT inventory_logs_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.inventory_logs ADD CONSTRAINT inventory_logs_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES product_variants(id) ON DELETE SET NULL;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE SET NULL;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES product_variants(id) ON DELETE SET NULL;
ALTER TABLE public.orders ADD CONSTRAINT orders_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.orders ADD CONSTRAINT orders_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_pack_id_fkey FOREIGN KEY (pack_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT;
ALTER TABLE public.pack_items ADD CONSTRAINT pack_items_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES product_variants(id) ON DELETE RESTRICT;
ALTER TABLE public.product_images ADD CONSTRAINT product_images_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.product_sauces ADD CONSTRAINT product_sauces_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.product_sauces ADD CONSTRAINT product_sauces_sauce_id_fkey FOREIGN KEY (sauce_id) REFERENCES sauces(id) ON DELETE CASCADE;
ALTER TABLE public.product_supplements ADD CONSTRAINT product_supplements_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.product_supplements ADD CONSTRAINT product_supplements_supplement_id_fkey FOREIGN KEY (supplement_id) REFERENCES supplements(id) ON DELETE CASCADE;
ALTER TABLE public.product_variants ADD CONSTRAINT product_variants_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE;
ALTER TABLE public.products ADD CONSTRAINT products_category_id_fkey FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE SET NULL;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public.promotions ADD CONSTRAINT promotions_link_product_id_fkey FOREIGN KEY (link_product_id) REFERENCES products(id) ON DELETE SET NULL;
ALTER TABLE public.push_subscriptions ADD CONSTRAINT push_subscriptions_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE;

-- 3. Application indexes
CREATE INDEX idx_inventory_logs_product ON public.inventory_logs USING btree (product_id, created_at DESC);
CREATE INDEX idx_inventory_logs_variant ON public.inventory_logs USING btree (variant_id);
CREATE INDEX idx_order_items_order_id ON public.order_items USING btree (order_id);
CREATE INDEX idx_order_items_product_id ON public.order_items USING btree (product_id);
CREATE INDEX idx_orders_cancelled_by ON public.orders USING btree (cancelled_by) WHERE (cancelled_by IS NOT NULL);
CREATE INDEX idx_orders_created_at_desc ON public.orders USING btree (created_at DESC);
CREATE INDEX idx_orders_delivery_available ON public.orders USING btree (created_at) WHERE ((order_type = 'delivery'::order_type) AND (status = 'ready'::order_status) AND (driver_id IS NULL));
CREATE INDEX idx_orders_delivery_mine ON public.orders USING btree (driver_id, created_at DESC) WHERE ((order_type = 'delivery'::order_type) AND (driver_id IS NOT NULL));
CREATE INDEX idx_orders_driver_id ON public.orders USING btree (driver_id) WHERE (driver_id IS NOT NULL);
CREATE INDEX idx_orders_order_type ON public.orders USING btree (order_type);
CREATE INDEX idx_orders_status ON public.orders USING btree (status);
CREATE INDEX idx_orders_status_created ON public.orders USING btree (status, created_at DESC);
CREATE INDEX idx_orders_table_number ON public.orders USING btree (table_number) WHERE (table_number IS NOT NULL);
CREATE INDEX idx_pack_items_pack ON public.pack_items USING btree (pack_id);
CREATE UNIQUE INDEX pack_items_unique_line ON public.pack_items USING btree (pack_id, product_id, COALESCE(variant_id, (0)::bigint));
CREATE INDEX idx_product_images_product ON public.product_images USING btree (product_id, sort_order);
CREATE INDEX idx_product_sauces_sauce ON public.product_sauces USING btree (sauce_id);
CREATE INDEX idx_product_supplements_supplement ON public.product_supplements USING btree (supplement_id);
CREATE INDEX idx_product_variants_product ON public.product_variants USING btree (product_id, sort_order);
CREATE INDEX idx_products_available ON public.products USING btree (is_available) WHERE is_available;
CREATE INDEX idx_products_category_id ON public.products USING btree (category_id);
CREATE INDEX push_subscriptions_order_id_idx ON public.push_subscriptions USING btree (order_id);

-- 4. Application functions and triggers
CREATE OR REPLACE FUNCTION public.current_user_role()
 RETURNS user_role
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid();
$function$
;

CREATE OR REPLACE FUNCTION public.decrement_product_stock()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.product_id is null then
    return null;
  end if;

  if new.variant_id is not null then
    update public.product_variants
       set stock = greatest(stock - new.quantity, 0)
     where id = new.variant_id;

    insert into public.inventory_logs (product_id, variant_id, change, reason, notes)
    values (new.product_id, new.variant_id, -new.quantity, 'sale',
            'Sold in order #' || (1000 + new.order_id));
  else
    update public.products
       set stock = greatest(stock - new.quantity, 0)
     where id = new.product_id;

    insert into public.inventory_logs (product_id, change, reason, notes)
    values (new.product_id, -new.quantity, 'sale',
            'Sold in order #' || (1000 + new.order_id));
  end if;
  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_delivery_transition()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  rank jsonb := '{"unassigned":0,"accepted":1,"picked_up":2,"on_the_way":3,"delivered":4}'::jsonb;
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    if new.cancel_reason is null then
      new.driver_id := null;
      new.delivery_status := 'unassigned';
    end if;
    return new;
  end if;

  if old.driver_id is not null and new.driver_id is not null
     and old.driver_id <> new.driver_id then
    raise exception
      'orders.driver_id cannot be reassigned directly from one driver to another (order %, % -> %)',
      new.id, old.driver_id, new.driver_id;
  end if;

  if new.driver_id is not null
     and (rank ->> new.delivery_status::text)::int < (rank ->> old.delivery_status::text)::int then
    raise exception
      'orders.delivery_status cannot move backward (order %, % -> %)',
      new.id, old.delivery_status, new.delivery_status;
  end if;

  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.profiles (id, email, full_name, role)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1)),
    'pending'                                   -- un admin doit promouvoir explicitement
  );
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$function$
;

CREATE OR REPLACE FUNCTION public.is_driver()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.current_user_role() = 'delivery_driver';
$function$
;

CREATE OR REPLACE FUNCTION public.is_staff()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from public.profiles
    where id = auth.uid()
      and role in ('admin', 'cashier', 'kitchen', 'delivery_driver')
  );
$function$
;

CREATE OR REPLACE FUNCTION public.prevent_self_role_escalation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.role is distinct from old.role
     and not public.is_admin()
     and auth.role() is distinct from 'service_role' then
    new.role := old.role;
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.recalc_order_totals()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  target_order bigint := coalesce(new.order_id, old.order_id);
begin
  update public.orders o
     set subtotal = coalesce(s.sum, 0),
         total    = round(coalesce(s.sum, 0) - o.discount + o.delivery_fee, 2)
    from (select order_id, sum(line_total) as sum
            from public.order_items
           where order_id = target_order
           group by order_id) s
   where o.id = target_order;

  update public.orders
     set subtotal = 0, total = delivery_fee
   where id = target_order
     and not exists (select 1 from public.order_items where order_id = target_order);

  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id bigint, p_note text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record;
  claimed bigint;
begin
  -- "Réclame" la commande : une seule exécution gagne, même en cas d'appels simultanés.
  update public.orders
     set stock_restored_at = now()
   where id = p_order_id and stock_restored_at is null
  returning id into claimed;

  if claimed is null then
    return false;
  end if;

  for r in
    select product_id, variant_id, quantity
      from public.order_items
     where order_id = p_order_id and product_id is not null
  loop
    if r.variant_id is not null then
      update public.product_variants set stock = stock + r.quantity where id = r.variant_id;
      insert into public.inventory_logs (product_id, variant_id, change, reason, notes)
      values (r.product_id, r.variant_id, r.quantity, 'correction',
              coalesce(p_note, 'Order #' || (1000 + p_order_id) || ' cancelled — stock restored'));
    else
      update public.products set stock = stock + r.quantity where id = r.product_id;
      insert into public.inventory_logs (product_id, change, reason, notes)
      values (r.product_id, r.quantity, 'correction',
              coalesce(p_note, 'Order #' || (1000 + p_order_id) || ' cancelled — stock restored'));
    end if;
  end loop;

  return true;
end $function$
;

CREATE OR REPLACE FUNCTION public.set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  new.updated_at := now();
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.sync_product_stock_from_variants()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  pid bigint;
begin
  if tg_op = 'DELETE' then
    pid := old.product_id;
  else
    pid := new.product_id;
  end if;

  update public.products
     set stock = coalesce((
           select sum(v.stock)
             from public.product_variants v
            where v.product_id = pid and v.is_available
         ), 0)
   where id = pid
     and exists (select 1 from public.product_variants v where v.product_id = pid);
  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.sync_table_occupancy()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- a new dine-in order seats the table
  if tg_op = 'INSERT' and new.order_type = 'dine_in' and new.table_number is not null then
    update public.tables set status = 'occupied' where table_number = new.table_number;
  end if;

  -- closing a dine-in order frees the table
  if tg_op = 'UPDATE'
     and new.status in ('completed', 'cancelled')
     and old.status not in ('completed', 'cancelled')
     and new.table_number is not null then
    update public.tables set status = 'available' where table_number = new.table_number;
  end if;

  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.validate_order_fields()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if new.order_type = 'dine_in' and new.table_number is null then
    raise exception 'dine_in orders require a table_number';
  end if;

  if new.order_type = 'delivery' and (
       new.customer_name    is null or
       new.customer_phone   is null or
       new.delivery_address is null) then
    raise exception 'delivery orders require customer_name, customer_phone and delivery_address';
  end if;

  return new;
end $function$
;

CREATE TRIGGER trg_categories_updated BEFORE UPDATE ON categories FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_order_items_recalc AFTER INSERT OR DELETE OR UPDATE ON order_items FOR EACH ROW EXECUTE FUNCTION recalc_order_totals();

CREATE TRIGGER trg_order_items_stock AFTER INSERT ON order_items FOR EACH ROW EXECUTE FUNCTION decrement_product_stock();

CREATE TRIGGER trg_orders_delivery_guard BEFORE UPDATE ON orders FOR EACH ROW EXECUTE FUNCTION guard_delivery_transition();

CREATE TRIGGER trg_orders_occupancy AFTER INSERT OR UPDATE ON orders FOR EACH ROW EXECUTE FUNCTION sync_table_occupancy();

CREATE TRIGGER trg_orders_updated BEFORE UPDATE ON orders FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_orders_validate BEFORE INSERT OR UPDATE ON orders FOR EACH ROW EXECUTE FUNCTION validate_order_fields();

CREATE TRIGGER trg_product_variants_sync_stock AFTER INSERT OR DELETE OR UPDATE OF stock, is_available ON product_variants FOR EACH ROW EXECUTE FUNCTION sync_product_stock_from_variants();

CREATE TRIGGER trg_product_variants_updated_at BEFORE UPDATE ON product_variants FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_products_updated BEFORE UPDATE ON products FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_profiles_prevent_role_escalation BEFORE UPDATE ON profiles FOR EACH ROW EXECUTE FUNCTION prevent_self_role_escalation();

CREATE TRIGGER trg_profiles_updated BEFORE UPDATE ON profiles FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_promotions_updated_at BEFORE UPDATE ON promotions FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_sauces_updated_at BEFORE UPDATE ON sauces FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_settings_updated BEFORE UPDATE ON settings FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_supplements_updated_at BEFORE UPDATE ON supplements FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER trg_tables_updated BEFORE UPDATE ON tables FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- 5. RLS flags and policies (current production baseline)
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pack_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_images ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_sauces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_supplements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promotions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sauces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.supplements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tables ENABLE ROW LEVEL SECURITY;
CREATE POLICY categories_public_read ON public.categories AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY categories_staff_write ON public.categories AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY inventory_admin_delete ON public.inventory_logs AS PERMISSIVE FOR DELETE TO PUBLIC USING (is_admin());
CREATE POLICY inventory_staff_insert ON public.inventory_logs AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (is_staff());
CREATE POLICY inventory_staff_read ON public.inventory_logs AS PERMISSIVE FOR SELECT TO PUBLIC USING (is_staff());
CREATE POLICY order_items_admin_delete ON public.order_items AS PERMISSIVE FOR DELETE TO PUBLIC USING (is_admin());
CREATE POLICY order_items_public_insert ON public.order_items AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (true);
CREATE POLICY order_items_staff_read ON public.order_items AS PERMISSIVE FOR SELECT TO PUBLIC USING (is_staff());
CREATE POLICY order_items_staff_update ON public.order_items AS PERMISSIVE FOR UPDATE TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY orders_admin_delete ON public.orders AS PERMISSIVE FOR DELETE TO PUBLIC USING (is_admin());
CREATE POLICY orders_driver_scope_read ON public.orders AS RESTRICTIVE FOR SELECT TO PUBLIC USING (((NOT is_driver()) OR ((order_type = 'delivery'::order_type) AND (((status = 'ready'::order_status) AND (driver_id IS NULL)) OR (driver_id = auth.uid())))));
CREATE POLICY orders_driver_scope_update ON public.orders AS RESTRICTIVE FOR UPDATE TO PUBLIC USING (((NOT is_driver()) OR ((order_type = 'delivery'::order_type) AND ((driver_id IS NULL) OR (driver_id = auth.uid()))))) WITH CHECK (((NOT is_driver()) OR ((order_type = 'delivery'::order_type) AND ((driver_id IS NULL) OR (driver_id = auth.uid())))));
CREATE POLICY orders_public_insert ON public.orders AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (true);
CREATE POLICY orders_staff_read ON public.orders AS PERMISSIVE FOR SELECT TO PUBLIC USING (is_staff());
CREATE POLICY orders_staff_update ON public.orders AS PERMISSIVE FOR UPDATE TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY product_images_public_read ON public.product_images AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY product_images_staff_write ON public.product_images AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY product_sauces_public_read ON public.product_sauces AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY product_sauces_staff_write ON public.product_sauces AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY product_supplements_public_read ON public.product_supplements AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY product_supplements_staff_write ON public.product_supplements AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY product_variants_public_read ON public.product_variants AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY product_variants_staff_write ON public.product_variants AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY products_public_read ON public.products AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY products_staff_write ON public.products AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY profiles_select_own_or_admin ON public.profiles AS PERMISSIVE FOR SELECT TO PUBLIC USING (((auth.uid() = id) OR is_admin()));
CREATE POLICY profiles_update_own ON public.profiles AS PERMISSIVE FOR UPDATE TO PUBLIC USING ((auth.uid() = id)) WITH CHECK ((auth.uid() = id));
CREATE POLICY promotions_public_read ON public.promotions AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY promotions_staff_write ON public.promotions AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY sauces_public_read ON public.sauces AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY sauces_staff_write ON public.sauces AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY settings_admin_update ON public.settings AS PERMISSIVE FOR UPDATE TO PUBLIC USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY settings_public_read ON public.settings AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY supplements_public_read ON public.supplements AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY supplements_staff_write ON public.supplements AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY tables_public_read ON public.tables AS PERMISSIVE FOR SELECT TO PUBLIC USING (true);
CREATE POLICY tables_staff_write ON public.tables AS PERMISSIVE FOR ALL TO PUBLIC USING (is_staff()) WITH CHECK (is_staff());

-- 6. Current schema/table/sequence/function grants
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.audit_logs TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.audit_logs TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.audit_logs TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.categories TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.categories TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.categories TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.inventory_logs TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.inventory_logs TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.inventory_logs TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.order_items TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.order_items TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.order_items TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.orders TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.orders TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.orders TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pack_items TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pack_items TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.pack_items TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_images TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_images TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_images TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_sauces TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_sauces TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_sauces TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_supplements TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_supplements TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_supplements TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_variants TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_variants TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.product_variants TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.products TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.products TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.products TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.profiles TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.promotions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.promotions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.promotions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.push_subscriptions TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.push_subscriptions TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.push_subscriptions TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sauces TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sauces TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.sauces TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.settings TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.settings TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.settings TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.supplements TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.supplements TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.supplements TO service_role;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tables TO anon;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tables TO authenticated;
GRANT DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE public.tables TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.audit_logs_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.audit_logs_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.audit_logs_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.categories_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.categories_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.categories_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.inventory_logs_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.inventory_logs_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.inventory_logs_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.order_items_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.order_items_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.order_items_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.orders_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.orders_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.orders_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.pack_items_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.pack_items_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.pack_items_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_images_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_images_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_images_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_variants_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_variants_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.product_variants_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.products_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.products_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.products_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.promotions_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.promotions_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.promotions_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.push_subscriptions_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.push_subscriptions_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.push_subscriptions_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.sauces_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.sauces_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.sauces_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.supplements_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.supplements_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.supplements_id_seq TO service_role;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.tables_id_seq TO anon;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.tables_id_seq TO authenticated;
GRANT SELECT, UPDATE, USAGE ON SEQUENCE public.tables_id_seq TO service_role;
-- Preserve the live production ACLs: trigger-only / privileged helpers are not callable by browser roles.
REVOKE ALL ON FUNCTION public.current_user_role() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.decrement_product_stock() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_staff() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.prevent_self_role_escalation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.recalc_order_totals() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.restore_order_stock(bigint, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_product_stock_from_variants() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_table_occupancy() FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.current_user_role() TO service_role;
GRANT EXECUTE ON FUNCTION public.decrement_product_stock() TO service_role;
GRANT EXECUTE ON FUNCTION public.guard_delivery_transition() TO anon;
GRANT EXECUTE ON FUNCTION public.guard_delivery_transition() TO authenticated;
GRANT EXECUTE ON FUNCTION public.guard_delivery_transition() TO service_role;
GRANT EXECUTE ON FUNCTION public.handle_new_user() TO service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin() TO service_role;
GRANT EXECUTE ON FUNCTION public.is_driver() TO anon;
GRANT EXECUTE ON FUNCTION public.is_driver() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_driver() TO service_role;
GRANT EXECUTE ON FUNCTION public.is_staff() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_staff() TO service_role;
GRANT EXECUTE ON FUNCTION public.prevent_self_role_escalation() TO service_role;
GRANT EXECUTE ON FUNCTION public.recalc_order_totals() TO service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(bigint, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO anon;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO service_role;
GRANT EXECUTE ON FUNCTION public.sync_product_stock_from_variants() TO service_role;
GRANT EXECUTE ON FUNCTION public.sync_table_occupancy() TO service_role;
GRANT EXECUTE ON FUNCTION public.validate_order_fields() TO anon;
GRANT EXECUTE ON FUNCTION public.validate_order_fields() TO authenticated;
GRANT EXECUTE ON FUNCTION public.validate_order_fields() TO service_role;

-- 7. Current default privileges for future objects
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT SELECT, UPDATE, USAGE ON SEQUENCES TO service_role;

-- 8. Storage bucket configuration and policies
INSERT INTO storage.buckets (id,name,public,file_size_limit,allowed_mime_types) VALUES ('menu-images','menu-images',true,NULL,NULL) ON CONFLICT (id) DO UPDATE SET name=EXCLUDED.name,public=EXCLUDED.public,file_size_limit=EXCLUDED.file_size_limit,allowed_mime_types=EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS menu_images_admin_delete ON storage.objects;
CREATE POLICY menu_images_admin_delete ON storage.objects AS PERMISSIVE FOR DELETE TO PUBLIC USING (((bucket_id = 'menu-images'::text) AND is_admin()));
DROP POLICY IF EXISTS menu_images_admin_insert ON storage.objects;
CREATE POLICY menu_images_admin_insert ON storage.objects AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (((bucket_id = 'menu-images'::text) AND is_admin()));
DROP POLICY IF EXISTS menu_images_admin_update ON storage.objects;
CREATE POLICY menu_images_admin_update ON storage.objects AS PERMISSIVE FOR UPDATE TO PUBLIC USING (((bucket_id = 'menu-images'::text) AND is_admin()));
DROP POLICY IF EXISTS menu_images_public_read ON storage.objects;
CREATE POLICY menu_images_public_read ON storage.objects AS PERMISSIVE FOR SELECT TO PUBLIC USING ((bucket_id = 'menu-images'::text));

-- 9. Schema USAGE grants
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;
GRANT USAGE ON SCHEMA storage TO anon;
GRANT USAGE ON SCHEMA storage TO authenticated;
GRANT USAGE ON SCHEMA storage TO service_role;

COMMIT;

-- ============================================================================
-- END SOURCE supabase/schema.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261209041700_restrict_public_order_inserts.sql
-- ============================================================================

-- Restrict direct client-side order creation.
-- Customer checkout and cashier orders are created through /api/orders,
-- whose server-side Supabase client uses the service_role key.
-- No order rows or other application data are modified.

begin;

-- Remove the permissive RLS policies that allowed anonymous direct inserts.
drop policy if exists orders_public_insert on public.orders;
drop policy if exists order_items_public_insert on public.order_items;

-- Revoke from PUBLIC as well as the API roles. PUBLIC grants are inherited
-- by anon/authenticated, so revoking only the named roles is not sufficient
-- as a general hardening measure.
revoke insert on table public.orders from public, anon, authenticated;
revoke insert on table public.order_items from public, anon, authenticated;

-- Clients must not consume order identity values directly either.
-- The server-side service_role retains sequence access for /api/orders.
revoke all on sequence public.orders_id_seq
  from public, anon, authenticated;
revoke all on sequence public.order_items_id_seq
  from public, anon, authenticated;

-- Fail atomically if the privileged server role cannot create orders.
do $$
begin
  if not has_table_privilege('service_role', 'public.orders', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.orders';
  end if;
  if not has_table_privilege('service_role', 'public.order_items', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.order_items';
  end if;
  if not has_sequence_privilege('service_role', 'public.orders_id_seq', 'USAGE') then
    raise exception 'service_role must retain USAGE on public.orders_id_seq';
  end if;
  if not has_sequence_privilege('service_role', 'public.order_items_id_seq', 'USAGE') then
    raise exception 'service_role must retain USAGE on public.order_items_id_seq';
  end if;
end
$$;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261209041700_restrict_public_order_inserts.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211170000_revoke_public_truncate.sql
-- ============================================================================

-- Remove TRUNCATE from public API roles.
-- TRUNCATE bypasses row-level security, so it must not be granted to
-- anon/authenticated on existing tables or future public tables.
-- Keep service_role and owner privileges unchanged.

begin;

revoke truncate on all tables in schema public
  from public, anon, authenticated;

alter default privileges for role postgres in schema public
  revoke truncate on tables from public, anon, authenticated;

alter default privileges for role supabase_admin in schema public
  revoke truncate on tables from public, anon, authenticated;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211170000_revoke_public_truncate.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211171000_harden_security_definer_functions.sql
-- ============================================================================

-- Harden SECURITY DEFINER functions and the delivery transition trigger.
-- All non-system objects are explicitly schema-qualified.

begin;

-- The role helper must schema-qualify auth.uid() because search_path is empty.
create or replace function public.current_user_role()
returns public.user_role
language sql
stable
security definer
set search_path = ''
as $function$
  select p.role
  from public.profiles as p
  where p.id = auth.uid();
$function$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles as p
    where p.id = auth.uid()
      and p.role = 'admin'
  );
$function$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles as p
    where p.id = auth.uid()
      and p.role in ('admin', 'cashier', 'kitchen')
  );
$function$;

create or replace function public.is_driver()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select public.current_user_role() = 'delivery_driver';
$function$;

-- Trigger function uses auth.role(); schema-qualify it too.
create or replace function public.prevent_self_role_escalation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.role is distinct from old.role
     and not public.is_admin()
     and auth.role() is distinct from 'service_role' then
    new.role := old.role;
  end if;
  return new;
end;
$function$;

alter function public.decrement_product_stock() set search_path = '';
alter function public.handle_new_user() set search_path = '';
alter function public.recalc_order_totals() set search_path = '';
alter function public.restore_order_stock(bigint, text) set search_path = '';
alter function public.sync_product_stock_from_variants() set search_path = '';
alter function public.sync_table_occupancy() set search_path = '';

-- SECURITY INVOKER trigger, flagged by Supabase Security Advisor.
alter function public.guard_delivery_transition() set search_path = '';

-- is_driver() is used by RLS policies for authenticated staff, not anonymous RPC.
revoke execute on function public.is_driver() from public, anon;
grant execute on function public.is_driver() to authenticated, service_role;

-- PostgreSQL grants EXECUTE to PUBLIC by default for newly created functions.
-- Revoke that global default as well as the explicit schema-level API grants.
alter default privileges for role postgres
  revoke execute on functions from public;
alter default privileges for role supabase_admin
  revoke execute on functions from public;

alter default privileges for role postgres in schema public
  revoke execute on functions from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke execute on functions from anon, authenticated;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211171000_harden_security_definer_functions.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211180000_restrict_order_driver_rls.sql
-- ============================================================================

-- Restrict direct browser access to order data and keep drivers within
-- their delivery scope. All order mutations already go through authenticated
-- server API routes using the service_role client.
begin;

-- Drivers are not managers. This helper is also used by product/inventory
-- write policies, so delivery drivers must not inherit manager privileges.
create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles as p
    where p.id = auth.uid()
      and p.role in ('admin', 'cashier', 'kitchen')
  );
$function$;

-- Public customers use /api/orders with per-order tokens; staff/driver
-- screens use server routes too. Browser subscriptions need SELECT only.
revoke select on table public.orders, public.order_items from public, anon;
grant select on table public.orders, public.order_items to authenticated;

-- No browser role may mutate orders/order_items directly. Server routes use
-- service_role and keep their existing privileges.
revoke insert, update, delete on table public.orders, public.order_items
  from public, anon, authenticated;

-- Remove client-side sequence access as well.
revoke all on sequence public.orders_id_seq, public.order_items_id_seq
  from public, anon, authenticated;

-- Replace broad policies with explicit manager/driver read scopes.
drop policy if exists orders_public_insert on public.orders;
drop policy if exists orders_admin_delete on public.orders;
drop policy if exists orders_driver_scope_update on public.orders;
drop policy if exists orders_staff_update on public.orders;
drop policy if exists orders_staff_read on public.orders;
drop policy if exists orders_driver_scope_read on public.orders;

create policy orders_staff_read on public.orders
  for select to authenticated
  using (public.is_staff());

-- Drivers receive sanitized order data through /api/driver-orders (service_role).
-- Do not grant row-level SELECT here: Postgres row policies cannot hide
-- delivery_otp/access_token columns from a driver who can read a row.
-- Driver clients refresh via the scoped API, polling, and id-only broadcasts.

drop policy if exists order_items_public_insert on public.order_items;
drop policy if exists order_items_admin_delete on public.order_items;
drop policy if exists order_items_staff_update on public.order_items;
drop policy if exists order_items_staff_read on public.order_items;

create policy order_items_staff_read on public.order_items
  for select to authenticated
  using (public.is_staff());

-- Every policy that relies on a staff helper is for signed-in users only.
alter policy categories_staff_write on public.categories to authenticated;
alter policy inventory_admin_delete on public.inventory_logs to authenticated;
alter policy inventory_staff_insert on public.inventory_logs to authenticated;
alter policy inventory_staff_read on public.inventory_logs to authenticated;
alter policy product_images_staff_write on public.product_images to authenticated;
alter policy product_sauces_staff_write on public.product_sauces to authenticated;
alter policy product_supplements_staff_write on public.product_supplements to authenticated;
alter policy product_variants_staff_write on public.product_variants to authenticated;
alter policy products_staff_write on public.products to authenticated;
alter policy promotions_staff_write on public.promotions to authenticated;
alter policy sauces_staff_write on public.sauces to authenticated;
alter policy settings_admin_update on public.settings to authenticated;
alter policy supplements_staff_write on public.supplements to authenticated;
alter policy tables_staff_write on public.tables to authenticated;
alter policy profiles_select_own_or_admin on public.profiles to authenticated;
alter policy profiles_update_own on public.profiles to authenticated;

-- Atomic compatibility assertions.
do $$
begin
  if not has_table_privilege('service_role','public.orders','INSERT')
     or not has_table_privilege('service_role','public.orders','UPDATE')
     or not has_table_privilege('service_role','public.order_items','INSERT')
     or not has_table_privilege('service_role','public.order_items','UPDATE') then
    raise exception 'service_role must retain order write privileges';
  end if;
  if not has_table_privilege('authenticated','public.orders','SELECT')
     or not has_table_privilege('authenticated','public.order_items','SELECT') then
    raise exception 'authenticated must retain SELECT for authorized realtime subscriptions';
  end if;
end $$;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211180000_restrict_order_driver_rls.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211190000_restrict_profile_updates.sql
-- ============================================================================

-- Profile status is read by the signed-in owner, but all profile writes
-- (including driver online status) must pass through trusted server routes.
-- This prevents a browser from changing arbitrary profile columns via the
-- broad profiles_update_own policy. service_role remains the API write path.
begin;

revoke update on table public.profiles from public, anon, authenticated;
grant update on table public.profiles to service_role;

-- Fail fast if the API role lost its write path or browser roles retain one.
do $$
begin
  if has_table_privilege('anon', 'public.profiles', 'UPDATE')
     or has_table_privilege('authenticated', 'public.profiles', 'UPDATE') then
    raise exception 'anon/authenticated must not update profiles directly';
  end if;
  if not has_table_privilege('service_role', 'public.profiles', 'UPDATE') then
    raise exception 'service_role must retain profile UPDATE for trusted APIs';
  end if;
  if not has_table_privilege('authenticated', 'public.profiles', 'SELECT') then
    raise exception 'authenticated must retain profile SELECT';
  end if;
end $$;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211190000_restrict_profile_updates.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211200000_revoke_browser_table_writes.sql
-- ============================================================================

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

-- ============================================================================
-- END SOURCE supabase/migrations/20261211200000_revoke_browser_table_writes.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211210000_harden_menu_storage.sql
-- ============================================================================

-- Keep the public menu-images bucket readable, but enforce the same
-- upload limits as the trusted /api/upload route and prevent direct browser
-- writes to storage.objects. The server API uses service_role (BYPASSRLS).
begin;

update storage.buckets
set file_size_limit = 3145728,
    allowed_mime_types = array['image/webp', 'image/gif']::text[]
where id = 'menu-images';

do $$
begin
  if not exists (select 1 from storage.buckets where id='menu-images') then
    raise exception 'Storage bucket menu-images does not exist';
  end if;
end $$;

drop policy if exists menu_images_admin_insert on storage.objects;
drop policy if exists menu_images_admin_update on storage.objects;
drop policy if exists menu_images_admin_delete on storage.objects;

do $$
begin
  if exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname in ('menu_images_admin_insert','menu_images_admin_update','menu_images_admin_delete')
  ) then
    raise exception 'direct browser write policies remain on storage.objects';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='storage' and tablename='objects'
      and policyname='menu_images_public_read' and cmd='SELECT'
  ) then
    raise exception 'public menu image read policy must remain';
  end if;
  if not exists (
    select 1 from storage.buckets
    where id='menu-images' and public=true and file_size_limit=3145728
      and allowed_mime_types=array['image/webp','image/gif']::text[]
  ) then
    raise exception 'menu-images bucket upload constraints were not applied';
  end if;
end $$;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211210000_harden_menu_storage.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211220000_reject_overselling_stock.sql
-- ============================================================================

-- Prevent concurrent orders from selling more stock than is available.
-- The UPDATE predicate is evaluated under the row lock; a competing transaction
-- rechecks it after the first transaction commits.
begin;

create or replace function public.decrement_product_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  affected integer;
begin
  if new.product_id is null then
    return null;
  end if;

  if new.quantity is null or new.quantity <= 0 then
    raise exception 'Invalid order quantity' using errcode = '23514';
  end if;

  if new.variant_id is not null then
    update public.product_variants
       set stock = stock - new.quantity
     where id = new.variant_id
       and product_id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;

    if affected <> 1 then
      raise exception 'Insufficient stock for product % variant %',
        new.product_id, new.variant_id
        using errcode = 'P0001';
    end if;

    insert into public.inventory_logs
      (product_id, variant_id, change, reason, notes)
    values
      (new.product_id, new.variant_id, -new.quantity, 'sale',
       'Sold in order #' || (1000 + new.order_id));
  else
    update public.products
       set stock = stock - new.quantity
     where id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;

    if affected <> 1 then
      raise exception 'Insufficient stock for product %', new.product_id
        using errcode = 'P0001';
    end if;

    insert into public.inventory_logs
      (product_id, change, reason, notes)
    values
      (new.product_id, -new.quantity, 'sale',
       'Sold in order #' || (1000 + new.order_id));
  end if;

  return null;
end;
$$;

revoke execute on function public.decrement_product_stock()
  from public, anon, authenticated;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211220000_reject_overselling_stock.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211230000_pack_component_stock_snapshots.sql
-- Pack inventory snapshots: decrement the pack SKU and its exact components,
-- then restore those same buckets from the immutable order-line snapshot.
begin;

alter table public.order_items
  add column if not exists pack_components jsonb;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.order_items'::regclass
      and conname='order_items_pack_components_array'
  ) then
    alter table public.order_items
      add constraint order_items_pack_components_array
      check (pack_components is null or jsonb_typeof(pack_components)='array');
  end if;
end $$;

create or replace function public.decrement_product_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  affected integer;
  component record;
  component_demand integer;
begin
  if new.product_id is null then
    return null;
  end if;

  if new.quantity is null or new.quantity <= 0 then
    raise exception 'Invalid order quantity' using errcode = '23514';
  end if;

  -- The pack itself has its own SKU stock, just like any other product.
  if new.variant_id is not null then
    update public.product_variants
       set stock = stock - new.quantity
     where id = new.variant_id
       and product_id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;
    if affected <> 1 then
      raise exception 'Insufficient stock for product % variant %',
        new.product_id, new.variant_id using errcode = 'P0001';
    end if;
    insert into public.inventory_logs
      (product_id, variant_id, change, reason, notes)
    values (new.product_id, new.variant_id, -new.quantity, 'sale',
      'Sold in order #' || (1000 + new.order_id));
  else
    update public.products
       set stock = stock - new.quantity
     where id = new.product_id and stock >= new.quantity;
    get diagnostics affected = row_count;
    if affected <> 1 then
      raise exception 'Insufficient stock for product %', new.product_id
        using errcode = 'P0001';
    end if;
    insert into public.inventory_logs
      (product_id, change, reason, notes)
    values (new.product_id, -new.quantity, 'sale',
      'Sold in order #' || (1000 + new.order_id));
  end if;

  -- NULL means a historical/non-pack line. New pack lines carry a complete
  -- immutable snapshot captured by the API from pack_items at checkout.
  if new.pack_components is not null then
    if jsonb_typeof(new.pack_components) <> 'array' then
      raise exception 'Invalid pack component snapshot' using errcode = '23514';
    end if;

    for component in
      select x.product_id, x.variant_id, x.quantity
        from jsonb_to_recordset(new.pack_components)
          as x(product_id bigint, variant_id bigint, quantity integer)
       order by x.product_id, coalesce(x.variant_id, 0)
    loop
      if component.product_id is null or component.quantity is null
         or component.quantity <= 0 then
        raise exception 'Invalid pack component quantity' using errcode = '23514';
      end if;
      component_demand := new.quantity * component.quantity;
      if component_demand <= 0 then
        raise exception 'Invalid pack component demand' using errcode = '23514';
      end if;

      if component.variant_id is not null then
        update public.product_variants
           set stock = stock - component_demand
         where id = component.variant_id
           and product_id = component.product_id
           and stock >= component_demand;
        get diagnostics affected = row_count;
        if affected <> 1 then
          raise exception 'Insufficient pack component stock for product % variant %',
            component.product_id, component.variant_id using errcode = 'P0001';
        end if;
        insert into public.inventory_logs
          (product_id, variant_id, change, reason, notes)
        values (component.product_id, component.variant_id, -component_demand, 'sale',
          'Pack component sold in order #' || (1000 + new.order_id));
      else
        update public.products
           set stock = stock - component_demand
         where id = component.product_id and stock >= component_demand;
        get diagnostics affected = row_count;
        if affected <> 1 then
          raise exception 'Insufficient pack component stock for product %',
            component.product_id using errcode = 'P0001';
        end if;
        insert into public.inventory_logs
          (product_id, change, reason, notes)
        values (component.product_id, -component_demand, 'sale',
          'Pack component sold in order #' || (1000 + new.order_id));
      end if;
    end loop;
  end if;

  return null;
end;
$$;

create or replace function public.prevent_order_pack_snapshot_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.pack_components is distinct from new.pack_components then
    raise exception 'Pack component snapshots are immutable after checkout'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_order_items_pack_snapshot_immutable on public.order_items;
create trigger trg_order_items_pack_snapshot_immutable
before update of pack_components on public.order_items
for each row execute function public.prevent_order_pack_snapshot_change();

create or replace function public.restore_order_stock(
  p_order_id bigint,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  component record;
  claimed bigint;
  restore_quantity integer;
  affected integer;
  note_text text;
begin
  if exists (
    select 1 from public.order_items
     where order_id = p_order_id
       and product_id is null
  ) then
    raise exception 'Order % contains lines without product IDs; manual stock reconciliation is required', p_order_id
      using errcode = 'P0001';
  end if;

  update public.orders
     set stock_restored_at = pg_catalog.now()
   where id = p_order_id and stock_restored_at is null
  returning id into claimed;

  if claimed is null then
    return false;
  end if;

  note_text := coalesce(p_note, 'Order #' || (1000 + p_order_id) || ' cancelled — stock restored');

  for r in
    select product_id, variant_id, quantity, pack_components
      from public.order_items
     where order_id = p_order_id and product_id is not null
     order by product_id, coalesce(variant_id, 0), id
  loop
    if r.quantity is null or r.quantity <= 0 then
      raise exception 'Invalid order item quantity while restoring order %', p_order_id;
    end if;

    if r.variant_id is not null then
      update public.product_variants
         set stock = stock + r.quantity
       where id = r.variant_id and product_id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % variant % for order %',
          r.product_id, r.variant_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, variant_id, change, reason, notes)
      values (r.product_id, r.variant_id, r.quantity, 'correction', note_text);
    else
      update public.products set stock = stock + r.quantity where id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % for order %', r.product_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, change, reason, notes)
      values (r.product_id, r.quantity, 'correction', note_text);
    end if;

    -- Legacy orders have NULL snapshots: restore only their original SKU,
    -- never infer component quantities from today's editable pack_items.
    if r.pack_components is not null then
      for component in
        select x.product_id, x.variant_id, x.quantity
          from jsonb_to_recordset(r.pack_components)
            as x(product_id bigint, variant_id bigint, quantity integer)
         order by x.product_id, coalesce(x.variant_id, 0)
      loop
        if component.product_id is null or component.quantity is null
           or component.quantity <= 0 then
          raise exception 'Invalid stored pack component snapshot on order %', p_order_id;
        end if;
        restore_quantity := r.quantity * component.quantity;
        if restore_quantity <= 0 then
          raise exception 'Invalid pack restore quantity on order %', p_order_id;
        end if;

        if component.variant_id is not null then
          update public.product_variants
             set stock = stock + restore_quantity
           where id = component.variant_id and product_id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product % variant %',
              component.product_id, component.variant_id;
          end if;
          insert into public.inventory_logs
            (product_id, variant_id, change, reason, notes)
          values (component.product_id, component.variant_id, restore_quantity,
            'correction', note_text || ' (pack component)');
        else
          update public.products
             set stock = stock + restore_quantity
           where id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product %', component.product_id;
          end if;
          insert into public.inventory_logs
            (product_id, change, reason, notes)
          values (component.product_id, restore_quantity, 'correction',
            note_text || ' (pack component)');
        end if;
      end loop;
    end if;
  end loop;

  return true;
end;
$$;

revoke execute on function public.decrement_product_stock() from public, anon, authenticated;
revoke execute on function public.restore_order_stock(bigint, text) from public, anon, authenticated;
revoke execute on function public.prevent_order_pack_snapshot_change() from public, anon, authenticated;

commit;

-- END SOURCE supabase/migrations/20261211230000_pack_component_stock_snapshots.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211240000_atomic_cancel_delete_stock_restore.sql
-- ============================================================================

-- Make cancellation state transitions and stock restoration one transaction.
-- These RPCs are called only by the trusted server using service_role.
begin;

create or replace function public.cancel_order_by_customer(
  p_order_id bigint,
  p_access_token uuid,
  p_cancel_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if p_access_token is null or v_order.access_token is null
     or v_order.access_token is distinct from p_access_token then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if v_order.status::text <> 'pending' then
    raise exception 'Order is no longer cancellable' using errcode = 'P0001';
  end if;
  if v_order.created_at < pg_catalog.now() - interval '5 minutes' then
    raise exception 'Cancellation window expired' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancel_reason = left(coalesce(p_cancel_reason, ''), 400),
         cancelled_by = 'customer'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by customer — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.cancel_order_by_staff(
  p_order_id bigint,
  p_expected_status text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if v_order.status::text is distinct from p_expected_status
     or v_order.status::text in ('completed','cancelled') then
    raise exception 'Order status changed or is not cancellable' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancelled_by = 'staff'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by staff — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.cancel_order_by_driver(
  p_order_id bigint,
  p_driver_id uuid,
  p_expected_delivery_status text,
  p_cancel_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if p_driver_id is null or v_order.driver_id is distinct from p_driver_id
     or v_order.order_type::text <> 'delivery'
     or v_order.delivery_status::text is distinct from p_expected_delivery_status
     or v_order.delivery_status::text not in ('accepted','picked_up','on_the_way') then
    raise exception 'Driver order state changed or is not cancellable' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancel_reason = left(coalesce(p_cancel_reason, ''), 400),
         cancelled_by = 'driver'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by driver — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.delete_order_and_restore_stock(
  p_order_id bigint
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $delete_guard$
declare
  v_order public.orders%rowtype;
  r record;
  v_logged_qty bigint;
  v_sold_qty bigint;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return false;
  end if;

  if v_order.status::text = 'cancelled' then
    -- Legacy cancelled rows may have been restocked before stock_restored_at
    -- was introduced/reliably maintained. Never restock them blindly.
    -- Accept only exact per-product/variant correction-log evidence.
    if v_order.stock_restored_at is null then
      -- Legacy order lines without product_id cannot be reconciled against
      -- inventory logs. They may predate stock tracking; do not assume they
      -- consumed no stock merely because the foreign key is absent.
      if exists (
        select 1 from public.order_items
         where order_id = p_order_id
           and product_id is null
      ) then
        raise exception 'Legacy cancelled order % contains lines without product IDs; manual stock reconciliation is required', p_order_id
          using errcode = 'P0001';
      end if;

      for r in
        select product_id, variant_id, sum(quantity)::bigint as quantity
          from public.order_items
         where order_id = p_order_id
           and product_id is not null
         group by product_id, variant_id
      loop
        select coalesce(sum(il.change), 0)::bigint
          into v_logged_qty
          from public.inventory_logs il
         where il.product_id = r.product_id
           and il.variant_id is not distinct from r.variant_id
           and il.reason::text = 'correction'
           and il.notes like 'Order #' || (1000 + p_order_id)::text || ' cancelled%';

        if v_logged_qty = r.quantity then
          -- Exact historical cancellation correction proves this line was restored.
          null;
        elsif v_logged_qty = 0 then
          -- A matching sale log with no cancellation correction proves the stock
          -- decrement occurred and no cancellation restore was recorded.
          select coalesce(sum(il.change), 0)::bigint
            into v_sold_qty
            from public.inventory_logs il
           where il.product_id = r.product_id
             and il.variant_id is not distinct from r.variant_id
             and il.reason::text = 'sale'
             and il.notes = 'Sold in order #' || (1000 + p_order_id)::text;

          if v_sold_qty = -r.quantity then
            if r.variant_id is not null then
              update public.product_variants
                 set stock = stock + r.quantity
               where id = r.variant_id;
            else
              update public.products
                 set stock = stock + r.quantity
               where id = r.product_id;
            end if;

            insert into public.inventory_logs(product_id, variant_id, change, reason, notes)
            values (
              r.product_id,
              r.variant_id,
              r.quantity,
              'correction',
              'Order #' || (1000 + p_order_id) || ' deleted by admin — legacy cancellation stock restored'
            );
          else
            raise exception 'Legacy cancelled order % requires stock reconciliation before deletion', p_order_id
              using errcode = 'P0001';
          end if;
        else
          raise exception 'Legacy cancelled order % has partial or conflicting stock logs', p_order_id
            using errcode = 'P0001';
        end if;
      end loop;

      -- No item rows means there is no stock to restore. Exact log matches
      -- above mean stock was already restored. In both cases, claim it once.
      update public.orders
         set stock_restored_at = pg_catalog.now()
       where id = p_order_id
         and stock_restored_at is null;
    end if;
  elsif v_order.status::text <> 'completed' then
    -- Pending/in-progress rows are restored idempotently before deletion.
    perform public.restore_order_stock(
      p_order_id,
      'Order #' || (1000 + p_order_id) || ' deleted by admin — stock restored'
    );
  end if;

  delete from public.order_items where order_id = p_order_id;
  delete from public.orders where id = p_order_id;

  return true;
end;
$delete_guard$;

revoke execute on function public.cancel_order_by_customer(bigint,uuid,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_staff(bigint,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_driver(bigint,uuid,text,text)
  from public, anon, authenticated;
revoke execute on function public.delete_order_and_restore_stock(bigint)
  from public, anon, authenticated;

grant execute on function public.cancel_order_by_customer(bigint,uuid,text) to service_role;
grant execute on function public.cancel_order_by_staff(bigint,text) to service_role;
grant execute on function public.cancel_order_by_driver(bigint,uuid,text,text) to service_role;
grant execute on function public.delete_order_and_restore_stock(bigint) to service_role;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211240000_atomic_cancel_delete_stock_restore.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211250000_atomic_checkout_stock_reservation.sql
-- ============================================================================

-- Create an order, its immutable line snapshots, and all stock reservations atomically.
-- The trusted API supplies server-priced lines; this function re-reads Pack composition
-- from pack_items and locks every affected stock row before the existing stock trigger runs.
begin;

-- Pack edits and checkout use the same lock order: pack_items table, then product rows.
-- This makes the composition snapshot stable for the whole checkout transaction.
create or replace function public.replace_pack_items(
  p_pack_id bigint,
  p_items jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item record;
  v_pack_id bigint;
  v_product public.products%rowtype;
begin
  if p_pack_id is null or p_items is null
     or pg_catalog.jsonb_typeof(p_items) <> 'array'
     or pg_catalog.jsonb_array_length(p_items) > 50 then
    raise exception 'Invalid Pack contents' using errcode = '22023';
  end if;

  lock table public.pack_items in row exclusive mode;
  select id into v_pack_id from public.products
   where id=p_pack_id and is_pack is true
   for update;
  if not found then
    raise exception 'Pack product not found or is not a Pack' using errcode = 'P0001';
  end if;

  for v_item in
    select x.product_id, x.variant_id, x.quantity
      from pg_catalog.jsonb_to_recordset(p_items)
        as x(product_id bigint, variant_id bigint, quantity integer)
  loop
    if v_item.product_id is null or v_item.quantity is null
       or v_item.quantity < 1 or v_item.quantity > 20
       or v_item.product_id = p_pack_id then
      raise exception 'Invalid Pack component' using errcode = '22023';
    end if;
    select * into v_product from public.products where id=v_item.product_id;
    if not found or not v_product.is_available or coalesce(v_product.is_pack,false) then
      raise exception 'Pack components must be available non-Pack products' using errcode = '22023';
    end if;
    if v_item.variant_id is not null then
      if not exists (
        select 1 from public.product_variants pv
         where pv.id=v_item.variant_id and pv.product_id=v_item.product_id and pv.is_available
      ) then
        raise exception 'Invalid Pack component variant' using errcode = '22023';
      end if;
    elsif exists (
      select 1 from public.product_variants pv
       where pv.product_id=v_item.product_id and pv.is_available
    ) then
      raise exception 'Choose a size for every Pack component with sizes' using errcode = '22023';
    end if;
  end loop;

  delete from public.pack_items where pack_id=p_pack_id;
  insert into public.pack_items(pack_id,product_id,quantity,variant_id)
  select p_pack_id, x.product_id, x.quantity, x.variant_id
    from pg_catalog.jsonb_to_recordset(p_items)
      as x(product_id bigint, variant_id bigint, quantity integer);
end;
$$;

create or replace function public.create_order_with_items(
  p_order jsonb,
  p_items jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_item jsonb;
  v_order public.orders%rowtype;
  v_saved_item public.order_items%rowtype;
  v_product public.products%rowtype;
  v_components jsonb;
  v_pack_contents text;
  v_component_count integer;
  v_quantity integer;
  v_product_id bigint;
  v_variant_id bigint;
  v_unit_price numeric(10,2);
  v_stock bigint;
  v_items_result jsonb := '[]'::jsonb;
  v_order_type text;
  v_table_number integer;
  v_variant_available boolean;
begin
  if p_order is null or pg_catalog.jsonb_typeof(p_order) <> 'object'
     or p_items is null or pg_catalog.jsonb_typeof(p_items) <> 'array'
     or pg_catalog.jsonb_array_length(p_items) < 1
     or pg_catalog.jsonb_array_length(p_items) > 50 then
    raise exception 'Invalid checkout payload' using errcode = '22023';
  end if;

  v_order_type := p_order->>'order_type';
  if v_order_type not in ('dine_in','takeaway','delivery') then
    raise exception 'Invalid order type' using errcode = '22023';
  end if;

  -- Take the composition lock before reading product state. This also covers
  -- a product being converted into a Pack concurrently with this checkout.
  -- SHARE locks are compatible across checkouts but block Pack edits until the
  -- complete stock reservation and immutable snapshot have committed.
  lock table public.pack_items in share mode;

  if v_order_type = 'dine_in' then
    v_table_number := nullif(p_order->>'table_number','')::integer;
    if v_table_number is null or v_table_number < 1 or v_table_number > 500 then
      raise exception 'A valid table number is required' using errcode = '22023';
    end if;
  elsif v_order_type = 'delivery' then
    if pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'customer_name',''))) = 0
       or pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'customer_phone',''))) = 0
       or pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'delivery_address',''))) = 0 then
      raise exception 'Delivery orders require customer name, phone and address' using errcode = '22023';
    end if;
  end if;

  if pg_catalog.length(coalesce(p_order->>'access_token','')) < 20
     or pg_catalog.length(coalesce(p_order->>'delivery_otp','')) <> 4 then
    raise exception 'Invalid order credentials' using errcode = '22023';
  end if;

  -- Validate every line before taking locks. Prices and add-on snapshots are
  -- supplied only by the trusted server; browser roles cannot execute this RPC.
  for v_item in select value from pg_catalog.jsonb_array_elements(p_items)
  loop
    v_product_id := nullif(v_item->>'product_id','')::bigint;
    v_quantity := nullif(v_item->>'quantity','')::integer;
    v_variant_id := nullif(v_item->>'variant_id','')::bigint;
    v_unit_price := nullif(v_item->>'unit_price','')::numeric(10,2);

    if v_product_id is null or v_quantity is null or v_quantity < 1 or v_quantity > 20
       or v_unit_price is null or v_unit_price < 0
       or pg_catalog.length(coalesce(v_item->>'product_name','')) = 0 then
      raise exception 'Invalid order line' using errcode = '22023';
    end if;

    select * into v_product
      from public.products
     where id = v_product_id;
    if not found or not v_product.is_available then
      raise exception 'An item is currently unavailable' using errcode = 'P0001';
    end if;

    if v_variant_id is not null then
      if v_product.is_pack or not exists (
        select 1 from public.product_variants pv
         where pv.id = v_variant_id
           and pv.product_id = v_product_id
           and pv.is_available
      ) then
        raise exception 'Invalid or unavailable product variant' using errcode = '22023';
      end if;
    elsif not coalesce(v_product.is_pack,false) and exists (
      select 1 from public.product_variants pv
       where pv.product_id = v_product_id and pv.is_available
    ) then
      raise exception 'Please choose an available size for an item' using errcode = '22023';
    end if;

    if coalesce(v_product.is_pack,false) then
      select count(*) into v_component_count
        from public.pack_items pi
       where pi.pack_id = v_product_id;
      if v_component_count = 0 then
        raise exception 'This pack is not available' using errcode = 'P0001';
      end if;

      if exists (
        select 1
          from public.pack_items pi
          left join public.products cp on cp.id = pi.product_id
          left join public.product_variants cv on cv.id = pi.variant_id
         where pi.pack_id = v_product_id
           and (
             pi.quantity is null or pi.quantity <= 0
             or cp.id is null or not cp.is_available or coalesce(cp.is_pack,false)
             or (pi.variant_id is not null and
                 (cv.id is null or cv.product_id <> pi.product_id or not cv.is_available))
             or (pi.variant_id is null and exists (
                 select 1 from public.product_variants pv
                  where pv.product_id = pi.product_id and pv.is_available
             ))
           )
      ) then
        raise exception 'An item of this pack is currently unavailable' using errcode = 'P0001';
      end if;
    end if;
  end loop;

  -- Lock variant rows first, then parent product rows. Updating a variant's
  -- stock fires the parent-stock sync trigger, which locks the product row;
  -- this order matches that trigger and avoids variant-edit vs checkout deadlocks.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li where li.variant_id is not null
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
       where pi.variant_id is not null
    )
    select distinct variant_id, product_id
      from raw_demand
     order by variant_id, product_id
  loop
    select is_available into v_variant_available
      from public.product_variants
     where id = r.variant_id and product_id = r.product_id
     for update;
    if not found or not coalesce(v_variant_available,false) then
      raise exception 'Unknown or unavailable stock variant % for product %',
        r.variant_id, r.product_id using errcode = 'P0001';
    end if;
  end loop;

  -- Parent product rows follow in one global ascending product-id order.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
    )
    select distinct product_id from raw_demand order by product_id
  loop
    select * into v_product from public.products where id = r.product_id for update;
    if not found or not v_product.is_available then
      raise exception 'Unknown or unavailable stock product %', r.product_id using errcode = 'P0001';
    end if;
  end loop;

  -- Aggregate duplicate demand across direct lines and every Pack component,
  -- then verify the now-locked stock buckets before creating any order row.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
    )
    select product_id, variant_id, sum(qty)::bigint as qty
      from raw_demand
     group by product_id, variant_id
     order by product_id, coalesce(variant_id,0)
  loop
    if r.qty <= 0 then
      raise exception 'Invalid stock demand' using errcode = '22023';
    end if;
    if r.variant_id is not null then
      select stock into v_stock
        from public.product_variants
       where id = r.variant_id and product_id = r.product_id;
    else
      select stock into v_stock
        from public.products where id = r.product_id;
    end if;
    if v_stock is null or v_stock < r.qty then
      raise exception 'Insufficient stock for product %', r.product_id using errcode = 'P0001';
    end if;
  end loop;

  insert into public.orders (
    order_type, status, table_number, customer_name, customer_phone,
    delivery_address, delivery_lat, delivery_lng, notes, payment_method,
    subtotal, delivery_fee, total, access_token, delivery_otp
  ) values (
    v_order_type::public.order_type, 'pending'::public.order_status,
    case when v_order_type='dine_in' then v_table_number else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'customer_name'),100) else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'customer_phone'),30) else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'delivery_address'),300) else null end,
    nullif(p_order->>'delivery_lat','')::double precision,
    nullif(p_order->>'delivery_lng','')::double precision,
    nullif(pg_catalog.left(coalesce(p_order->>'notes',''),500),''),
    'cash'::public.payment_method,
    coalesce(nullif(p_order->>'subtotal','')::numeric,0),
    coalesce(nullif(p_order->>'delivery_fee','')::numeric,0),
    coalesce(nullif(p_order->>'total','')::numeric,0),
    p_order->>'access_token',
    p_order->>'delivery_otp'
  ) returning * into v_order;

  -- Insert each line inside this same transaction. For Packs, ignore any
  -- caller-provided component JSON and snapshot the current authoritative
  -- pack_items composition directly from the database.
  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_items) with ordinality as x(value, ord)
    order by ord
  loop
    v_product_id := (v_item->>'product_id')::bigint;
    v_quantity := (v_item->>'quantity')::integer;
    v_variant_id := nullif(v_item->>'variant_id','')::bigint;
    select * into v_product from public.products where id = v_product_id;

    v_components := null;
    v_pack_contents := null;
    if coalesce(v_product.is_pack,false) then
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'product_id', cp.id,
          'variant_id', pi.variant_id,
          'quantity', pi.quantity,
          'component_name', pg_catalog.left(cp.name,80),
          'variant_name', case when cv.id is null then null else pg_catalog.left(cv.name,40) end
        ) order by pi.product_id, coalesce(pi.variant_id,0)
      ) into v_components
      from public.pack_items pi
      join public.products cp on cp.id = pi.product_id
      left join public.product_variants cv on cv.id = pi.variant_id
      where pi.pack_id = v_product_id;

      select pg_catalog.left(pg_catalog.string_agg(
        (x->>'quantity') || '× ' || (x->>'component_name') ||
        case when nullif(x->>'variant_name','') is null then '' else ' (' || (x->>'variant_name') || ')' end,
        ', ' order by ord
      ),500)
      into v_pack_contents
      from pg_catalog.jsonb_array_elements(v_components) with ordinality as e(x,ord);
    end if;

    insert into public.order_items (
      order_id, product_id, product_name, unit_price, quantity,
      sauces, supplements, variant_id, variant_name, pack_contents, pack_components
    ) values (
      v_order.id,
      v_product_id,
      pg_catalog.left(v_item->>'product_name',200),
      (v_item->>'unit_price')::numeric(10,2),
      v_quantity,
      coalesce(v_item->'sauces','[]'::jsonb),
      coalesce(v_item->'supplements','[]'::jsonb),
      v_variant_id,
      nullif(pg_catalog.left(v_item->>'variant_name',80),''),
      v_pack_contents,
      v_components
    ) returning * into v_saved_item;

    v_items_result := v_items_result || pg_catalog.jsonb_build_array(pg_catalog.to_jsonb(v_saved_item));
  end loop;

  select * into v_order from public.orders where id = v_order.id;
  return pg_catalog.jsonb_build_object(
    'order', pg_catalog.to_jsonb(v_order),
    'items', v_items_result
  );
end;
$$;

-- Restore every stock bucket under the same global lock order as checkout:
-- variant rows first, then parent product rows. Variant stock sync triggers
-- update the parent product, so this prevents cancel-vs-checkout lock inversion.
create or replace function public.restore_order_stock(
  p_order_id bigint,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $restore_stock$
declare
  r record;
  component record;
  claimed bigint;
  restore_quantity integer;
  affected integer;
  note_text text;
  locked_id bigint;
begin
  update public.orders
     set stock_restored_at = pg_catalog.now()
   where id = p_order_id and stock_restored_at is null
  returning id into claimed;

  if claimed is null then
    return false;
  end if;

  -- Pre-lock all variant stock rows in ascending id order before any parent
  -- product row can be touched by the variant-to-parent stock sync trigger.
  for r in
    with stock_rows as (
      select oi.product_id, oi.variant_id
        from public.order_items oi
       where oi.order_id = p_order_id and oi.product_id is not null
      union all
      select c.product_id, c.variant_id
        from public.order_items oi
        cross join lateral pg_catalog.jsonb_to_recordset(oi.pack_components)
          as c(product_id bigint, variant_id bigint, quantity integer)
       where oi.order_id = p_order_id and oi.pack_components is not null
    )
    select distinct variant_id, product_id
      from stock_rows
     where variant_id is not null
     order by variant_id, product_id
  loop
    select id into locked_id
      from public.product_variants
     where id = r.variant_id and product_id = r.product_id
     for update;
    if not found then
      raise exception 'Could not lock product % variant % while restoring order %',
        r.product_id, r.variant_id, p_order_id;
    end if;
  end loop;

  -- Parent product rows follow in one global ascending product-id order.
  for r in
    with stock_rows as (
      select oi.product_id
        from public.order_items oi
       where oi.order_id = p_order_id and oi.product_id is not null
      union all
      select c.product_id
        from public.order_items oi
        cross join lateral pg_catalog.jsonb_to_recordset(oi.pack_components)
          as c(product_id bigint, variant_id bigint, quantity integer)
       where oi.order_id = p_order_id and oi.pack_components is not null
    )
    select distinct product_id
      from stock_rows
     order by product_id
  loop
    select id into locked_id
      from public.products
     where id = r.product_id
     for update;
    if not found then
      raise exception 'Could not lock product % while restoring order %',
        r.product_id, p_order_id;
    end if;
  end loop;

  note_text := coalesce(p_note, 'Order #' || (1000 + p_order_id) || ' cancelled — stock restored');

  for r in
    select product_id, variant_id, quantity, pack_components
      from public.order_items
     where order_id = p_order_id and product_id is not null
     order by product_id, coalesce(variant_id, 0), id
  loop
    if r.quantity is null or r.quantity <= 0 then
      raise exception 'Invalid order item quantity while restoring order %', p_order_id;
    end if;

    if r.variant_id is not null then
      update public.product_variants
         set stock = stock + r.quantity
       where id = r.variant_id and product_id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % variant % for order %',
          r.product_id, r.variant_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, variant_id, change, reason, notes)
      values (r.product_id, r.variant_id, r.quantity, 'correction', note_text);
    else
      update public.products set stock = stock + r.quantity where id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % for order %', r.product_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, change, reason, notes)
      values (r.product_id, r.quantity, 'correction', note_text);
    end if;

    -- Legacy orders have NULL snapshots: restore only their original SKU.
    if r.pack_components is not null then
      for component in
        select x.product_id, x.variant_id, x.quantity
          from pg_catalog.jsonb_to_recordset(r.pack_components)
            as x(product_id bigint, variant_id bigint, quantity integer)
         order by x.product_id, coalesce(x.variant_id, 0)
      loop
        if component.product_id is null or component.quantity is null
           or component.quantity <= 0 then
          raise exception 'Invalid stored pack component snapshot on order %', p_order_id;
        end if;
        restore_quantity := r.quantity * component.quantity;
        if restore_quantity <= 0 then
          raise exception 'Invalid pack restore quantity on order %', p_order_id;
        end if;

        if component.variant_id is not null then
          update public.product_variants
             set stock = stock + restore_quantity
           where id = component.variant_id and product_id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product % variant %',
              component.product_id, component.variant_id;
          end if;
          insert into public.inventory_logs
            (product_id, variant_id, change, reason, notes)
          values (component.product_id, component.variant_id, restore_quantity,
            'correction', note_text || ' (pack component)');
        else
          update public.products
             set stock = stock + restore_quantity
           where id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product %', component.product_id;
          end if;
          insert into public.inventory_logs
            (product_id, change, reason, notes)
          values (component.product_id, restore_quantity, 'correction',
            note_text || ' (pack component)');
        end if;
      end loop;
    end if;
  end loop;

  return true;
end;
$restore_stock$;

revoke all on function public.create_order_with_items(jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.create_order_with_items(jsonb,jsonb) to service_role;
revoke all on function public.replace_pack_items(bigint,jsonb)
  from public, anon, authenticated;
grant execute on function public.replace_pack_items(bigint,jsonb) to service_role;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211250000_atomic_checkout_stock_reservation.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211260000_delivery_otp_attempt_limits.sql
-- ============================================================================

-- Require a customer delivery OTP and cap guesses in the database, not only
-- in per-instance middleware. The row lock makes attempts global and atomic.
begin;

alter table public.orders
  add column if not exists delivery_otp_attempts integer not null default 0,
  add column if not exists delivery_otp_locked_until timestamptz;

do $otp_constraint$
begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
     where conrelid = 'public.orders'::regclass
       and conname = 'orders_delivery_otp_attempts_nonnegative'
  ) then
    alter table public.orders
      add constraint orders_delivery_otp_attempts_nonnegative
      check (delivery_otp_attempts >= 0);
  end if;
end
$otp_constraint$;

create or replace function public.complete_delivery_with_otp(
  p_order_id bigint,
  p_driver_id uuid,
  p_otp text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $complete_delivery$
declare
  v_order public.orders%rowtype;
  v_now timestamptz := pg_catalog.now();
  v_attempts integer;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found
     or v_order.order_type <> 'delivery'::public.order_type
     or v_order.status <> 'out_for_delivery'::public.order_status
     or v_order.delivery_status <> 'on_the_way'::public.delivery_status
     or v_order.driver_id is distinct from p_driver_id then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'state_changed');
  end if;

  if v_order.delivery_otp_locked_until is not null
     and v_order.delivery_otp_locked_until > v_now then
    return pg_catalog.jsonb_build_object(
      'ok', false,
      'reason', 'locked',
      'retry_after', pg_catalog.ceil(pg_catalog.date_part('epoch', v_order.delivery_otp_locked_until - v_now))::integer
    );
  end if;

  -- Missing or malformed legacy codes fail closed; never treat NULL as success.
  if v_order.delivery_otp is null or v_order.delivery_otp !~ '^[0-9]{4}$' then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'otp_unavailable');
  end if;

  if p_otp is null or p_otp !~ '^[0-9]{4}$' or p_otp <> v_order.delivery_otp then
    v_attempts := coalesce(v_order.delivery_otp_attempts, 0) + 1;
    update public.orders
       set delivery_otp_attempts = v_attempts,
           delivery_otp_locked_until = case
             when v_attempts >= 5 then v_now + interval '15 minutes'
             else null
           end
     where id = p_order_id;

    return pg_catalog.jsonb_build_object(
      'ok', false,
      'reason', case when v_attempts >= 5 then 'locked' else 'invalid_otp' end,
      'attempts_remaining', greatest(0, 5 - v_attempts)
    );
  end if;

  update public.orders
     set status = 'completed'::public.order_status,
         delivery_status = 'delivered'::public.delivery_status,
         delivered_at = v_now,
         delivery_otp_attempts = 0,
         delivery_otp_locked_until = null
   where id = p_order_id
  returning * into v_order;

  return pg_catalog.jsonb_build_object(
    'ok', true,
    'order', pg_catalog.to_jsonb(v_order)
  );
end;
$complete_delivery$;

revoke all on function public.complete_delivery_with_otp(bigint, uuid, text)
  from public, anon, authenticated;
grant execute on function public.complete_delivery_with_otp(bigint, uuid, text)
  to service_role;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211260000_delivery_otp_attempt_limits.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211270000_atomic_inventory_adjustments.sql
-- ============================================================================

-- Atomic manager inventory adjustments. The row update and movement log
-- commit or roll back together; variant rows are locked before their parent
-- product row is touched by the existing stock-sync trigger.
begin;

create or replace function public.adjust_inventory_stock(
  p_product_id bigint,
  p_variant_id bigint,
  p_delta integer,
  p_reason text,
  p_notes text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $adjust_inventory$
declare
  v_current integer;
  v_new integer;
  v_actual integer;
  v_reason public.inventory_reason;
  v_log public.inventory_logs%rowtype;
  v_parent bigint;
begin
  if p_product_id is null or p_product_id <= 0
     or p_delta is null or p_delta = 0
     or p_delta < -100000 or p_delta > 100000 then
    raise exception 'Invalid inventory adjustment' using errcode = '22023';
  end if;

  begin
    v_reason := coalesce(nullif(p_reason, ''), 'correction')::public.inventory_reason;
  exception when invalid_text_representation then
    raise exception 'Invalid inventory movement reason' using errcode = '22023';
  end;

  if p_variant_id is not null then
    select product_id, stock into v_parent, v_current
      from public.product_variants
     where id = p_variant_id
     for update;
    if not found or v_parent <> p_product_id then
      raise exception 'Size not found for this product' using errcode = 'P0002';
    end if;

    v_new := greatest(0, v_current + p_delta);
    if v_new > 1000000 then
      raise exception 'Stock exceeds supported maximum' using errcode = '22023';
    end if;
    v_actual := v_new - v_current;
    if v_actual = 0 then
      raise exception 'Adjustment does not change stock' using errcode = '22023';
    end if;

    update public.product_variants set stock = v_new where id = p_variant_id;
  else
    select stock into v_current
      from public.products
     where id = p_product_id
     for update;
    if not found then
      raise exception 'Product not found' using errcode = 'P0002';
    end if;

    if exists (
      select 1 from public.product_variants where product_id = p_product_id
    ) then
      raise exception 'This product has sizes; adjust a size instead' using errcode = '22023';
    end if;

    v_new := greatest(0, v_current + p_delta);
    if v_new > 1000000 then
      raise exception 'Stock exceeds supported maximum' using errcode = '22023';
    end if;
    v_actual := v_new - v_current;
    if v_actual = 0 then
      raise exception 'Adjustment does not change stock' using errcode = '22023';
    end if;

    update public.products set stock = v_new where id = p_product_id;
  end if;

  insert into public.inventory_logs
    (product_id, variant_id, change, reason, notes, created_by)
  values
    (p_product_id, p_variant_id, v_actual, v_reason,
     nullif(left(coalesce(p_notes, ''), 300), ''), p_actor_id)
  returning * into v_log;

  return pg_catalog.jsonb_build_object(
    'log', pg_catalog.to_jsonb(v_log),
    'stock', v_new,
    'change', v_actual
  );
end;
$adjust_inventory$;

-- Absolute stock edits (product/variant forms) are serialized by the same
-- stock row lock and write their inventory log in the adjustment transaction.
create or replace function public.set_inventory_stock(
  p_product_id bigint,
  p_variant_id bigint,
  p_target_stock integer,
  p_reason text,
  p_notes text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $set_inventory$
declare
  v_current integer;
  v_parent bigint;
begin
  if p_product_id is null or p_product_id <= 0
     or p_target_stock is null or p_target_stock < 0 or p_target_stock > 1000000 then
    raise exception 'Invalid target stock' using errcode = '22023';
  end if;

  if p_variant_id is not null then
    select product_id, stock into v_parent, v_current
      from public.product_variants
     where id = p_variant_id
     for update;
    if not found or v_parent <> p_product_id then
      raise exception 'Size not found for this product' using errcode = 'P0002';
    end if;
  else
    select stock into v_current
      from public.products
     where id = p_product_id
     for update;
    if not found then
      raise exception 'Product not found' using errcode = 'P0002';
    end if;
    if exists (
      select 1 from public.product_variants where product_id = p_product_id
    ) then
      raise exception 'This product has sizes; adjust a size instead' using errcode = '22023';
    end if;
  end if;

  if v_current = p_target_stock then
    return pg_catalog.jsonb_build_object('stock', v_current, 'change', 0, 'log', null);
  end if;

  return public.adjust_inventory_stock(
    p_product_id,
    p_variant_id,
    p_target_stock - v_current,
    coalesce(nullif(p_reason, ''), 'correction'),
    p_notes,
    p_actor_id
  );
end;
$set_inventory$;

revoke all on function public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)
  from public, anon, authenticated;
grant execute on function public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)
  to service_role;

revoke all on function public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)
  from public, anon, authenticated;
grant execute on function public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)
  to service_role;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211270000_atomic_inventory_adjustments.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211280000_atomic_staff_role_changes.sql
-- ============================================================================

-- Serialize role changes so concurrent administrators cannot demote one
-- another based on stale administrator counts or stale actor roles.
begin;

create or replace function public.set_staff_role(
  p_actor_id uuid,
  p_target_id uuid,
  p_new_role text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $set_staff_role$
declare
  v_actor_role public.user_role;
  v_target public.profiles%rowtype;
  v_admin_count bigint;
  v_new_role public.user_role;
begin
  if p_actor_id is null or p_target_id is null or p_actor_id = p_target_id or p_new_role is null then
    raise exception 'Invalid actor or target' using errcode = '22023';
  end if;

  begin
    v_new_role := p_new_role::public.user_role;
  exception when invalid_text_representation then
    raise exception 'Invalid staff role' using errcode = '22023';
  end;

  if v_new_role not in ('admin','cashier','kitchen','delivery_driver','pending') then
    raise exception 'Role is not assignable' using errcode = '22023';
  end if;

  -- All role changes take this same transaction-scoped lock. The actor role
  -- is re-read only after waiting, so a concurrent demotion invalidates a
  -- second in-flight request from that now-demoted administrator.
  perform pg_catalog.pg_advisory_xact_lock(72100321::bigint);

  select role into v_actor_role
    from public.profiles
   where id = p_actor_id
   for update;
  if not found or v_actor_role <> 'admin'::public.user_role then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  select * into v_target
    from public.profiles
   where id = p_target_id
   for update;
  if not found then
    raise exception 'Target profile not found' using errcode = 'P0002';
  end if;

  if v_target.role = 'admin'::public.user_role
     and v_new_role <> 'admin'::public.user_role then
    select count(*) into v_admin_count
      from public.profiles
     where role = 'admin'::public.user_role;
    if v_admin_count <= 1 then
      raise exception 'Cannot demote the last admin' using errcode = 'P0001';
    end if;
  end if;

  update public.profiles
     set role = v_new_role
   where id = p_target_id
  returning * into v_target;

  return pg_catalog.jsonb_build_object(
    'id', v_target.id,
    'email', v_target.email,
    'full_name', v_target.full_name,
    'role', v_target.role,
    'created_at', v_target.created_at
  );
end;
$set_staff_role$;

revoke all on function public.set_staff_role(uuid,uuid,text)
  from public, anon, authenticated;
grant execute on function public.set_staff_role(uuid,uuid,text)
  to service_role;

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211280000_atomic_staff_role_changes.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261211290000_dine_in_table_lifecycle.sql
-- ============================================================================

-- Keep dine-in table occupancy synchronized with order lifecycle in PostgreSQL.
-- The deferred trigger runs after stock locks/reservations in the checkout transaction,
-- so checkout and cancellation use a consistent stock -> table lock order.
begin;

do $preflight$
begin
  if exists (
    select 1 from public.orders
     where order_type='dine_in'
       and status in ('pending','confirmed','preparing','ready','out_for_delivery')
     group by table_number having count(*) > 1
  ) then
    raise exception 'Cannot enforce one active dine-in order per table: duplicate active orders exist';
  end if;
end
$preflight$;

create unique index if not exists orders_one_active_dine_in_per_table
  on public.orders(table_number)
  where order_type='dine_in'
    and table_number is not null
    and status in ('pending','confirmed','preparing','ready','out_for_delivery');

create or replace function public.guard_table_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.orders o
     where o.order_type='dine_in'
       and o.table_number=old.table_number
       and o.status in ('pending','confirmed','preparing','ready','out_for_delivery')
  ) then
    if tg_op='DELETE'
       or new.table_number is distinct from old.table_number
       or (new.status is distinct from old.status and new.status <> 'occupied') then
      raise exception 'Table has an active dine-in order' using errcode='P0001';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists guard_table_mutation on public.tables;
create trigger guard_table_mutation
before update or delete on public.tables
for each row execute function public.guard_table_mutation();

create or replace function public.sync_dine_in_table_state()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_table_number integer;
  v_table_status public.table_status;
  v_active_count integer;
  v_numbers integer[];
begin
  if tg_op='INSERT' then
    if new.order_type <> 'dine_in' or new.table_number is null then return null; end if;
    v_numbers := array[new.table_number];
  elsif tg_op='DELETE' then
    if old.order_type <> 'dine_in' or old.table_number is null then return null; end if;
    v_numbers := array[old.table_number];
  else
    v_numbers := array[]::integer[];
    if old.order_type='dine_in' and old.table_number is not null then
      v_numbers := array_append(v_numbers, old.table_number);
    end if;
    if new.order_type='dine_in' and new.table_number is not null
       and not (new.table_number = any(v_numbers)) then
      v_numbers := array_append(v_numbers, new.table_number);
    end if;
    if coalesce(array_length(v_numbers,1),0)=0 then return null; end if;
  end if;

  foreach v_table_number in array v_numbers loop
    select status into v_table_status
      from public.tables where table_number=v_table_number
      for update;
    if not found then
      if tg_op='INSERT' or exists (
        select 1 from public.orders o where o.order_type='dine_in'
          and o.table_number=v_table_number
          and o.status in ('pending','confirmed','preparing','ready','out_for_delivery')
      ) then
        raise exception 'Dine-in table % does not exist', v_table_number using errcode='P0001';
      end if;
      continue;
    end if;

    select count(*) into v_active_count
      from public.orders o
     where o.order_type='dine_in'
       and o.table_number=v_table_number
       and o.status in ('pending','confirmed','preparing','ready','out_for_delivery');

    if v_active_count > 1 then
      raise exception 'Table % already has an active order', v_table_number using errcode='23505';
    end if;

    if tg_op='INSERT' and v_table_status <> 'available' then
      raise exception 'Table % is not available', v_table_number using errcode='P0001';
    end if;

    if v_active_count=1 then
      if v_table_status not in ('available','occupied') then
        raise exception 'Table % is reserved or unavailable', v_table_number using errcode='P0001';
      end if;
      update public.tables set status='occupied' where table_number=v_table_number;
    elsif v_table_status='occupied' then
      update public.tables set status='available' where table_number=v_table_number;
    end if;
  end loop;
  return null;
end;
$$;

drop trigger if exists sync_dine_in_table_state on public.orders;
create constraint trigger sync_dine_in_table_state
after insert or update or delete on public.orders
deferrable initially deferred
for each row execute function public.sync_dine_in_table_state();

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261211290000_dine_in_table_lifecycle.sql
-- ============================================================================

-- ============================================================================
-- BEGIN SOURCE supabase/migrations/20261212010000_harden_table_occupancy_trigger.sql
-- ============================================================================

-- The deferred table lifecycle trigger is now the single source of truth.
-- Remove the legacy immediate trigger: it marks a table occupied before the
-- deferred trigger validates that the table was available, and it can race
-- with concurrent cancellation/new checkout operations.
begin;

drop trigger if exists trg_orders_occupancy on public.orders;
drop function if exists public.sync_table_occupancy();

commit;

-- ============================================================================
-- END SOURCE supabase/migrations/20261212010000_harden_table_occupancy_trigger.sql
-- ============================================================================

