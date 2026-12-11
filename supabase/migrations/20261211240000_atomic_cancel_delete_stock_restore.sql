-- Make cancellation state transitions and stock restoration one transaction.
-- These RPCs are called only by the trusted server using service_role.
begin;

create or replace function public.cancel_order_by_customer(
  p_order_id bigint,
  p_access_token text,
  p_cancel_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if p_access_token is null or v_order.access_token is null
     or v_order.access_token is distinct from p_access_token then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if v_order.status::text <> 'pending' then
    raise exception 'Order is no longer cancellable' using errcode = 'P0001';
  end if;
  if v_order.created_at < pg_catalog.now() - interval '5 minutes' then
    raise exception 'Cancellation window expired' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancel_reason = left(coalesce(p_cancel_reason, ''), 400),
         cancelled_by = 'customer'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by customer — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.cancel_order_by_staff(
  p_order_id bigint,
  p_expected_status text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if v_order.status::text is distinct from p_expected_status
     or v_order.status::text in ('completed','cancelled') then
    raise exception 'Order status changed or is not cancellable' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancelled_by = 'staff'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by staff — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.cancel_order_by_driver(
  p_order_id bigint,
  p_driver_id uuid,
  p_expected_delivery_status text,
  p_cancel_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return null;
  end if;
  if p_driver_id is null or v_order.driver_id is distinct from p_driver_id
     or v_order.order_type::text <> 'delivery'
     or v_order.delivery_status::text is distinct from p_expected_delivery_status
     or v_order.delivery_status::text not in ('accepted','picked_up','on_the_way') then
    raise exception 'Driver order state changed or is not cancellable' using errcode = 'P0001';
  end if;

  update public.orders
     set status = 'cancelled',
         cancel_reason = left(coalesce(p_cancel_reason, ''), 400),
         cancelled_by = 'driver'
   where id = p_order_id
   returning * into v_order;

  perform public.restore_order_stock(
    p_order_id,
    'Order #' || (1000 + p_order_id) || ' cancelled by driver — stock restored'
  );

  return pg_catalog.to_jsonb(v_order);
end;
$$;

create or replace function public.delete_order_and_restore_stock(
  p_order_id bigint
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return false;
  end if;

  -- Completed orders represent fulfilled sales and must not be restocked.
  -- Pending/in-progress/cancelled rows are restored idempotently before deletion.
  if v_order.status::text <> 'completed' then
    perform public.restore_order_stock(
      p_order_id,
      'Order #' || (1000 + p_order_id) || ' deleted by admin — stock restored'
    );
  end if;

  delete from public.order_items where order_id = p_order_id;
  delete from public.orders where id = p_order_id;

  return true;
end;
$$;

revoke execute on function public.cancel_order_by_customer(bigint,text,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_staff(bigint,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_driver(bigint,uuid,text,text)
  from public, anon, authenticated;
revoke execute on function public.delete_order_and_restore_stock(bigint)
  from public, anon, authenticated;

grant execute on function public.cancel_order_by_customer(bigint,text,text) to service_role;
grant execute on function public.cancel_order_by_staff(bigint,text) to service_role;
grant execute on function public.cancel_order_by_driver(bigint,uuid,text,text) to service_role;
grant execute on function public.delete_order_and_restore_stock(bigint) to service_role;

commit;
