-- Disposable PostgreSQL regression test for Pack component stock snapshots.
\set ON_ERROR_STOP on

do $body$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $body$;

create type public.inventory_reason as enum ('sale','correction');
create table public.products (
  id bigint primary key,
  stock integer not null check (stock >= 0)
);
create table public.product_variants (
  id bigint primary key,
  product_id bigint not null references public.products(id),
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
create table public.orders (
  id bigint primary key,
  stock_restored_at timestamptz
);
create table public.order_items (
  id bigint generated always as identity primary key,
  order_id bigint not null references public.orders(id),
  product_id bigint,
  variant_id bigint,
  quantity integer not null,
  pack_components jsonb
);

\ir ../migrations/20261211230000_pack_component_stock_snapshots.sql

create trigger trg_order_items_stock
after insert on public.order_items
for each row execute function public.decrement_product_stock();

insert into public.products(id,stock) values
  (79,5), -- Pack SKU
  (20,10), -- ordinary component
  (67,10), -- second ordinary component
  (76,10); -- variant-backed component
insert into public.product_variants(id,product_id,stock) values (23,76,10);
insert into public.orders(id) values (1),(2),(3);

-- One pack order line consumes the pack SKU and every snapshotted component.
insert into public.order_items(order_id,product_id,quantity,pack_components)
values (
  1,79,2,
  '[
    {"product_id":20,"variant_id":null,"quantity":1,"component_name":"Burger"},
    {"product_id":67,"variant_id":null,"quantity":2,"component_name":"Fries"},
    {"product_id":76,"variant_id":23,"quantity":1,"component_name":"Drink","variant_name":"1.5L"}
  ]'::jsonb
);

do $$
begin
  if (select stock from public.products where id=79) <> 3 then raise exception 'pack SKU was not decremented'; end if;
  if (select stock from public.products where id=20) <> 8 then raise exception 'ordinary component was not decremented'; end if;
  if (select stock from public.products where id=67) <> 6 then raise exception 'component quantity multiplier was not applied'; end if;
  if (select stock from public.product_variants where id=23) <> 8 then raise exception 'variant component was not decremented'; end if;
  if (select count(*) from public.inventory_logs where reason='sale') <> 4 then raise exception 'expected four sale logs'; end if;
end $$;

-- A saved snapshot cannot be edited after checkout.
do $$
begin
  begin
    update public.order_items
       set pack_components='[]'::jsonb
     where order_id=1;
    raise exception 'expected immutable snapshot rejection';
  exception when check_violation then
    null;
  end;
end $$;

-- Restore uses the stored snapshot and is idempotent.
do $$
declare restored boolean;
begin
  restored := public.restore_order_stock(1,'pack test restore');
  if not restored then raise exception 'first restore should claim the order'; end if;
  if public.restore_order_stock(1,'duplicate restore') then raise exception 'second restore must be a no-op'; end if;
  if (select stock from public.products where id=79) <> 5 then raise exception 'pack SKU not restored'; end if;
  if (select stock from public.products where id=20) <> 10 then raise exception 'ordinary component not restored'; end if;
  if (select stock from public.products where id=67) <> 10 then raise exception 'component quantity not restored'; end if;
  if (select stock from public.product_variants where id=23) <> 10 then raise exception 'variant component not restored'; end if;
  if (select count(*) from public.inventory_logs where reason='correction') <> 4 then raise exception 'duplicate or missing restoration logs'; end if;
end $$;

-- If any component lacks stock, the entire multi-bucket trigger statement rolls back.
do $$
begin
  begin
    insert into public.order_items(order_id,product_id,quantity,pack_components)
    values (2,79,1,'[
      {"product_id":20,"variant_id":null,"quantity":1},
      {"product_id":67,"variant_id":null,"quantity":99}
    ]'::jsonb);
    raise exception 'expected insufficient component stock rejection';
  exception when sqlstate 'P0001' then
    null;
  end;
  if (select stock from public.products where id=79) <> 5 then raise exception 'failed pack sale changed pack SKU'; end if;
  if (select stock from public.products where id=20) <> 10 then raise exception 'failed pack sale changed earlier component'; end if;
  if exists (select 1 from public.order_items where order_id=2) then raise exception 'failed pack sale left order item'; end if;
  if (select count(*) from public.inventory_logs where reason='sale') <> 4 then raise exception 'failed pack sale left sale logs'; end if;
end $$;

-- Historical rows without a component snapshot restore only the original SKU.
insert into public.order_items(order_id,product_id,quantity,pack_components)
values (3,79,1,null);
do $$
begin
  if (select stock from public.products where id=79) <> 4 then raise exception 'legacy SKU decrement failed'; end if;
  if not public.restore_order_stock(3,'legacy restore') then raise exception 'legacy restore failed'; end if;
  if (select stock from public.products where id=79) <> 5 then raise exception 'legacy SKU not restored'; end if;
  if (select stock from public.products where id=20) <> 10 then raise exception 'legacy order incorrectly restored components'; end if;
end $$;

select 'pack component stock snapshot tests passed' as result;
