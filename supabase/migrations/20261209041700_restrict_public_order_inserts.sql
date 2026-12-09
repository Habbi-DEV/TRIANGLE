-- Restrict direct client-side order creation.
-- Customer checkout and cashier orders are created through /api/orders,
-- whose server-side Supabase client uses the service_role key.
-- service_role retains its explicit INSERT grants; no order data is changed.

begin;

drop policy if exists orders_public_insert on public.orders;
drop policy if exists order_items_public_insert on public.order_items;

revoke insert on table public.orders from anon, authenticated;
revoke insert on table public.order_items from anon, authenticated;

-- Fail the migration if the privileged server role unexpectedly lost INSERT.
do $$
begin
  if not has_table_privilege('service_role', 'public.orders', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.orders';
  end if;
  if not has_table_privilege('service_role', 'public.order_items', 'INSERT') then
    raise exception 'service_role must retain INSERT on public.order_items';
  end if;
end
$$;

commit;
