-- Disposable PostgreSQL regression test for reject_overselling_stock.
-- Run only in CI against an empty PostgreSQL database.
\set ON_ERROR_STOP on

do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;

create type public.inventory_reason as enum ('sale','correction');
create table public.products (id bigint primary key, stock integer not null check (stock >= 0));
create table public.product_variants (
  id bigint primary key, product_id bigint not null references public.products(id),
  stock integer not null check (stock >= 0)
);
create table public.inventory_logs (
  id bigint generated always as identity primary key,
  product_id bigint not null references public.products(id),
  variant_id bigint,
  change integer not null,
  reason public.inventory_reason not null,
  notes text
);
create table public.order_items (
  id bigint generated always as identity primary key,
  order_id bigint not null,
  product_id bigint,
  variant_id bigint,
  quantity integer not null
);

\ir ../supabase/migrations/20261211220000_reject_overselling_stock.sql

create trigger trg_order_items_stock
after insert on public.order_items
for each row execute function public.decrement_product_stock();

insert into public.products(id,stock) values (1,5),(2,0),(3,20);
insert into public.product_variants(id,product_id,stock) values (10,3,2);

-- Ordinary product sale decrements stock and writes exactly one sale log.
insert into public.order_items(order_id,product_id,quantity) values (100,1,2);
do $$ begin
  if (select stock from public.products where id=1) <> 3 then raise exception 'product stock decrement failed'; end if;
  if (select count(*) from public.inventory_logs where product_id=1 and change=-2 and reason='sale') <> 1 then raise exception 'product sale log missing'; end if;
end $$;

-- Variant sale decrements the variant, not the parent product bucket.
insert into public.order_items(order_id,product_id,variant_id,quantity) values (101,3,10,1);
do $$ begin
  if (select stock from public.product_variants where id=10) <> 1 then raise exception 'variant stock decrement failed'; end if;
  if (select stock from public.products where id=3) <> 20 then raise exception 'variant sale changed parent stock directly'; end if;
end $$;

-- A failed line must reject the statement and leave stock and logs untouched.
do $$ begin
  begin
    insert into public.order_items(order_id,product_id,quantity) values (102,2,1);
    raise exception 'expected insufficient stock error';
  exception when sqlstate 'P0001' then
    null;
  end;
  if (select stock from public.products where id=2) <> 0 then raise exception 'oversell changed product stock'; end if;
  if exists (select 1 from public.inventory_logs where product_id=2) then raise exception 'failed sale wrote inventory log'; end if;
end $$;

-- Multi-row INSERT is atomic: the first valid row must roll back if a later
-- row fails for insufficient stock.
do $$ begin
  begin
    insert into public.order_items(order_id,product_id,quantity)
    values (103,1,1),(103,2,1);
    raise exception 'expected multi-row insufficient stock error';
  exception when sqlstate 'P0001' then
    null;
  end;
  if (select stock from public.products where id=1) <> 3 then raise exception 'multi-row rollback did not restore earlier stock change'; end if;
  if exists (select 1 from public.order_items where order_id=103) then raise exception 'multi-row rollback left order item rows'; end if;
  if (select count(*) from public.inventory_logs where product_id=1 and change=-1 and reason='sale') <> 0 then raise exception 'multi-row rollback left inventory log'; end if;
end $$;

-- Invalid quantities are rejected.
do $$ begin
  begin
    insert into public.order_items(order_id,product_id,quantity) values (104,1,0);
    raise exception 'expected invalid quantity error';
  exception when check_violation then
    null;
  end;
end $$;

select 'stock regression tests passed' as result;
