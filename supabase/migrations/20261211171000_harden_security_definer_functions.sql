-- Harden SECURITY DEFINER functions and the delivery transition trigger in public.
-- Application object references are schema-qualified. An empty search_path
-- prevents implicit name lookup from resolving attacker-controlled objects.

begin;

alter function public.current_user_role() set search_path = '';
alter function public.decrement_product_stock() set search_path = '';
alter function public.handle_new_user() set search_path = '';
alter function public.is_admin() set search_path = '';
alter function public.is_driver() set search_path = '';
alter function public.is_staff() set search_path = '';
alter function public.prevent_self_role_escalation() set search_path = '';
alter function public.recalc_order_totals() set search_path = '';
alter function public.restore_order_stock(bigint, text) set search_path = '';
alter function public.sync_product_stock_from_variants() set search_path = '';
alter function public.sync_table_occupancy() set search_path = '';

-- This trigger function is SECURITY INVOKER, but still pin its path as flagged
-- by Supabase Security Advisor. It uses only built-ins and NEW/OLD records.
alter function public.guard_delivery_transition() set search_path = '';

-- is_driver() is an authenticated-user helper, not a public/anonymous RPC.
revoke execute on function public.is_driver() from public, anon;
grant execute on function public.is_driver() to authenticated, service_role;

-- Future public functions must receive explicit client grants.
-- Keep service_role's existing default EXECUTE grant intact.
alter default privileges for role postgres in schema public
  revoke execute on functions from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke execute on functions from anon, authenticated;

commit;
