-- Align the customer cancellation deadline with the API: the window is strictly less than five minutes.
begin;

create or replace function public.cancel_order_by_customer(
  p_order_id bigint,
  p_access_token uuid,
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
  if v_order.created_at <= pg_catalog.now() - interval '5 minutes' then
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

commit;
