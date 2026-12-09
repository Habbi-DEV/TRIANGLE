-- Restrict direct client-side order creation.
-- Customer checkout and cashier orders are created through /api/orders,
-- whose server-side Supabase client uses the service_role key.
-- No order rows or other application data are modified.

begin;

-- Remove the permissive RLS policies that allowed anonymous direct inserts.
drop policy if exists orders_public_insert on public.orders;
drop policy if exists order_items_public_insert on public.order_items;

-- Revoke from PUBLIC as well as the API roles. PUBLIC grants are inherited
-- by anon/authenticated, so revoking only the named roles is not sufficient
-- as a general hardening measure.
revoke insert on table public.orders from public, anon, authenticated;
revoke insert on table public.order_items from public, anon, authenticated;

-- Clients must not consume order identity values directly either.
-- The server-side service_role retains sequence access for /api/orders.
revoke usage, select on sequence public.orders_id_seq
  from public, anon, authenticated;
revoke usage, select on sequence public.order_items_id_seq
  from public, anon, authenticated;

-- Fail atomically if the privileged server role cannot create orders.
do $$
begin
  if not has_table_privilege('service_role', 'public.orders', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.orders';
  end if;
  if not has_table_privilege('service_role', 'public.order_items', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.order_items';
  end if;
  if not has_sequence_privilege('service_role', 'public.orders_id_seq', 'USAGE') then
    raise exception 'service_role must retain USAGE on public.orders_id_seq';
  end if;
  if not has_sequence_privilege('service_role', 'public.order_items_id_seq', 'USAGE') then
    raise exception 'service_role must retain USAGE on public.order_items_id_seq';
  end if;
end
$$;

commit;
