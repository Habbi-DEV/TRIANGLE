\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role; end if;
end
$roles$;

create type public.inventory_reason as enum ('initial','restock','sale','waste','correction');
create table public.products (
  id bigint primary key,
  stock integer not null default 0
);
create table public.product_variants (
  id bigint primary key,
  product_id bigint not null references public.products(id),
  stock integer not null default 0
);
create table public.inventory_logs (
  id bigint generated always as identity primary key,
  product_id bigint not null references public.products(id),
  variant_id bigint,
  change integer not null,
  reason public.inventory_reason not null default 'correction',
  notes text,
  created_by uuid,
  created_at timestamptz not null default now()
);

create function public.test_sync_parent_stock()
returns trigger language plpgsql as $$
begin
  update public.products
     set stock = (select coalesce(sum(stock),0) from public.product_variants where product_id=new.product_id)
   where id=new.product_id;
  return new;
end
$$;
create trigger test_variant_stock_sync
after update of stock on public.product_variants
for each row execute function public.test_sync_parent_stock();

\ir ../migrations/20261211270000_atomic_inventory_adjustments.sql

insert into public.products(id,stock) values (1,10),(2,5),(3,10);
insert into public.product_variants(id,product_id,stock) values (21,2,5);

do $inventory$
declare
  result jsonb;
  actor uuid := '00000000-0000-0000-0000-000000000001';
begin
  result := public.adjust_inventory_stock(1,null,3,'restock','restock',actor);
  if (result->>'stock')::integer <> 13 or (result->>'change')::integer <> 3 then
    raise exception 'Product stock restock failed: %', result;
  end if;

  result := public.adjust_inventory_stock(1,null,-20,'waste','remove remaining',actor);
  if (result->>'stock')::integer <> 0 or (result->>'change')::integer <> -13 then
    raise exception 'Clamped product adjustment must log actual stock change: %', result;
  end if;

  result := public.adjust_inventory_stock(2,21,4,'correction','variant add',actor);
  if (result->>'stock')::integer <> 9 or (select stock from public.products where id=2) <> 9 then
    raise exception 'Variant adjustment or parent stock sync failed: %', result;
  end if;

  result := public.adjust_inventory_stock(2,21,-50,'waste','variant remove',actor);
  if (result->>'stock')::integer <> 0 or (result->>'change')::integer <> -9
     or (select stock from public.products where id=2) <> 0 then
    raise exception 'Variant clamp or parent stock sync failed: %', result;
  end if;

  begin
    perform public.adjust_inventory_stock(2,null,1,'restock',null,actor);
    raise exception 'Expected product with variants to reject direct stock adjustment';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.adjust_inventory_stock(1,21,1,'restock',null,actor);
    raise exception 'Expected mismatched variant/product pair to fail';
  exception when sqlstate 'P0002' then null;
  end;

  if (select count(*) from public.inventory_logs where product_id=1) <> 2
     or (select count(*) from public.inventory_logs where product_id=2) <> 2 then
    raise exception 'Expected exactly one log for each successful adjustment';
  end if;
  if exists (select 1 from public.inventory_logs where created_by is distinct from actor) then
    raise exception 'Inventory logs must retain the authenticated actor';
  end if;
end
$inventory$;

-- Absolute product-form edits are serialized and logged as actual changes.
do $absolute$
declare
  result jsonb;
  before_count integer;
  actor uuid := '00000000-0000-0000-0000-000000000001';
begin
  result := public.set_inventory_stock(1,null,7,'correction','absolute edit',actor);
  if (result->>'stock')::integer <> 7 or (result->>'change')::integer <> 7 then
    raise exception 'Absolute product stock edit failed: %', result;
  end if;

  select count(*) into before_count from public.inventory_logs where product_id=1;
  result := public.set_inventory_stock(1,null,7,'correction','no-op edit',actor);
  if (result->>'change')::integer <> 0 or result->'log' <> 'null'::jsonb then
    raise exception 'Setting stock to its existing value should be a no-op: %', result;
  end if;
  if (select count(*) from public.inventory_logs where product_id=1) <> before_count then
    raise exception 'No-op absolute edit must not create an inventory log';
  end if;

  result := public.set_inventory_stock(2,21,6,'correction','absolute variant edit',actor);
  if (result->>'stock')::integer <> 6 or (select stock from public.products where id=2) <> 6 then
    raise exception 'Absolute variant stock edit or parent sync failed: %', result;
  end if;

  begin
    perform public.set_inventory_stock(2,null,4,'correction',null,actor);
    raise exception 'Absolute parent stock edit must reject products with variants';
  exception when sqlstate '22023' then null;
  end;
end
$absolute$;

-- A failed log insert must roll back the preceding stock update in the same RPC.
create function public.test_reject_inventory_log()
returns trigger language plpgsql as $$
begin
  if new.product_id=3 then raise exception 'injected inventory log failure'; end if;
  return new;
end
$$;
create trigger test_reject_inventory_log
before insert on public.inventory_logs
for each row execute function public.test_reject_inventory_log();

do $rollback$
begin
  begin
    perform public.adjust_inventory_stock(3,null,5,'restock','must roll back',null);
    raise exception 'Expected injected inventory log failure';
  exception when others then
    if sqlerrm <> 'injected inventory log failure' then raise; end if;
  end;
  if (select stock from public.products where id=3) <> 10 then
    raise exception 'Stock update survived failed inventory log insert';
  end if;
  if exists (select 1 from public.inventory_logs where product_id=3) then
    raise exception 'Failed inventory adjustment left a log row';
  end if;
end
$rollback$;

do $acl$
begin
  if has_function_privilege('anon','public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'anon must not execute inventory adjustment RPC';
  end if;
  if has_function_privilege('authenticated','public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'authenticated must not execute inventory adjustment RPC';
  end if;
  if not has_function_privilege('service_role','public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'service_role must execute inventory adjustment RPC';
  end if;
  if has_function_privilege('anon','public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'anon must not execute absolute inventory stock RPC';
  end if;
  if has_function_privilege('authenticated','public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'authenticated must not execute absolute inventory stock RPC';
  end if;
  if not has_function_privilege('service_role','public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)','EXECUTE') then
    raise exception 'service_role must execute absolute inventory stock RPC';
  end if;
end
$acl$;

select 'atomic inventory adjustment regression tests passed' as result;
