-- Prevent concurrent orders from selling more stock than is available.
-- The UPDATE predicate is evaluated under the row lock; a competing transaction
-- rechecks it after the first transaction commits.
begin;

create or replace function public.decrement_product_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  affected integer;
begin
  if new.product_id is null then
    return null;
  end if;

  if new.quantity is null or new.quantity <= 0 then
    raise exception 'Invalid order quantity' using errcode = '23514';
  end if;

  if new.variant_id is not null then
    update public.product_variants
       set stock = stock - new.quantity
     where id = new.variant_id
       and product_id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;

    if affected <> 1 then
      raise exception 'Insufficient stock for product % variant %',
        new.product_id, new.variant_id
        using errcode = 'P0001';
    end if;

    insert into public.inventory_logs
      (product_id, variant_id, change, reason, notes)
    values
      (new.product_id, new.variant_id, -new.quantity, 'sale',
       'Sold in order #' || (1000 + new.order_id));
  else
    update public.products
       set stock = stock - new.quantity
     where id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;

    if affected <> 1 then
      raise exception 'Insufficient stock for product %', new.product_id
        using errcode = 'P0001';
    end if;

    insert into public.inventory_logs
      (product_id, change, reason, notes)
    values
      (new.product_id, -new.quantity, 'sale',
       'Sold in order #' || (1000 + new.order_id));
  end if;

  return null;
end;
$$;

revoke execute on function public.decrement_product_stock()
  from public, anon, authenticated;

commit;
