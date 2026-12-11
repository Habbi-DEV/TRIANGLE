-- Disposable baseline for order/driver RLS regression tests.
do $$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname='supabase_admin') then create role supabase_admin nologin; end if;
end $$;

create schema if not exists auth;
create schema if not exists storage;
create table storage.buckets (id text primary key, public boolean not null default false, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id bigint generated always as identity primary key, bucket_id text not null, name text not null);
alter table storage.objects enable row level security;
insert into storage.buckets(id,public,file_size_limit,allowed_mime_types) values ('menu-images',true,null,null);
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to anon, authenticated, service_role;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
grant usage on schema auth to public;
grant execute on function auth.uid() to public;

create table public.profiles (id uuid primary key, role text not null, is_online boolean not null default false);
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

create table public.categories(id bigint);
create table public.audit_logs(id bigint);
create table public.pack_items(id bigint);
create table public.push_subscriptions(id bigint);
create table public.inventory_logs(id bigint);
create table public.product_images(id bigint);
create table public.product_sauces(id bigint);
create table public.product_supplements(id bigint);
create table public.product_variants(id bigint);
create table public.promotions(id bigint);
create table public.sauces(id bigint);
create table public.settings(id bigint);
create table public.supplements(id bigint);
create table public.tables(id bigint);

do $$
declare t text;
begin
  foreach t in array array[
    'orders','order_items','products','profiles','categories','inventory_logs',
    'product_images','product_sauces','product_supplements','product_variants',
    'promotions','sauces','settings','supplements','tables','audit_logs','pack_items','push_subscriptions'
  ] loop
    execute format('alter table public.%I enable row level security',t);
  end loop;
end $$;

grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to anon, authenticated, service_role;
grant all on all sequences in schema public to anon, authenticated, service_role;

alter default privileges for role postgres in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema public grant all on sequences to anon, authenticated, service_role;

create function public.is_admin() returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin')
$$;
create function public.is_staff() returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role in ('admin','cashier','kitchen','delivery_driver'))
$$;
create function public.is_driver() returns boolean language sql stable security definer set search_path=public as $$
  select (select p.role from public.profiles p where p.id=auth.uid())='delivery_driver'
$$;

create policy orders_staff_read on public.orders for select to public using (public.is_staff());
create policy orders_driver_scope_read on public.orders as restrictive for select to public using (
  (not public.is_driver()) or
  (order_type='delivery' and ((status='ready' and driver_id is null) or driver_id=auth.uid()))
);
create policy orders_staff_update on public.orders for update to public using (public.is_staff()) with check (public.is_staff());
create policy orders_driver_scope_update on public.orders as restrictive for update to public using (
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

create policy categories_staff_write on public.categories for all to public using (public.is_staff()) with check (public.is_staff());
create policy inventory_admin_delete on public.inventory_logs for delete to public using (public.is_admin());
create policy inventory_staff_insert on public.inventory_logs for insert to public with check (public.is_staff());
create policy inventory_staff_read on public.inventory_logs for select to public using (public.is_staff());
create policy product_images_staff_write on public.product_images for all to public using (public.is_staff()) with check (public.is_staff());
create policy product_sauces_staff_write on public.product_sauces for all to public using (public.is_staff()) with check (public.is_staff());
create policy product_supplements_staff_write on public.product_supplements for all to public using (public.is_staff()) with check (public.is_staff());
create policy product_variants_staff_write on public.product_variants for all to public using (public.is_staff()) with check (public.is_staff());
create policy promotions_staff_write on public.promotions for all to public using (public.is_staff()) with check (public.is_staff());
create policy sauces_staff_write on public.sauces for all to public using (public.is_staff()) with check (public.is_staff());
create policy settings_admin_update on public.settings for update to public using (public.is_admin()) with check (public.is_admin());
create policy supplements_staff_write on public.supplements for all to public using (public.is_staff()) with check (public.is_staff());
create policy tables_staff_write on public.tables for all to public using (public.is_staff()) with check (public.is_staff());
create policy profiles_select_own_or_admin on public.profiles for select to public using (auth.uid()=id or public.is_admin());
create policy profiles_update_own on public.profiles for update to public using (auth.uid()=id) with check (auth.uid()=id);
create policy menu_images_admin_insert on storage.objects for insert to public with check (bucket_id='menu-images' and public.is_admin());
create policy menu_images_admin_update on storage.objects for update to public using (bucket_id='menu-images' and public.is_admin());
create policy menu_images_admin_delete on storage.objects for delete to public using (bucket_id='menu-images' and public.is_admin());
create policy menu_images_public_read on storage.objects for select to public using (bucket_id='menu-images');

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
