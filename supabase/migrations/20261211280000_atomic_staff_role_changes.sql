-- Serialize role changes so concurrent administrators cannot demote one
-- another based on stale administrator counts or stale actor roles.
begin;

create or replace function public.set_staff_role(
  p_actor_id uuid,
  p_target_id uuid,
  p_new_role text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $set_staff_role$
declare
  v_actor_role public.user_role;
  v_target public.profiles%rowtype;
  v_admin_count bigint;
  v_new_role public.user_role;
begin
  if p_actor_id is null or p_target_id is null or p_actor_id = p_target_id or p_new_role is null then
    raise exception 'Invalid actor or target' using errcode = '22023';
  end if;

  begin
    v_new_role := p_new_role::public.user_role;
  exception when invalid_text_representation then
    raise exception 'Invalid staff role' using errcode = '22023';
  end;

  if v_new_role not in ('admin','cashier','kitchen','delivery_driver','pending') then
    raise exception 'Role is not assignable' using errcode = '22023';
  end if;

  -- All role changes take this same transaction-scoped lock. The actor role
  -- is re-read only after waiting, so a concurrent demotion invalidates a
  -- second in-flight request from that now-demoted administrator.
  perform pg_catalog.pg_advisory_xact_lock(72100321::bigint);

  select role into v_actor_role
    from public.profiles
   where id = p_actor_id
   for update;
  if not found or v_actor_role <> 'admin'::public.user_role then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  select * into v_target
    from public.profiles
   where id = p_target_id
   for update;
  if not found then
    raise exception 'Target profile not found' using errcode = 'P0002';
  end if;

  if v_target.role = 'admin'::public.user_role
     and v_new_role <> 'admin'::public.user_role then
    select count(*) into v_admin_count
      from public.profiles
     where role = 'admin'::public.user_role;
    if v_admin_count <= 1 then
      raise exception 'Cannot demote the last admin' using errcode = 'P0001';
    end if;
  end if;

  update public.profiles
     set role = v_new_role
   where id = p_target_id
  returning * into v_target;

  return pg_catalog.jsonb_build_object(
    'id', v_target.id,
    'email', v_target.email,
    'full_name', v_target.full_name,
    'role', v_target.role,
    'created_at', v_target.created_at
  );
end;
$set_staff_role$;

revoke all on function public.set_staff_role(uuid,uuid,text)
  from public, anon, authenticated;
grant execute on function public.set_staff_role(uuid,uuid,text)
  to service_role;

commit;
