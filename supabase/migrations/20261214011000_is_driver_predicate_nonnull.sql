-- Make the driver role predicate return a strict boolean for users without a profile.
-- NULL is treated as false by RLS, but a NULL result is ambiguous for RPC callers
-- and regression tests. Keep the SECURITY DEFINER boundary and empty search_path.
begin;

create or replace function public.is_driver()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(public.current_user_role() = 'delivery_driver', false);
$function$;

-- Preserve the existing least-privilege execute grants:
-- authenticated and service_role only; anon/public remain revoked.
commit;
