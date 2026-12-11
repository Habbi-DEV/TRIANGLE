-- Disposable PostgreSQL integration tests for atomic checkout + stock reservation.
\set ON_ERROR_STOP on

do $roles$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if;
end $roles$;

create type public.inventory_reason as enum ('sale','correction');
create type public.order_type as enum ('dine_in','takeaway','delivery');
create type public.order_status as enum ('pending','confirmed','preparing','ready','out_for_delivery','completed','cancelled');
create type public.payment_method as enum ('cash','card','mobile');
create table public.products (
  id bigint primary key,
  name text not null,
  is_available boolean not null default true,
  is_pack boolean not null default false,
  stock integer not null check (stock >= 0)
);
create table public.product_variants (
  id bigint primary key,
  product_id bigint not null references public.products(id),
  name text not null,
  is_available boolean not null default true,
  stock integer not null check (stock >= 0)
);
create table public.pack_items (
  pack_id bigint not null references public.products(id) on delete cascade,
  product_id bigint not null references public.products(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  variant_id bigint references public.product_variants(id) on delete restrict
);
create table public.inventory_logs (
  id bigint generated always as identity primary key,
  product_id bigint not null references public.products(id),
  variant_id bigint,
  change integer not null,
  reason public.inventory_reason not null,
  notes text
);
create table public.orders (
  id bigint generated always as identity primary key,
  order_type public.order_type not null,
  status public.order_status not null default 'pending',
  table_number integer,
  customer_name text,
  customer_phone text,
  delivery_address text,
  delivery_lat double precision,
  delivery_lng double precision,
  notes text,
  payment_method public.payment_method not null default 'cash',
  subtotal numeric(10,2) not null default 0,
  delivery_fee numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  access_token text,
  delivery_otp text,
  delivery_status text,
  driver_id uuid,
  created_at timestamptz not null default now(),
  cancel_reason text,
  cancelled_by text,
  stock_restored_at timestamptz
);
create table public.order_items (
  id bigint generated always as identity primary key,
  order_id bigint not null references public.orders(id) on delete cascade,
  product_id bigint references public.products(id),
  product_name text not null,
  unit_price numeric(10,2) not null,
  quantity integer not null check (quantity > 0),
  sauces jsonb not null default '[]'::jsonb,
  supplements jsonb not null default '[]'::jsonb,
  variant_id bigint,
  variant_name text,
  pack_contents text,
  pack_components jsonb
);

create function public.sync_parent_stock() returns trigger
language plpgsql as $$
begin
  update public.products p
     set stock = (select coalesce(sum(v.stock),0) from public.product_variants v
                   where v.product_id = new.product_id)
   where p.id = new.product_id;
  return null;
end $$;
create trigger sync_parent_stock after update of stock on public.product_variants
for each row execute function public.sync_parent_stock();

\ir ../migrations/20261211220000_reject_overselling_stock.sql
\ir ../migrations/20261211230000_pack_component_stock_snapshots.sql
\ir ../migrations/20261211240000_atomic_cancel_delete_stock_restore.sql
\ir ../migrations/20261211250000_atomic_checkout_stock_reservation.sql

create trigger trg_order_items_stock
after insert on public.order_items
for each row execute function public.decrement_product_stock();

insert into public.products(id,name,is_pack,stock) values
  (1,'Single Burger',false,10),
  (2,'Student Pack',true,5),
  (3,'Burger Component',false,20),
  (4,'Fries Component',false,30),
  (5,'Drink Component',false,10);
insert into public.product_variants(id,product_id,name,stock)
values (55,5,'Bottle 1.5L',10);
insert into public.pack_items(pack_id,product_id,quantity,variant_id) values
  (2,3,1,null),
  (2,4,2,null),
  (2,5,1,55);

-- A single checkout combines direct product demand and Pack component demand.
-- The caller's fake pack snapshot is ignored; the RPC snapshots pack_items.
do $checkout$
declare result jsonb; order_id bigint; item jsonb;
begin
  result := public.create_order_with_items(
    '{"order_type":"takeaway","subtotal":40,"delivery_fee":0,"total":40,"access_token":"checkout-token-00000001","delivery_otp":"1234"}'::jsonb,
    '[
      {"product_id":3,"product_name":"Burger Component","unit_price":10,"quantity":2,"sauces":[],"supplements":[],"variant_id":null},
      {"product_id":2,"product_name":"Student Pack","unit_price":10,"quantity":2,"sauces":[],"supplements":[],"variant_id":null,"pack_components":[{"product_id":999,"quantity":99}]}
    ]'::jsonb
  );
  order_id := (result->'order'->>'id')::bigint;
  if order_id is null then raise exception 'checkout did not return order id'; end if;
  if jsonb_array_length(result->'items') <> 2 then raise exception 'checkout did not return both items'; end if;
  select value into item from jsonb_array_elements(result->'items')
   where value->>'product_id'='2';
  if item->>'pack_contents' not like '%Burger Component%' then
    raise exception 'Pack contents were not generated from authoritative pack_items';
  end if;
  if item->'pack_components' @> '[{"product_id":999}]'::jsonb then
    raise exception 'caller-supplied Pack snapshot was trusted';
  end if;
  if (select stock from public.products where id=2) <> 3 then raise exception 'Pack SKU demand incorrect'; end if;
  if (select stock from public.products where id=3) <> 16 then raise exception 'direct + Pack component demand was not aggregated'; end if;
  if (select stock from public.products where id=4) <> 26 then raise exception 'Pack component multiplier incorrect'; end if;
  if (select stock from public.product_variants where id=55) <> 8 then raise exception 'variant component demand incorrect'; end if;
  if (select count(*) from public.inventory_logs where reason='sale') <> 5 then
    raise exception 'expected five stock movement logs';
  end if;
end $checkout$;

-- A later line that cannot be fulfilled must leave no order, item, stock change,
-- or inventory log from any earlier line in the same checkout.
do $rollback$
declare before_orders bigint; before_logs bigint; result jsonb;
begin
  select count(*) into before_orders from public.orders;
  select count(*) into before_logs from public.inventory_logs;
  begin
    result := public.create_order_with_items(
      '{"order_type":"takeaway","subtotal":15,"delivery_fee":0,"total":15,"access_token":"checkout-token-00000002","delivery_otp":"1235"}'::jsonb,
      '[
        {"product_id":1,"product_name":"Single Burger","unit_price":5,"quantity":1,"sauces":[],"supplements":[],"variant_id":null},
        {"product_id":4,"product_name":"Fries Component","unit_price":10,"quantity":20,"sauces":[],"supplements":[],"variant_id":null},
        {"product_id":4,"product_name":"Fries Component","unit_price":10,"quantity":20,"sauces":[],"supplements":[],"variant_id":null}
      ]'::jsonb
    );
    raise exception 'expected insufficient stock';
  exception when sqlstate 'P0001' then
    if sqlerrm = 'expected insufficient stock' then raise; end if;
  end;
  if (select count(*) from public.orders) <> before_orders then raise exception 'failed checkout left an order row'; end if;
  if (select count(*) from public.order_items) <> 2 then raise exception 'failed checkout left item rows'; end if;
  if (select count(*) from public.inventory_logs) <> before_logs then raise exception 'failed checkout left inventory logs'; end if;
  if (select stock from public.products where id=1) <> 10 then raise exception 'failed checkout changed earlier line stock'; end if;
end $rollback$;

-- Direct variant checkout must decrement the variant bucket.
do $variant$
declare result jsonb;
begin
  result := public.create_order_with_items(
    '{"order_type":"takeaway","subtotal":7,"delivery_fee":0,"total":7,"access_token":"checkout-token-00000003","delivery_otp":"1236"}'::jsonb,
    '[{"product_id":5,"product_name":"Drink Component","unit_price":7,"quantity":1,"variant_id":55,"variant_name":"Bottle 1.5L","sauces":[],"supplements":[]}]'::jsonb
  );
  if (select stock from public.product_variants where id=55) <> 7 then raise exception 'direct variant stock was not decremented'; end if;
  if (select stock from public.products where id=5) <> 7 then raise exception 'variant parent stock sync failed'; end if;
end $variant$;

-- Invalid variants and malformed payloads fail closed.
do $invalid$
begin
  begin
    perform public.create_order_with_items(
      '{"order_type":"takeaway","access_token":"checkout-token-00000004","delivery_otp":"1237"}'::jsonb,
      '[{"product_id":3,"product_name":"Burger","unit_price":1,"quantity":1,"variant_id":55}]'::jsonb
    );
    raise exception 'expected variant ownership rejection';
  exception when sqlstate '22023' then null;
  end;
end $invalid$;

-- Editing the live Pack later cannot rewrite an existing order snapshot.
do $snapshot$
declare old_snapshot jsonb;
begin
  select pack_components into old_snapshot from public.order_items where product_id=2;
  perform public.replace_pack_items(2, '[
    {"product_id":3,"variant_id":null,"quantity":2},
    {"product_id":4,"variant_id":null,"quantity":1},
    {"product_id":5,"variant_id":55,"quantity":1}
  ]'::jsonb);
  if (select pack_components from public.order_items where product_id=2) <> old_snapshot then
    raise exception 'editing live Pack changed the historical order snapshot';
  end if;
  if (select quantity from public.pack_items where pack_id=2 and product_id=3) <> 2 then
    raise exception 'Pack contents replacement failed';
  end if;
end $snapshot$;

-- Direct edits to the stored order snapshot are rejected.
do $immutable$
begin
  begin
    update public.order_items set pack_components='[]'::jsonb
     where product_id=2;
    raise exception 'expected immutable snapshot rejection';
  exception when check_violation then null;
  end;
end $immutable$;

do $acl$
begin
  if has_function_privilege('anon','public.create_order_with_items(jsonb,jsonb)','EXECUTE') then
    raise exception 'anon must not execute checkout RPC';
  end if;
  if has_function_privilege('authenticated','public.create_order_with_items(jsonb,jsonb)','EXECUTE') then
    raise exception 'authenticated must not execute checkout RPC';
  end if;
  if not has_function_privilege('service_role','public.create_order_with_items(jsonb,jsonb)','EXECUTE') then
    raise exception 'service_role must execute checkout RPC';
  end if;
  if has_function_privilege('anon','public.replace_pack_items(bigint,jsonb)','EXECUTE')
     or has_function_privilege('authenticated','public.replace_pack_items(bigint,jsonb)','EXECUTE') then
    raise exception 'browser roles must not execute Pack replacement RPC';
  end if;
end $acl$;

-- Restore a checkout's exact historical Pack snapshot using the same
-- variant-before-product lock order, then prove the restore remains idempotent.
do $restore_lock_order$
declare
  v_order_id bigint;
begin
  select id into v_order_id
    from public.orders
   where access_token = 'checkout-token-00000001';
  if v_order_id is null then
    raise exception 'Could not find the Pack checkout to restore';
  end if;

  if not public.restore_order_stock(v_order_id, 'checkout regression restore') then
    raise exception 'First stock restore should claim the order';
  end if;

  if (select stock from public.products where id=2) <> 5 then
    raise exception 'Pack SKU stock was not restored';
  end if;
  if (select stock from public.products where id=3) <> 20 then
    raise exception 'Pack component/direct product stock was not restored';
  end if;
  if (select stock from public.products where id=4) <> 30 then
    raise exception 'Pack component stock was not restored';
  end if;
  if (select stock from public.product_variants where id=55) <> 9 then
    raise exception 'Pack component variant snapshot was not restored exactly';
  end if;

  if public.restore_order_stock(v_order_id, 'duplicate restore attempt') then
    raise exception 'Second stock restore must be idempotent';
  end if;
  if (select stock from public.product_variants where id=55) <> 9 then
    raise exception 'Duplicate restore changed variant stock';
  end if;
end
$restore_lock_order$;

select 'atomic checkout regression tests passed' as result;
