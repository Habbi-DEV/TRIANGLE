-- Disposable PostgreSQL integration tests for atomic cancellation/deletion + stock restoration.
\set ON_ERROR_STOP on

do $roles$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if;
end $roles$;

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
create table public.orders (
  id bigint primary key,
  status text not null,
  order_type text not null default 'takeaway',
  delivery_status text,
  driver_id uuid,
  access_token uuid,
  created_at timestamptz not null default now(),
  cancel_reason text,
  cancelled_by text,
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
\ir ../migrations/20261211240000_atomic_cancel_delete_stock_restore.sql

create trigger trg_order_items_stock
after insert on public.order_items
for each row execute function public.decrement_product_stock();

insert into public.products(id,stock) values (1,100);
insert into public.orders(id,status,access_token) values
 (1,'pending','11111111-1111-4111-8111-111111111111'),
 (2,'pending','22222222-2222-4222-8222-222222222222'),
 (3,'pending','33333333-3333-4333-8333-333333333333'),
 (4,'preparing',null),
 (6,'pending',null),
 (7,'completed',null),
 (8,'pending',null);
insert into public.orders(id,status,order_type,delivery_status,driver_id)
values (5,'out_for_delivery','delivery','picked_up','11111111-1111-4111-8111-111111111111');

-- Customer cancellation: token/window checked in SQL; state + stock restore commit together.
insert into public.order_items(order_id,product_id,quantity) values (1,1,2);
do $test$
declare result jsonb;
begin
  result := public.cancel_order_by_customer(1,'11111111-1111-4111-8111-111111111111','Customer changed mind');
  if result->>'status' <> 'cancelled' then raise exception 'customer order status not cancelled'; end if;
  if (select stock from public.products where id=1) <> 100 then raise exception 'customer stock not restored'; end if;
  if (select stock_restored_at from public.orders where id=1) is null then raise exception 'customer restore claim missing'; end if;
end $test$;

-- Wrong customer token is rejected without changing order state or stock.
do $test$
begin
  begin
    perform public.cancel_order_by_customer(2,'99999999-9999-4999-8999-999999999999','test');
    raise exception 'expected customer token rejection';
  exception when insufficient_privilege then null;
  end;
  if (select status from public.orders where id=2) <> 'pending' then raise exception 'wrong token changed order state'; end if;
end $test$;

-- Expired customer window is rejected.
update public.orders set created_at=now()-interval '6 minutes' where id=3;
do $test$
begin
  begin
    perform public.cancel_order_by_customer(3,'33333333-3333-4333-8333-333333333333','test');
    raise exception 'expected expired window rejection';
  exception when sqlstate 'P0001' then null;
  end;
  if (select status from public.orders where id=3) <> 'pending' then raise exception 'expired order changed state'; end if;
end $test$;

-- Staff cancellation restores stock in the same transaction.
insert into public.order_items(order_id,product_id,quantity) values (4,1,3);
do $test$
declare result jsonb;
begin
  result := public.cancel_order_by_staff(4,'preparing');
  if result->>'status' <> 'cancelled' then raise exception 'staff order status not cancelled'; end if;
  if (select stock from public.products where id=1) <> 100 then raise exception 'staff stock not restored'; end if;
end $test$;

-- Driver cancellation rechecks ownership + delivery state and restores stock atomically.
insert into public.order_items(order_id,product_id,quantity) values (5,1,4);
do $test$
declare result jsonb;
begin
  result := public.cancel_order_by_driver(
    5,'11111111-1111-4111-8111-111111111111','picked_up','Customer refused'
  );
  if result->>'status' <> 'cancelled' then raise exception 'driver order status not cancelled'; end if;
  if (select stock from public.products where id=1) <> 100 then raise exception 'driver stock not restored'; end if;
end $test$;

-- Admin deletion restores unfulfilled stock and deletes order + items atomically.
insert into public.order_items(order_id,product_id,quantity) values (6,1,5);
do $test$
begin
  if not public.delete_order_and_restore_stock(6) then raise exception 'admin delete returned false'; end if;
  if exists(select 1 from public.orders where id=6) then raise exception 'admin delete left order'; end if;
  if exists(select 1 from public.order_items where order_id=6) then raise exception 'admin delete left items'; end if;
  if (select stock from public.products where id=1) <> 100 then raise exception 'admin delete did not restore stock'; end if;
end $test$;

-- Deleting a completed/fulfilled order must not return sold stock.
insert into public.order_items(order_id,product_id,quantity) values (7,1,6);
do $test$
begin
  if not public.delete_order_and_restore_stock(7) then raise exception 'completed order delete failed'; end if;
  if (select stock from public.products where id=1) <> 94 then raise exception 'completed order was incorrectly restocked'; end if;
end $test$;

-- Legacy cancelled order with exact historical restore logs: delete without restocking twice.
insert into public.orders(id,status) values (9,'cancelled');
insert into public.order_items(order_id,product_id,quantity) values (9,1,3);
update public.products set stock=stock+3 where id=1;
insert into public.inventory_logs(product_id,change,reason,notes)
values (1,3,'correction','Order #1009 cancelled — stock restored');
do $test$
begin
  if not public.delete_order_and_restore_stock(9) then raise exception 'legacy restored order delete failed'; end if;
  if (select stock from public.products where id=1) <> 94 then raise exception 'legacy restored order was restocked twice'; end if;
end $test$;

-- Legacy cancelled order with no item rows has nothing to restore and can be deleted.
insert into public.orders(id,status) values (10,'cancelled');
do $test$
begin
  if not public.delete_order_and_restore_stock(10) then raise exception 'empty legacy cancelled order delete failed'; end if;
  if (select stock from public.products where id=1) <> 94 then raise exception 'empty legacy order changed stock'; end if;
end $test$;

-- Legacy cancelled order with a sale log but no cancellation restore log:
-- restore exactly once before deletion.
insert into public.orders(id,status) values (11,'cancelled');
insert into public.order_items(order_id,product_id,quantity) values (11,1,2);
do $test$
begin
  if not public.delete_order_and_restore_stock(11) then raise exception 'legacy sale-only order delete failed'; end if;
  if exists(select 1 from public.orders where id=11) then raise exception 'legacy sale-only order was not deleted'; end if;
  if (select stock from public.products where id=1) <> 94 then
    raise exception 'legacy sale-only order stock was not restored exactly once';
  end if;
  if not exists(select 1 from public.inventory_logs where product_id=1 and change=2 and reason='correction' and notes like 'Order #1011 deleted by admin%') then
    raise exception 'legacy sale-only restoration log missing';
  end if;
end $test$;

-- Ambiguous legacy cancelled order with neither sale nor restoration evidence is blocked.
insert into public.orders(id,status) values (12,'cancelled');
insert into public.order_items(order_id,product_id,quantity) values (12,1,2);
delete from public.inventory_logs where notes='Sold in order #1012';
do $test$
declare blocked boolean := false;
begin
  begin
    perform public.delete_order_and_restore_stock(12);
  exception when sqlstate 'P0001' then blocked := true;
  end;
  if not blocked then raise exception 'expected legacy stock reconciliation block'; end if;
  if not exists(select 1 from public.orders where id=12 and status='cancelled') then
    raise exception 'ambiguous legacy order was deleted';
  end if;
  if (select stock from public.products where id=1) <> 92 then
    raise exception 'ambiguous legacy order changed stock';
  end if;
end $test$;

-- Legacy cancelled order with item lines lacking product_id is ambiguous:
-- block deletion rather than assume those historical lines consumed no stock.
insert into public.orders(id,status) values (13,'cancelled');
insert into public.order_items(order_id,product_id,quantity) values (13,null,1);
do $test$
declare blocked boolean := false;
begin
  begin
    perform public.delete_order_and_restore_stock(13);
  exception when sqlstate 'P0001' then blocked := true;
  end;
  if not blocked then raise exception 'expected NULL product_id reconciliation block'; end if;
  if not exists(select 1 from public.orders where id=13 and status='cancelled') then
    raise exception 'ambiguous NULL product_id order was deleted';
  end if;
  if not exists(select 1 from public.order_items where order_id=13 and product_id is null) then
    raise exception 'ambiguous NULL product_id line was deleted';
  end if;
  if (select stock from public.products where id=1) <> 92 then
    raise exception 'ambiguous NULL product_id order changed stock';
  end if;
end $test$;


-- Cancellation of a legacy order with NULL product_id must fail atomically.
-- The order status and stock-restoration marker must remain unchanged.
insert into public.orders(id,status) values (14,'pending');
insert into public.order_items(order_id,product_id,quantity) values (14,null,1);
do $test$
declare blocked boolean := false;
begin
  begin
    perform public.cancel_order_by_staff(14,'pending');
  exception when sqlstate 'P0001' then blocked := true;
  end;
  if not blocked then raise exception 'expected cancellation reconciliation block'; end if;
  if not exists(select 1 from public.orders where id=14 and status='pending' and stock_restored_at is null) then
    raise exception 'ambiguous NULL product_id cancellation changed order state';
  end if;
  if not exists(select 1 from public.order_items where order_id=14 and product_id is null) then
    raise exception 'ambiguous cancellation removed order line';
  end if;
  if (select stock from public.products where id=1) <> 92 then
    raise exception 'ambiguous cancellation changed product stock';
  end if;
end $test$;

-- A restore-log failure rolls the cancellation state transition and stock changes back.
insert into public.order_items(order_id,product_id,quantity) values (8,1,2);
create function public.fail_restore_log() returns trigger language plpgsql as
$fn$ begin
  if new.reason='correction' and new.notes like '%cancelled by staff%' then
    raise exception 'injected restore log failure';
  end if;
  return new;
end $fn$;
create trigger fail_restore_log before insert on public.inventory_logs
for each row execute function public.fail_restore_log();

do $test$
begin
  begin
    perform public.cancel_order_by_staff(8,'pending');
    raise exception 'expected injected restore failure';
  exception when others then
    if sqlerrm = 'expected injected restore failure' then raise; end if;
  end;
  if (select status from public.orders where id=8) <> 'pending' then raise exception 'failed restore left cancelled status'; end if;
  if (select stock from public.products where id=1) <> 90 then raise exception 'failed restore changed stock'; end if;
  if (select stock_restored_at from public.orders where id=8) is not null then raise exception 'failed restore left claim timestamp'; end if;
end $test$;

select 'atomic cancellation and deletion tests passed' as result;
