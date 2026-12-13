-- Pack inventory snapshots: decrement the pack SKU and its exact components,
-- then restore those same buckets from the immutable order-line snapshot.
begin;

alter table public.order_items
  add column if not exists pack_components jsonb;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.order_items'::regclass
      and conname='order_items_pack_components_array'
  ) then
    alter table public.order_items
      add constraint order_items_pack_components_array
      check (pack_components is null or jsonb_typeof(pack_components)='array');
  end if;
end $$;

create or replace function public.decrement_product_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  affected integer;
  component record;
  component_demand integer;
begin
  if new.product_id is null then
    return null;
  end if;

  if new.quantity is null or new.quantity <= 0 then
    raise exception 'Invalid order quantity' using errcode = '23514';
  end if;

  -- The pack itself has its own SKU stock, just like any other product.
  if new.variant_id is not null then
    update public.product_variants
       set stock = stock - new.quantity
     where id = new.variant_id
       and product_id = new.product_id
       and stock >= new.quantity;
    get diagnostics affected = row_count;
    if affected <> 1 then
      raise exception 'Insufficient stock for product % variant %',
        new.product_id, new.variant_id using errcode = 'P0001';
    end if;
    insert into public.inventory_logs
      (product_id, variant_id, change, reason, notes)
    values (new.product_id, new.variant_id, -new.quantity, 'sale',
      'Sold in order #' || (1000 + new.order_id));
  else
    update public.products
       set stock = stock - new.quantity
     where id = new.product_id and stock >= new.quantity;
    get diagnostics affected = row_count;
    if affected <> 1 then
      raise exception 'Insufficient stock for product %', new.product_id
        using errcode = 'P0001';
    end if;
    insert into public.inventory_logs
      (product_id, change, reason, notes)
    values (new.product_id, -new.quantity, 'sale',
      'Sold in order #' || (1000 + new.order_id));
  end if;

  -- NULL means a historical/non-pack line. New pack lines carry a complete
  -- immutable snapshot captured by the API from pack_items at checkout.
  if new.pack_components is not null then
    if jsonb_typeof(new.pack_components) <> 'array' then
      raise exception 'Invalid pack component snapshot' using errcode = '23514';
    end if;

    for component in
      select x.product_id, x.variant_id, x.quantity
        from jsonb_to_recordset(new.pack_components)
          as x(product_id bigint, variant_id bigint, quantity integer)
       order by x.product_id, coalesce(x.variant_id, 0)
    loop
      if component.product_id is null or component.quantity is null
         or component.quantity <= 0 then
        raise exception 'Invalid pack component quantity' using errcode = '23514';
      end if;
      component_demand := new.quantity * component.quantity;
      if component_demand <= 0 then
        raise exception 'Invalid pack component demand' using errcode = '23514';
      end if;

      if component.variant_id is not null then
        update public.product_variants
           set stock = stock - component_demand
         where id = component.variant_id
           and product_id = component.product_id
           and stock >= component_demand;
        get diagnostics affected = row_count;
        if affected <> 1 then
          raise exception 'Insufficient pack component stock for product % variant %',
            component.product_id, component.variant_id using errcode = 'P0001';
        end if;
        insert into public.inventory_logs
          (product_id, variant_id, change, reason, notes)
        values (component.product_id, component.variant_id, -component_demand, 'sale',
          'Pack component sold in order #' || (1000 + new.order_id));
      else
        update public.products
           set stock = stock - component_demand
         where id = component.product_id and stock >= component_demand;
        get diagnostics affected = row_count;
        if affected <> 1 then
          raise exception 'Insufficient pack component stock for product %',
            component.product_id using errcode = 'P0001';
        end if;
        insert into public.inventory_logs
          (product_id, change, reason, notes)
        values (component.product_id, -component_demand, 'sale',
          'Pack component sold in order #' || (1000 + new.order_id));
      end if;
    end loop;
  end if;

  return null;
end;
$$;

create or replace function public.prevent_order_pack_snapshot_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.pack_components is distinct from new.pack_components then
    raise exception 'Pack component snapshots are immutable after checkout'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_order_items_pack_snapshot_immutable on public.order_items;
create trigger trg_order_items_pack_snapshot_immutable
before update of pack_components on public.order_items
for each row execute function public.prevent_order_pack_snapshot_change();

create or replace function public.restore_order_stock(
  p_order_id bigint,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  component record;
  claimed bigint;
  restore_quantity integer;
  affected integer;
  note_text text;
begin
  if exists (
    select 1 from public.order_items
     where order_id = p_order_id
       and product_id is null
  ) then
    raise exception 'Order % contains lines without product IDs; manual stock reconciliation is required', p_order_id
      using errcode = 'P0001';
  end if;

  update public.orders
     set stock_restored_at = pg_catalog.now()
   where id = p_order_id and stock_restored_at is null
  returning id into claimed;

  if claimed is null then
    return false;
  end if;

  note_text := coalesce(p_note, 'Order #' || (1000 + p_order_id) || ' cancelled — stock restored');

  for r in
    select product_id, variant_id, quantity, pack_components
      from public.order_items
     where order_id = p_order_id and product_id is not null
     order by product_id, coalesce(variant_id, 0), id
  loop
    if r.quantity is null or r.quantity <= 0 then
      raise exception 'Invalid order item quantity while restoring order %', p_order_id;
    end if;

    if r.variant_id is not null then
      update public.product_variants
         set stock = stock + r.quantity
       where id = r.variant_id and product_id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % variant % for order %',
          r.product_id, r.variant_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, variant_id, change, reason, notes)
      values (r.product_id, r.variant_id, r.quantity, 'correction', note_text);
    else
      update public.products set stock = stock + r.quantity where id = r.product_id;
      get diagnostics affected = row_count;
      if affected <> 1 then
        raise exception 'Could not restore product % for order %', r.product_id, p_order_id;
      end if;
      insert into public.inventory_logs
        (product_id, change, reason, notes)
      values (r.product_id, r.quantity, 'correction', note_text);
    end if;

    -- Legacy orders have NULL snapshots: restore only their original SKU,
    -- never infer component quantities from today's editable pack_items.
    if r.pack_components is not null then
      for component in
        select x.product_id, x.variant_id, x.quantity
          from jsonb_to_recordset(r.pack_components)
            as x(product_id bigint, variant_id bigint, quantity integer)
         order by x.product_id, coalesce(x.variant_id, 0)
      loop
        if component.product_id is null or component.quantity is null
           or component.quantity <= 0 then
          raise exception 'Invalid stored pack component snapshot on order %', p_order_id;
        end if;
        restore_quantity := r.quantity * component.quantity;
        if restore_quantity <= 0 then
          raise exception 'Invalid pack restore quantity on order %', p_order_id;
        end if;

        if component.variant_id is not null then
          update public.product_variants
             set stock = stock + restore_quantity
           where id = component.variant_id and product_id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product % variant %',
              component.product_id, component.variant_id;
          end if;
          insert into public.inventory_logs
            (product_id, variant_id, change, reason, notes)
          values (component.product_id, component.variant_id, restore_quantity,
            'correction', note_text || ' (pack component)');
        else
          update public.products
             set stock = stock + restore_quantity
           where id = component.product_id;
          get diagnostics affected = row_count;
          if affected <> 1 then
            raise exception 'Could not restore pack component product %', component.product_id;
          end if;
          insert into public.inventory_logs
            (product_id, change, reason, notes)
          values (component.product_id, restore_quantity, 'correction',
            note_text || ' (pack component)');
        end if;
      end loop;
    end if;
  end loop;

  return true;
end;
$$;

revoke execute on function public.decrement_product_stock() from public, anon, authenticated;
revoke execute on function public.restore_order_stock(bigint, text) from public, anon, authenticated;
revoke execute on function public.prevent_order_pack_snapshot_change() from public, anon, authenticated;

commit;
