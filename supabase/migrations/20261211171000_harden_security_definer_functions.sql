-- Harden SECURITY DEFINER functions and the delivery transition trigger.
-- All non-system objects are explicitly schema-qualified.

begin;

-- The role helper must schema-qualify auth.uid() because search_path is empty.
create or replace function public.current_user_role()
returns public.user_role
language sql
stable
security definer
set search_path = ''
as $function$
  select p.role
  from public.profiles as p
  where p.id = auth.uid();
$function$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles as p
    where p.id = auth.uid()
      and p.role = 'admin'
  );
$function$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.profiles as p
    where p.id = auth.uid()
      and p.role in ('admin', 'cashier', 'kitchen', 'delivery_driver')
  );
$function$;

create or replace function public.is_driver()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select public.current_user_role() = 'delivery_driver';
$function$;

-- Trigger function uses auth.role(); schema-qualify it too.
create or replace function public.prevent_self_role_escalation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.role is distinct from old.role
     and not public.is_admin()
     and auth.role() is distinct from 'service_role' then
    new.role := old.role;
  end if;
  return new;
end;
$function$;

alter function public.decrement_product_stock() set search_path = '';
alter function public.handle_new_user() set search_path = '';
alter function public.recalc_order_totals() set search_path = '';
alter function public.restore_order_stock(bigint, text) set search_path = '';
alter function public.sync_product_stock_from_variants() set search_path = '';
alter function public.sync_table_occupancy() set search_path = '';

-- SECURITY INVOKER trigger, flagged by Supabase Security Advisor.
alter function public.guard_delivery_transition() set search_path = '';

-- is_driver() is used by RLS policies for authenticated staff, not anonymous RPC.
revoke execute on function public.is_driver() from public, anon;
grant execute on function public.is_driver() to authenticated, service_role;

-- PostgreSQL grants EXECUTE to PUBLIC by default for newly created functions.
-- Revoke that global default as well as the explicit schema-level API grants.
alter default privileges for role postgres
  revoke execute on functions from public;
alter default privileges for role supabase_admin
  revoke execute on functions from public;

alter default privileges for role postgres in schema public
  revoke execute on functions from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke execute on functions from anon, authenticated;

commit;
