-- Atomic manager inventory adjustments. The row update and movement log
-- commit or roll back together; variant rows are locked before their parent
-- product row is touched by the existing stock-sync trigger.
begin;

create or replace function public.adjust_inventory_stock(
  p_product_id bigint,
  p_variant_id bigint,
  p_delta integer,
  p_reason text,
  p_notes text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $adjust_inventory$
declare
  v_current integer;
  v_new integer;
  v_actual integer;
  v_reason public.inventory_reason;
  v_log public.inventory_logs%rowtype;
  v_parent bigint;
begin
  if p_product_id is null or p_product_id <= 0
     or p_delta is null or p_delta = 0
     or p_delta < -100000 or p_delta > 100000 then
    raise exception 'Invalid inventory adjustment' using errcode = '22023';
  end if;

  begin
    v_reason := coalesce(nullif(p_reason, ''), 'correction')::public.inventory_reason;
  exception when invalid_text_representation then
    raise exception 'Invalid inventory movement reason' using errcode = '22023';
  end;

  if p_variant_id is not null then
    select product_id, stock into v_parent, v_current
      from public.product_variants
     where id = p_variant_id
     for update;
    if not found or v_parent <> p_product_id then
      raise exception 'Size not found for this product' using errcode = 'P0002';
    end if;

    v_new := greatest(0, v_current + p_delta);
    if v_new > 1000000 then
      raise exception 'Stock exceeds supported maximum' using errcode = '22023';
    end if;
    v_actual := v_new - v_current;
    if v_actual = 0 then
      raise exception 'Adjustment does not change stock' using errcode = '22023';
    end if;

    update public.product_variants set stock = v_new where id = p_variant_id;
  else
    select stock into v_current
      from public.products
     where id = p_product_id
     for update;
    if not found then
      raise exception 'Product not found' using errcode = 'P0002';
    end if;

    if exists (
      select 1 from public.product_variants where product_id = p_product_id
    ) then
      raise exception 'This product has sizes; adjust a size instead' using errcode = '22023';
    end if;

    v_new := greatest(0, v_current + p_delta);
    if v_new > 1000000 then
      raise exception 'Stock exceeds supported maximum' using errcode = '22023';
    end if;
    v_actual := v_new - v_current;
    if v_actual = 0 then
      raise exception 'Adjustment does not change stock' using errcode = '22023';
    end if;

    update public.products set stock = v_new where id = p_product_id;
  end if;

  insert into public.inventory_logs
    (product_id, variant_id, change, reason, notes, created_by)
  values
    (p_product_id, p_variant_id, v_actual, v_reason,
     nullif(left(coalesce(p_notes, ''), 300), ''), p_actor_id)
  returning * into v_log;

  return pg_catalog.jsonb_build_object(
    'log', pg_catalog.to_jsonb(v_log),
    'stock', v_new,
    'change', v_actual
  );
end;
$adjust_inventory$;

-- Absolute stock edits (product/variant forms) are serialized by the same
-- stock row lock and write their inventory log in the adjustment transaction.
create or replace function public.set_inventory_stock(
  p_product_id bigint,
  p_variant_id bigint,
  p_target_stock integer,
  p_reason text,
  p_notes text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $set_inventory$
declare
  v_current integer;
  v_parent bigint;
begin
  if p_product_id is null or p_product_id <= 0
     or p_target_stock is null or p_target_stock < 0 or p_target_stock > 1000000 then
    raise exception 'Invalid target stock' using errcode = '22023';
  end if;

  if p_variant_id is not null then
    select product_id, stock into v_parent, v_current
      from public.product_variants
     where id = p_variant_id
     for update;
    if not found or v_parent <> p_product_id then
      raise exception 'Size not found for this product' using errcode = 'P0002';
    end if;
  else
    select stock into v_current
      from public.products
     where id = p_product_id
     for update;
    if not found then
      raise exception 'Product not found' using errcode = 'P0002';
    end if;
    if exists (
      select 1 from public.product_variants where product_id = p_product_id
    ) then
      raise exception 'This product has sizes; adjust a size instead' using errcode = '22023';
    end if;
  end if;

  if v_current = p_target_stock then
    return pg_catalog.jsonb_build_object('stock', v_current, 'change', 0, 'log', null);
  end if;

  return public.adjust_inventory_stock(
    p_product_id,
    p_variant_id,
    p_target_stock - v_current,
    coalesce(nullif(p_reason, ''), 'correction'),
    p_notes,
    p_actor_id
  );
end;
$set_inventory$;

revoke all on function public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)
  from public, anon, authenticated;
grant execute on function public.set_inventory_stock(bigint,bigint,integer,text,text,uuid)
  to service_role;

revoke all on function public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)
  from public, anon, authenticated;
grant execute on function public.adjust_inventory_stock(bigint,bigint,integer,text,text,uuid)
  to service_role;

commit;
