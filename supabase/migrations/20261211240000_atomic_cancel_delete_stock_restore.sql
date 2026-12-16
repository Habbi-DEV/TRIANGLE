-- Make cancellation state transitions and stock restoration one transaction.
-- These RPCs are called only by the trusted server using service_role.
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
as $delete_guard$
declare
  v_order public.orders%rowtype;
  r record;
  v_logged_qty bigint;
  v_sold_qty bigint;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    return false;
  end if;

  if v_order.status::text = 'cancelled' then
    -- Legacy cancelled rows may have been restocked before stock_restored_at
    -- was introduced/reliably maintained. Never restock them blindly.
    -- Accept only exact per-product/variant correction-log evidence.
    if v_order.stock_restored_at is null then
      -- Legacy order lines without product_id cannot be reconciled against
      -- inventory logs. They may predate stock tracking; do not assume they
      -- consumed no stock merely because the foreign key is absent.
      if exists (
        select 1 from public.order_items
         where order_id = p_order_id
           and product_id is null
      ) then
        raise exception 'Legacy cancelled order % contains lines without product IDs; manual stock reconciliation is required', p_order_id
          using errcode = 'P0001';
      end if;

      for r in
        select product_id, variant_id, sum(quantity)::bigint as quantity
          from public.order_items
         where order_id = p_order_id
           and product_id is not null
         group by product_id, variant_id
      loop
        select coalesce(sum(il.change), 0)::bigint
          into v_logged_qty
          from public.inventory_logs il
         where il.product_id = r.product_id
           and il.variant_id is not distinct from r.variant_id
           and il.reason::text = 'correction'
           and il.notes like 'Order #' || (1000 + p_order_id)::text || ' cancelled%';

        if v_logged_qty = r.quantity then
          -- Exact historical cancellation correction proves this line was restored.
          null;
        elsif v_logged_qty = 0 then
          -- A matching sale log with no cancellation correction proves the stock
          -- decrement occurred and no cancellation restore was recorded.
          select coalesce(sum(il.change), 0)::bigint
            into v_sold_qty
            from public.inventory_logs il
           where il.product_id = r.product_id
             and il.variant_id is not distinct from r.variant_id
             and il.reason::text = 'sale'
             and il.notes = 'Sold in order #' || (1000 + p_order_id)::text;

          if v_sold_qty = -r.quantity then
            if r.variant_id is not null then
              update public.product_variants
                 set stock = stock + r.quantity
               where id = r.variant_id;
            else
              update public.products
                 set stock = stock + r.quantity
               where id = r.product_id;
            end if;

            insert into public.inventory_logs(product_id, variant_id, change, reason, notes)
            values (
              r.product_id,
              r.variant_id,
              r.quantity,
              'correction',
              'Order #' || (1000 + p_order_id) || ' deleted by admin — legacy cancellation stock restored'
            );
          else
            raise exception 'Legacy cancelled order % requires stock reconciliation before deletion', p_order_id
              using errcode = 'P0001';
          end if;
        else
          raise exception 'Legacy cancelled order % has partial or conflicting stock logs', p_order_id
            using errcode = 'P0001';
        end if;
      end loop;

      -- No item rows means there is no stock to restore. Exact log matches
      -- above mean stock was already restored. In both cases, claim it once.
      update public.orders
         set stock_restored_at = pg_catalog.now()
       where id = p_order_id
         and stock_restored_at is null;
    end if;
  elsif v_order.status::text <> 'completed' then
    -- Pending/in-progress rows are restored idempotently before deletion.
    perform public.restore_order_stock(
      p_order_id,
      'Order #' || (1000 + p_order_id) || ' deleted by admin — stock restored'
    );
  end if;

  delete from public.order_items where order_id = p_order_id;
  delete from public.orders where id = p_order_id;

  return true;
end;
$delete_guard$;

revoke execute on function public.cancel_order_by_customer(bigint,uuid,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_staff(bigint,text)
  from public, anon, authenticated;
revoke execute on function public.cancel_order_by_driver(bigint,uuid,text,text)
  from public, anon, authenticated;
revoke execute on function public.delete_order_and_restore_stock(bigint)
  from public, anon, authenticated;

grant execute on function public.cancel_order_by_customer(bigint,uuid,text) to service_role;
grant execute on function public.cancel_order_by_staff(bigint,text) to service_role;
grant execute on function public.cancel_order_by_driver(bigint,uuid,text,text) to service_role;
grant execute on function public.delete_order_and_restore_stock(bigint) to service_role;

commit;
