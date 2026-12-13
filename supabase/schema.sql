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
