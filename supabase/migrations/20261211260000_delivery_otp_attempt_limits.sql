-- Require a customer delivery OTP and cap guesses in the database, not only
-- in per-instance middleware. The row lock makes attempts global and atomic.
begin;

alter table public.orders
  add column if not exists delivery_otp_attempts integer not null default 0,
  add column if not exists delivery_otp_locked_until timestamptz;

do $otp_constraint$
begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
     where conrelid = 'public.orders'::regclass
       and conname = 'orders_delivery_otp_attempts_nonnegative'
  ) then
    alter table public.orders
      add constraint orders_delivery_otp_attempts_nonnegative
      check (delivery_otp_attempts >= 0);
  end if;
end
$otp_constraint$;

create or replace function public.complete_delivery_with_otp(
  p_order_id bigint,
  p_driver_id uuid,
  p_otp text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $complete_delivery$
declare
  v_order public.orders%rowtype;
  v_now timestamptz := pg_catalog.now();
  v_attempts integer;
begin
  select * into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found
     or v_order.order_type <> 'delivery'::public.order_type
     or v_order.status <> 'out_for_delivery'::public.order_status
     or v_order.delivery_status <> 'on_the_way'::public.delivery_status
     or v_order.driver_id is distinct from p_driver_id then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'state_changed');
  end if;

  if v_order.delivery_otp_locked_until is not null
     and v_order.delivery_otp_locked_until > v_now then
    return pg_catalog.jsonb_build_object(
      'ok', false,
      'reason', 'locked',
      'retry_after', pg_catalog.ceil(pg_catalog.extract(epoch from (v_order.delivery_otp_locked_until - v_now)))::integer
    );
  end if;

  -- Missing or malformed legacy codes fail closed; never treat NULL as success.
  if v_order.delivery_otp is null or v_order.delivery_otp !~ '^[0-9]{4}$' then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'otp_unavailable');
  end if;

  if p_otp is null or p_otp !~ '^[0-9]{4}$' or p_otp <> v_order.delivery_otp then
    v_attempts := coalesce(v_order.delivery_otp_attempts, 0) + 1;
    update public.orders
       set delivery_otp_attempts = v_attempts,
           delivery_otp_locked_until = case
             when v_attempts >= 5 then v_now + interval '15 minutes'
             else null
           end
     where id = p_order_id;

    return pg_catalog.jsonb_build_object(
      'ok', false,
      'reason', case when v_attempts >= 5 then 'locked' else 'invalid_otp' end,
      'attempts_remaining', pg_catalog.greatest(0, 5 - v_attempts)
    );
  end if;

  update public.orders
     set status = 'completed'::public.order_status,
         delivery_status = 'delivered'::public.delivery_status,
         delivered_at = v_now,
         delivery_otp_attempts = 0,
         delivery_otp_locked_until = null
   where id = p_order_id
  returning * into v_order;

  return pg_catalog.jsonb_build_object(
    'ok', true,
    'order', pg_catalog.to_jsonb(v_order)
  );
end;
$complete_delivery$;

revoke all on function public.complete_delivery_with_otp(bigint, uuid, text)
  from public, anon, authenticated;
grant execute on function public.complete_delivery_with_otp(bigint, uuid, text)
  to service_role;

commit;
