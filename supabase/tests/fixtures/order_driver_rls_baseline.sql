-- Disposable baseline for order/driver RLS regression tests.
do $$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end $$;

create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to public;
grant execute on function auth.uid() to public;

create table public.profiles (id uuid primary key, role text not null);
create table public.orders (
  id bigint generated always as identity primary key,
  order_type text not null,
  status text not null,
  driver_id uuid
);
create table public.order_items (
  id bigint generated always as identity primary key,
  order_id bigint not null references public.orders(id)
);
create table public.products (id bigint primary key, name text not null);

alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.products enable row level security;

grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on public.orders, public.order_items, public.products to anon, authenticated, service_role;
grant all on all sequences in schema public to anon, authenticated, service_role;

create function public.is_staff() returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role in ('admin','cashier','kitchen','delivery_driver'))
$$;
create function public.is_driver() returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='delivery_driver')
$$;

create policy orders_staff_read on public.orders for select to public using (public.is_staff());
create policy orders_driver_scope_read on public.orders for select to public using (
  (not public.is_driver()) or
  (order_type='delivery' and ((status='ready' and driver_id is null) or driver_id=auth.uid()))
);
create policy orders_staff_update on public.orders for update to public using (public.is_staff()) with check (public.is_staff());
create policy orders_driver_scope_update on public.orders for update to public using (
  (not public.is_driver()) or (order_type='delivery' and (driver_id is null or driver_id=auth.uid()))
) with check (
  (not public.is_driver()) or (order_type='delivery' and (driver_id is null or driver_id=auth.uid()))
);
create policy orders_public_insert on public.orders for insert to public with check (true);
create policy orders_admin_delete on public.orders for delete to public using (false);
create policy order_items_staff_read on public.order_items for select to public using (public.is_staff());
create policy order_items_public_insert on public.order_items for insert to public with check (true);
create policy order_items_staff_update on public.order_items for update to public using (public.is_staff()) with check (public.is_staff());
create policy order_items_admin_delete on public.order_items for delete to public using (false);
create policy products_staff_write on public.products for all to public using (public.is_staff()) with check (public.is_staff());

insert into public.profiles values
 ('00000000-0000-0000-0000-000000000001','admin'),
 ('00000000-0000-0000-0000-000000000002','cashier'),
 ('00000000-0000-0000-0000-000000000003','delivery_driver'),
 ('00000000-0000-0000-0000-000000000004','pending'),
 ('00000000-0000-0000-0000-000000000005','delivery_driver');

insert into public.orders(id,order_type,status,driver_id) overriding system value values
 (1,'delivery','ready',null),
 (2,'delivery','accepted','00000000-0000-0000-0000-000000000003'),
 (3,'takeaway','completed',null),
 (4,'delivery','accepted','00000000-0000-0000-0000-000000000005');

insert into public.order_items(order_id) values (1),(2),(3),(4);
insert into public.products values (1,'menu item');
