-- Disposable PostgreSQL regression tests for delivery OTP enforcement and lockout.
\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role; end if;
end
$roles$;

create type public.order_type as enum ('delivery','takeaway','dine_in');
create type public.order_status as enum ('pending','confirmed','preparing','ready','out_for_delivery','completed','cancelled');
create type public.delivery_status as enum ('unassigned','accepted','picked_up','on_the_way','delivered','cancelled');

create table public.orders (
  id bigint primary key,
  order_type public.order_type not null,
  status public.order_status not null,
  delivery_status public.delivery_status not null,
  driver_id uuid,
  delivery_otp text,
  delivered_at timestamptz
);

\ir ../migrations/20261211260000_delivery_otp_attempt_limits.sql

insert into public.orders(id,order_type,status,delivery_status,driver_id,delivery_otp)
values
  (1,'delivery','out_for_delivery','on_the_way','00000000-0000-0000-0000-000000000001','1234'),
  (2,'delivery','out_for_delivery','on_the_way','00000000-0000-0000-0000-000000000001',null),
  (3,'delivery','out_for_delivery','on_the_way','00000000-0000-0000-0000-000000000001','9876');

do $otp_security$
declare
  result jsonb;
  driver uuid := '00000000-0000-0000-0000-000000000001';
  other_driver uuid := '00000000-0000-0000-0000-000000000002';
  attempt integer;
begin
  -- Four wrong guesses remain rejected without completing the delivery.
  for attempt in 1..4 loop
    result := public.complete_delivery_with_otp(1, driver, '0000');
    if result->>'reason' <> 'invalid_otp' then
      raise exception 'Wrong OTP attempt % was not rejected as invalid: %', attempt, result;
    end if;
  end loop;

  -- The fifth wrong guess locks the order for fifteen minutes.
  result := public.complete_delivery_with_otp(1, driver, '0000');
  if result->>'reason' <> 'locked' then
    raise exception 'Fifth wrong OTP attempt must lock the order: %', result;
  end if;
  if (select delivery_otp_attempts from public.orders where id=1) <> 5 then
    raise exception 'OTP attempt counter did not persist';
  end if;
  if (select delivery_otp_locked_until from public.orders where id=1) <= now() then
    raise exception 'OTP lockout expiry was not set';
  end if;

  result := public.complete_delivery_with_otp(1, driver, '1234');
  if result->>'reason' <> 'locked' then
    raise exception 'Correct OTP must not bypass an active lockout: %', result;
  end if;

  -- Simulate expiry without waiting fifteen minutes, then complete with the
  -- correct code. The RPC performs the state transition atomically.
  update public.orders
     set delivery_otp_locked_until = now() - interval '1 second'
   where id=1;
  result := public.complete_delivery_with_otp(1, driver, '1234');
  if result->>'ok' <> 'true' then
    raise exception 'Correct OTP after lockout expiry should complete delivery: %', result;
  end if;
  if (select status from public.orders where id=1) <> 'completed'::public.order_status
     or (select delivery_status from public.orders where id=1) <> 'delivered'::public.delivery_status
     or (select delivered_at from public.orders where id=1) is null then
    raise exception 'Successful OTP did not complete the delivery state';
  end if;
  if (select delivery_otp_attempts from public.orders where id=1) <> 0
     or (select delivery_otp_locked_until from public.orders where id=1) is not null then
    raise exception 'Successful OTP did not reset the lockout state';
  end if;

  -- A legacy delivery without an OTP fails closed and remains unchanged.
  result := public.complete_delivery_with_otp(2, driver, '1234');
  if result->>'reason' <> 'otp_unavailable' then
    raise exception 'NULL OTP must fail closed: %', result;
  end if;
  if (select delivery_status from public.orders where id=2) <> 'on_the_way'::public.delivery_status then
    raise exception 'Missing OTP unexpectedly completed a delivery';
  end if;

  -- A different driver cannot validate or consume the assigned driver's OTP.
  result := public.complete_delivery_with_otp(3, other_driver, '9876');
  if result->>'reason' <> 'state_changed' then
    raise exception 'Wrong driver must not complete delivery: %', result;
  end if;
  if (select delivery_otp_attempts from public.orders where id=3) <> 0 then
    raise exception 'Wrong driver modified the OTP attempt counter';
  end if;
end
$otp_security$;

do $otp_acl$
begin
  if has_function_privilege('anon','public.complete_delivery_with_otp(bigint,uuid,text)','EXECUTE') then
    raise exception 'anon must not execute delivery OTP RPC';
  end if;
  if has_function_privilege('authenticated','public.complete_delivery_with_otp(bigint,uuid,text)','EXECUTE') then
    raise exception 'authenticated must not execute delivery OTP RPC';
  end if;
  if not has_function_privilege('service_role','public.complete_delivery_with_otp(bigint,uuid,text)','EXECUTE') then
    raise exception 'service_role must execute delivery OTP RPC';
  end if;
end
$otp_acl$;

select 'delivery OTP security regression tests passed' as result;
