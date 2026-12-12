\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role; end if;
end
$roles$;

create type public.order_type as enum ('dine_in','takeaway','delivery');
create type public.order_status as enum ('pending','confirmed','preparing','ready','out_for_delivery','completed','cancelled');
create type public.table_status as enum ('available','occupied','reserved','cleaning');
create table public.tables (
  id bigint generated always as identity primary key,
  table_number integer not null unique,
  seats integer not null default 2,
  status public.table_status not null default 'available'
);
create table public.orders (
  id bigint generated always as identity primary key,
  order_type public.order_type not null,
  status public.order_status not null default 'pending',
  table_number integer
);

\ir ../migrations/20261211290000_dine_in_table_lifecycle.sql
\ir ../migrations/20261212010000_harden_table_occupancy_trigger.sql

insert into public.tables(table_number,status) values (1,'available'),(2,'reserved'),(3,'available');

-- A successful dine-in order occupies its table at transaction commit.
insert into public.orders(order_type,status,table_number) values ('dine_in','pending',1);
do $assert_occupied$
begin
  if (select status from public.tables where table_number=1) <> 'occupied' then
    raise exception 'Creating a dine-in order did not occupy its table';
  end if;
end
$assert_occupied$;

-- A second active order for the same table must fail.
do $duplicate$
begin
  begin
    insert into public.orders(order_type,status,table_number) values ('dine_in','pending',1);
    raise exception 'Expected duplicate active table order to fail';
  exception when unique_violation then null;
  end;
end
$duplicate$;

-- A reserved table cannot be used for a new dine-in order.
do $reserved$
begin
  begin
    insert into public.orders(order_type,status,table_number) values ('dine_in','pending',2);
    raise exception 'Expected reserved table checkout to fail';
  exception when sqlstate 'P0001' then null;
  end;
end
$reserved$;

-- Manual release, renumbering, or deletion cannot bypass an active order.
do $manual$
begin
  begin
    update public.tables set status='available' where table_number=1;
    raise exception 'Expected manual table release to fail';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    update public.tables set table_number=9 where table_number=1;
    raise exception 'Expected active table renumbering to fail';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    delete from public.tables where table_number=1;
    raise exception 'Expected active table deletion to fail';
  exception when sqlstate 'P0001' then null;
  end;
end
$manual$;

-- Completion and cancellation both release the table atomically.
update public.orders set status='completed' where table_number=1;
do $assert_released$
begin
  if (select status from public.tables where table_number=1) <> 'available' then
    raise exception 'Completing a dine-in order did not release its table';
  end if;
end
$assert_released$;

insert into public.orders(order_type,status,table_number) values ('dine_in','pending',1);
update public.orders set status='cancelled' where table_number=1 and status='pending';
do $assert_cancelled$
begin
  if (select status from public.tables where table_number=1) <> 'available' then
    raise exception 'Cancelling a dine-in order did not release its table';
  end if;
end
$assert_cancelled$;

-- Deleting an active dine-in order also releases the table.
insert into public.orders(order_type,status,table_number) values ('dine_in','pending',3);
delete from public.orders where table_number=3;
do $assert_deleted$
begin
  if (select status from public.tables where table_number=3) <> 'available' then
    raise exception 'Deleting an active dine-in order did not release its table';
  end if;
end
$assert_deleted$;

-- The obsolete immediate occupancy trigger/function must be removed;
-- the deferred lifecycle trigger owns occupancy transitions exclusively.
do $legacy_trigger_removed$
begin
  if exists (
    select 1 from pg_trigger
     where tgrelid='public.orders'::regclass
       and tgname='trg_orders_occupancy'
       and not tgisinternal
  ) then
    raise exception 'Legacy immediate table occupancy trigger still exists';
  end if;
  if to_regprocedure('public.sync_table_occupancy()') is not null then
    raise exception 'Legacy SECURITY DEFINER occupancy function still exists';
  end if;
end
$legacy_trigger_removed$;

select 'dine-in table lifecycle regression tests passed' as result;
