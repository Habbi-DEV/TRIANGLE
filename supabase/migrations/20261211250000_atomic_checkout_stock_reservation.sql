-- Create an order, its immutable line snapshots, and all stock reservations atomically.
-- The trusted API supplies server-priced lines; this function re-reads Pack composition
-- from pack_items and locks every affected stock row before the existing stock trigger runs.
begin;

-- Pack edits and checkout use the same lock order: pack_items table, then product rows.
-- This makes the composition snapshot stable for the whole checkout transaction.
create or replace function public.replace_pack_items(
  p_pack_id bigint,
  p_items jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item record;
  v_pack_id bigint;
  v_product public.products%rowtype;
begin
  if p_pack_id is null or p_items is null
     or pg_catalog.jsonb_typeof(p_items) <> 'array'
     or pg_catalog.jsonb_array_length(p_items) > 50 then
    raise exception 'Invalid Pack contents' using errcode = '22023';
  end if;

  lock table public.pack_items in row exclusive mode;
  select id into v_pack_id from public.products
   where id=p_pack_id and is_pack is true
   for update;
  if not found then
    raise exception 'Pack product not found or is not a Pack' using errcode = 'P0001';
  end if;

  for v_item in
    select x.product_id, x.variant_id, x.quantity
      from pg_catalog.jsonb_to_recordset(p_items)
        as x(product_id bigint, variant_id bigint, quantity integer)
  loop
    if v_item.product_id is null or v_item.quantity is null
       or v_item.quantity < 1 or v_item.quantity > 20
       or v_item.product_id = p_pack_id then
      raise exception 'Invalid Pack component' using errcode = '22023';
    end if;
    select * into v_product from public.products where id=v_item.product_id;
    if not found or not v_product.is_available or coalesce(v_product.is_pack,false) then
      raise exception 'Pack components must be available non-Pack products' using errcode = '22023';
    end if;
    if v_item.variant_id is not null then
      if not exists (
        select 1 from public.product_variants pv
         where pv.id=v_item.variant_id and pv.product_id=v_item.product_id and pv.is_available
      ) then
        raise exception 'Invalid Pack component variant' using errcode = '22023';
      end if;
    elsif exists (
      select 1 from public.product_variants pv
       where pv.product_id=v_item.product_id and pv.is_available
    ) then
      raise exception 'Choose a size for every Pack component with sizes' using errcode = '22023';
    end if;
  end loop;

  delete from public.pack_items where pack_id=p_pack_id;
  insert into public.pack_items(pack_id,product_id,quantity,variant_id)
  select p_pack_id, x.product_id, x.quantity, x.variant_id
    from pg_catalog.jsonb_to_recordset(p_items)
      as x(product_id bigint, variant_id bigint, quantity integer);
end;
$$;

create or replace function public.create_order_with_items(
  p_order jsonb,
  p_items jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_item jsonb;
  v_order public.orders%rowtype;
  v_saved_item public.order_items%rowtype;
  v_product public.products%rowtype;
  v_components jsonb;
  v_pack_contents text;
  v_component_count integer;
  v_quantity integer;
  v_product_id bigint;
  v_variant_id bigint;
  v_unit_price numeric(10,2);
  v_stock bigint;
  v_items_result jsonb := '[]'::jsonb;
  v_order_type text;
  v_table_number integer;
  v_variant_available boolean;
begin
  if p_order is null or pg_catalog.jsonb_typeof(p_order) <> 'object'
     or p_items is null or pg_catalog.jsonb_typeof(p_items) <> 'array'
     or pg_catalog.jsonb_array_length(p_items) < 1
     or pg_catalog.jsonb_array_length(p_items) > 50 then
    raise exception 'Invalid checkout payload' using errcode = '22023';
  end if;

  v_order_type := p_order->>'order_type';
  if v_order_type not in ('dine_in','takeaway','delivery') then
    raise exception 'Invalid order type' using errcode = '22023';
  end if;

  -- Take the composition lock before reading product state. This also covers
  -- a product being converted into a Pack concurrently with this checkout.
  -- SHARE locks are compatible across checkouts but block Pack edits until the
  -- complete stock reservation and immutable snapshot have committed.
  lock table public.pack_items in share mode;

  if v_order_type = 'dine_in' then
    v_table_number := nullif(p_order->>'table_number','')::integer;
    if v_table_number is null or v_table_number < 1 or v_table_number > 500 then
      raise exception 'A valid table number is required' using errcode = '22023';
    end if;
  elsif v_order_type = 'delivery' then
    if pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'customer_name',''))) = 0
       or pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'customer_phone',''))) = 0
       or pg_catalog.length(pg_catalog.btrim(coalesce(p_order->>'delivery_address',''))) = 0 then
      raise exception 'Delivery orders require customer name, phone and address' using errcode = '22023';
    end if;
  end if;

  if pg_catalog.length(coalesce(p_order->>'access_token','')) < 20
     or pg_catalog.length(coalesce(p_order->>'delivery_otp','')) <> 4 then
    raise exception 'Invalid order credentials' using errcode = '22023';
  end if;

  -- Validate every line before taking locks. Prices and add-on snapshots are
  -- supplied only by the trusted server; browser roles cannot execute this RPC.
  for v_item in select value from pg_catalog.jsonb_array_elements(p_items)
  loop
    v_product_id := nullif(v_item->>'product_id','')::bigint;
    v_quantity := nullif(v_item->>'quantity','')::integer;
    v_variant_id := nullif(v_item->>'variant_id','')::bigint;
    v_unit_price := nullif(v_item->>'unit_price','')::numeric(10,2);

    if v_product_id is null or v_quantity is null or v_quantity < 1 or v_quantity > 20
       or v_unit_price is null or v_unit_price < 0
       or pg_catalog.length(coalesce(v_item->>'product_name','')) = 0 then
      raise exception 'Invalid order line' using errcode = '22023';
    end if;

    select * into v_product
      from public.products
     where id = v_product_id;
    if not found or not v_product.is_available then
      raise exception 'An item is currently unavailable' using errcode = 'P0001';
    end if;

    if v_variant_id is not null then
      if v_product.is_pack or not exists (
        select 1 from public.product_variants pv
         where pv.id = v_variant_id
           and pv.product_id = v_product_id
           and pv.is_available
      ) then
        raise exception 'Invalid or unavailable product variant' using errcode = '22023';
      end if;
    elsif not coalesce(v_product.is_pack,false) and exists (
      select 1 from public.product_variants pv
       where pv.product_id = v_product_id and pv.is_available
    ) then
      raise exception 'Please choose an available size for an item' using errcode = '22023';
    end if;

    if coalesce(v_product.is_pack,false) then
      select count(*) into v_component_count
        from public.pack_items pi
       where pi.pack_id = v_product_id;
      if v_component_count = 0 then
        raise exception 'This pack is not available' using errcode = 'P0001';
      end if;

      if exists (
        select 1
          from public.pack_items pi
          left join public.products cp on cp.id = pi.product_id
          left join public.product_variants cv on cv.id = pi.variant_id
         where pi.pack_id = v_product_id
           and (
             pi.quantity is null or pi.quantity <= 0
             or cp.id is null or not cp.is_available or coalesce(cp.is_pack,false)
             or (pi.variant_id is not null and
                 (cv.id is null or cv.product_id <> pi.product_id or not cv.is_available))
             or (pi.variant_id is null and exists (
                 select 1 from public.product_variants pv
                  where pv.product_id = pi.product_id and pv.is_available
             ))
           )
      ) then
        raise exception 'An item of this pack is currently unavailable' using errcode = 'P0001';
      end if;
    end if;
  end loop;

  -- Lock variant rows first, then parent product rows. Updating a variant's
  -- stock fires the parent-stock sync trigger, which locks the product row;
  -- this order matches that trigger and avoids variant-edit vs checkout deadlocks.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li where li.variant_id is not null
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
       where pi.variant_id is not null
    )
    select distinct variant_id, product_id
      from raw_demand
     order by variant_id, product_id
  loop
    select is_available into v_variant_available
      from public.product_variants
     where id = r.variant_id and product_id = r.product_id
     for update;
    if not found or not coalesce(v_variant_available,false) then
      raise exception 'Unknown or unavailable stock variant % for product %',
        r.variant_id, r.product_id using errcode = 'P0001';
    end if;
  end loop;

  -- Parent product rows follow in one global ascending product-id order.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
    )
    select distinct product_id from raw_demand order by product_id
  loop
    select * into v_product from public.products where id = r.product_id for update;
    if not found or not v_product.is_available then
      raise exception 'Unknown or unavailable stock product %', r.product_id using errcode = 'P0001';
    end if;
  end loop;

  -- Aggregate duplicate demand across direct lines and every Pack component,
  -- then verify the now-locked stock buckets before creating any order row.
  for r in
    with line_items as materialized (
      select x.product_id, x.variant_id, x.quantity
        from pg_catalog.jsonb_to_recordset(p_items)
          as x(product_id bigint, variant_id bigint, quantity integer)
    ),
    raw_demand as (
      select li.product_id, li.variant_id, li.quantity::bigint as qty
        from line_items li
      union all
      select pi.product_id, pi.variant_id,
             (li.quantity::bigint * pi.quantity::bigint) as qty
        from line_items li
        join public.products pack on pack.id = li.product_id and pack.is_pack
        join public.pack_items pi on pi.pack_id = li.product_id
    )
    select product_id, variant_id, sum(qty)::bigint as qty
      from raw_demand
     group by product_id, variant_id
     order by product_id, coalesce(variant_id,0)
  loop
    if r.qty <= 0 then
      raise exception 'Invalid stock demand' using errcode = '22023';
    end if;
    if r.variant_id is not null then
      select stock into v_stock
        from public.product_variants
       where id = r.variant_id and product_id = r.product_id;
    else
      select stock into v_stock
        from public.products where id = r.product_id;
    end if;
    if v_stock is null or v_stock < r.qty then
      raise exception 'Insufficient stock for product %', r.product_id using errcode = 'P0001';
    end if;
  end loop;

  insert into public.orders (
    order_type, status, table_number, customer_name, customer_phone,
    delivery_address, delivery_lat, delivery_lng, notes, payment_method,
    subtotal, delivery_fee, total, access_token, delivery_otp
  ) values (
    v_order_type::public.order_type, 'pending'::public.order_status,
    case when v_order_type='dine_in' then v_table_number else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'customer_name'),100) else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'customer_phone'),30) else null end,
    case when v_order_type='delivery' then pg_catalog.left(pg_catalog.btrim(p_order->>'delivery_address'),300) else null end,
    nullif(p_order->>'delivery_lat','')::double precision,
    nullif(p_order->>'delivery_lng','')::double precision,
    nullif(pg_catalog.left(coalesce(p_order->>'notes',''),500),''),
    'cash'::public.payment_method,
    coalesce(nullif(p_order->>'subtotal','')::numeric,0),
    coalesce(nullif(p_order->>'delivery_fee','')::numeric,0),
    coalesce(nullif(p_order->>'total','')::numeric,0),
    p_order->>'access_token',
    p_order->>'delivery_otp'
  ) returning * into v_order;

  -- Insert each line inside this same transaction. For Packs, ignore any
  -- caller-provided component JSON and snapshot the current authoritative
  -- pack_items composition directly from the database.
  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_items) with ordinality as x(value, ord)
    order by ord
  loop
    v_product_id := (v_item->>'product_id')::bigint;
    v_quantity := (v_item->>'quantity')::integer;
    v_variant_id := nullif(v_item->>'variant_id','')::bigint;
    select * into v_product from public.products where id = v_product_id;

    v_components := null;
    v_pack_contents := null;
    if coalesce(v_product.is_pack,false) then
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'product_id', cp.id,
          'variant_id', pi.variant_id,
          'quantity', pi.quantity,
          'component_name', pg_catalog.left(cp.name,80),
          'variant_name', case when cv.id is null then null else pg_catalog.left(cv.name,40) end
        ) order by pi.product_id, coalesce(pi.variant_id,0)
      ) into v_components
      from public.pack_items pi
      join public.products cp on cp.id = pi.product_id
      left join public.product_variants cv on cv.id = pi.variant_id
      where pi.pack_id = v_product_id;

      select pg_catalog.left(pg_catalog.string_agg(
        (x->>'quantity') || '× ' || (x->>'component_name') ||
        case when nullif(x->>'variant_name','') is null then '' else ' (' || (x->>'variant_name') || ')' end,
        ', ' order by ord
      ),500)
      into v_pack_contents
      from pg_catalog.jsonb_array_elements(v_components) with ordinality as e(x,ord);
    end if;

    insert into public.order_items (
      order_id, product_id, product_name, unit_price, quantity,
      sauces, supplements, variant_id, variant_name, pack_contents, pack_components
    ) values (
      v_order.id,
      v_product_id,
      pg_catalog.left(v_item->>'product_name',200),
      (v_item->>'unit_price')::numeric(10,2),
      v_quantity,
      coalesce(v_item->'sauces','[]'::jsonb),
      coalesce(v_item->'supplements','[]'::jsonb),
      v_variant_id,
      nullif(pg_catalog.left(v_item->>'variant_name',80),''),
      v_pack_contents,
      v_components
    ) returning * into v_saved_item;

    v_items_result := v_items_result || pg_catalog.jsonb_build_array(pg_catalog.to_jsonb(v_saved_item));
  end loop;

  select * into v_order from public.orders where id = v_order.id;
  return pg_catalog.jsonb_build_object(
    'order', pg_catalog.to_jsonb(v_order),
    'items', v_items_result
  );
end;
$$;

-- Restore every stock bucket under the same global lock order as checkout:
-- variant rows first, then parent product rows. Variant stock sync triggers
-- update the parent product, so this prevents cancel-vs-checkout lock inversion.
create or replace function public.restore_order_stock(
  p_order_id bigint,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $restore_stock$
declare
  r record;
  component record;
  claimed bigint;
  restore_quantity integer;
  affected integer;
  note_text text;
  locked_id bigint;
begin
  update public.orders
     set stock_restored_at = pg_catalog.now()
   where id = p_order_id and stock_restored_at is null
  returning id into claimed;

  if claimed is null then
    return false;
  end if;

  -- Pre-lock all variant stock rows in ascending id order before any parent
  -- product row can be touched by the variant-to-parent stock sync trigger.
  for r in
    with stock_rows as (
      select oi.product_id, oi.variant_id
        from public.order_items oi
       where oi.order_id = p_order_id and oi.product_id is not null
      union all
      select c.product_id, c.variant_id
        from public.order_items oi
        cross join lateral pg_catalog.jsonb_to_recordset(oi.pack_components)
          as c(product_id bigint, variant_id bigint, quantity integer)
       where oi.order_id = p_order_id and oi.pack_components is not null
    )
    select distinct variant_id, product_id
      from stock_rows
     where variant_id is not null
     order by variant_id, product_id
  loop
    select id into locked_id
      from public.product_variants
     where id = r.variant_id and product_id = r.product_id
     for update;
    if not found then
      raise exception 'Could not lock product % variant % while restoring order %',
        r.product_id, r.variant_id, p_order_id;
    end if;
  end loop;

  -- Parent product rows follow in one global ascending product-id order.
  for r in
    with stock_rows as (
      select oi.product_id
        from public.order_items oi
       where oi.order_id = p_order_id and oi.product_id is not null
      union all
      select c.product_id
        from public.order_items oi
        cross join lateral pg_catalog.jsonb_to_recordset(oi.pack_components)
          as c(product_id bigint, variant_id bigint, quantity integer)
       where oi.order_id = p_order_id and oi.pack_components is not null
    )
    select distinct product_id
      from stock_rows
     order by product_id
  loop
    select id into locked_id
      from public.products
     where id = r.product_id
     for update;
    if not found then
      raise exception 'Could not lock product % while restoring order %',
        r.product_id, p_order_id;
    end if;
  end loop;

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

    -- Legacy orders have NULL snapshots: restore only their original SKU.
    if r.pack_components is not null then
      for component in
        select x.product_id, x.variant_id, x.quantity
          from pg_catalog.jsonb_to_recordset(r.pack_components)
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
$restore_stock$;

revoke all on function public.create_order_with_items(jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.create_order_with_items(jsonb,jsonb) to service_role;
revoke all on function public.replace_pack_items(bigint,jsonb)
  from public, anon, authenticated;
grant execute on function public.replace_pack_items(bigint,jsonb) to service_role;

commit;
