-- Profile status is read by the signed-in owner, but all profile writes
-- (including driver online status) must pass through trusted server routes.
-- This prevents a browser from changing arbitrary profile columns via the
-- broad profiles_update_own policy. service_role remains the API write path.
begin;

revoke update on table public.profiles from public, anon, authenticated;
grant update on table public.profiles to service_role;

-- Fail fast if the API role lost its write path or browser roles retain one.
do $$
begin
  if has_table_privilege('anon', 'public.profiles', 'UPDATE')
     or has_table_privilege('authenticated', 'public.profiles', 'UPDATE') then
    raise exception 'anon/authenticated must not update profiles directly';
  end if;
  if not has_table_privilege('service_role', 'public.profiles', 'UPDATE') then
    raise exception 'service_role must retain profile UPDATE for trusted APIs';
  end if;
  if not has_table_privilege('authenticated', 'public.profiles', 'SELECT') then
    raise exception 'authenticated must retain profile SELECT';
  end if;
end $$;

commit;
