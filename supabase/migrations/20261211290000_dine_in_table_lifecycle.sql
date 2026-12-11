-- Keep dine-in table occupancy synchronized with order lifecycle in PostgreSQL.
-- The deferred trigger runs after stock locks/reservations in the checkout transaction,
-- so checkout and cancellation use a consistent stock -> table lock order.
begin;

do $preflight$
begin
  if exists (
    select 1 from public.orders
     where order_type='dine_in'
       and status in ('pending','confirmed','preparing','ready','out_for_delivery')
     group by table_number having count(*) > 1
  ) then
    raise exception 'Cannot enforce one active dine-in order per table: duplicate active orders exist';
  end if;
end
$preflight$;

create unique index if not exists orders_one_active_dine_in_per_table
  on public.orders(table_number)
  where order_type='dine_in'
    and table_number is not null
    and status in ('pending','confirmed','preparing','ready','out_for_delivery');

create or replace function public.guard_table_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.orders o
     where o.order_type='dine_in'
       and o.table_number=old.table_number
       and o.status in ('pending','confirmed','preparing','ready','out_for_delivery')
  ) then
    if tg_op='DELETE'
       or new.table_number is distinct from old.table_number
       or (new.status is distinct from old.status and new.status <> 'occupied') then
      raise exception 'Table has an active dine-in order' using errcode='P0001';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists guard_table_mutation on public.tables;
create trigger guard_table_mutation
before update or delete on public.tables
for each row execute function public.guard_table_mutation();

create or replace function public.sync_dine_in_table_state()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_table_number integer;
  v_table_status public.table_status;
  v_active_count integer;
  v_numbers integer[];
begin
  if tg_op='INSERT' then
    if new.order_type <> 'dine_in' or new.table_number is null then return null; end if;
    v_numbers := array[new.table_number];
  elsif tg_op='DELETE' then
    if old.order_type <> 'dine_in' or old.table_number is null then return null; end if;
    v_numbers := array[old.table_number];
  else
    v_numbers := array[]::integer[];
    if old.order_type='dine_in' and old.table_number is not null then
      v_numbers := array_append(v_numbers, old.table_number);
    end if;
    if new.order_type='dine_in' and new.table_number is not null
       and not (new.table_number = any(v_numbers)) then
      v_numbers := array_append(v_numbers, new.table_number);
    end if;
    if coalesce(array_length(v_numbers,1),0)=0 then return null; end if;
  end if;

  foreach v_table_number in array v_numbers loop
    select status into v_table_status
      from public.tables where table_number=v_table_number
      for update;
    if not found then
      if tg_op='INSERT' or exists (
        select 1 from public.orders o where o.order_type='dine_in'
          and o.table_number=v_table_number
          and o.status in ('pending','confirmed','preparing','ready','out_for_delivery')
      ) then
        raise exception 'Dine-in table % does not exist', v_table_number using errcode='P0001';
      end if;
      continue;
    end if;

    select count(*) into v_active_count
      from public.orders o
     where o.order_type='dine_in'
       and o.table_number=v_table_number
       and o.status in ('pending','confirmed','preparing','ready','out_for_delivery');

    if v_active_count > 1 then
      raise exception 'Table % already has an active order', v_table_number using errcode='23505';
    end if;

    if tg_op='INSERT' and v_table_status <> 'available' then
      raise exception 'Table % is not available', v_table_number using errcode='P0001';
    end if;

    if v_active_count=1 then
      if v_table_status not in ('available','occupied') then
        raise exception 'Table % is reserved or unavailable', v_table_number using errcode='P0001';
      end if;
      update public.tables set status='occupied' where table_number=v_table_number;
    elsif v_table_status='occupied' then
      update public.tables set status='available' where table_number=v_table_number;
    end if;
  end loop;
  return null;
end;
$$;

drop trigger if exists sync_dine_in_table_state on public.orders;
create constraint trigger sync_dine_in_table_state
after insert or update or delete on public.orders
deferrable initially deferred
for each row execute function public.sync_dine_in_table_state();

commit;
