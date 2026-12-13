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
