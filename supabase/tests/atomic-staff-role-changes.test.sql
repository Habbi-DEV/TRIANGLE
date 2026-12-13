\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role; end if;
end
$roles$;

create type public.user_role as enum ('admin','cashier','kitchen','delivery_driver','pending');
create table public.profiles (
  id uuid primary key,
  email text not null,
  full_name text,
  role public.user_role not null,
  created_at timestamptz not null default now()
);

\ir ../migrations/20261211280000_atomic_staff_role_changes.sql

insert into public.profiles(id,email,full_name,role) values
 ('00000000-0000-0000-0000-000000000001','admin-a@example.test','Admin A','admin'),
 ('00000000-0000-0000-0000-000000000002','admin-b@example.test','Admin B','admin'),
 ('00000000-0000-0000-0000-000000000003','cashier@example.test','Cashier','cashier');

do $roles_test$
declare
  result jsonb;
begin
  result := public.set_staff_role(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    'cashier'
  );
  if result->>'role' <> 'cashier' then
    raise exception 'First admin role change did not succeed: %', result;
  end if;

  -- A request that was authorized before the first demotion must be rejected
  -- when it acquires the advisory lock and rechecks its now-demoted actor.
  begin
    perform public.set_staff_role(
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000001',
      'cashier'
    );
    raise exception 'A demoted actor must not be allowed to change roles';
  exception when sqlstate '42501' then null;
  end;

  if (select count(*) from public.profiles where role='admin') <> 1 then
    raise exception 'Role changes must preserve one administrator';
  end if;

  begin
    perform public.set_staff_role(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000001',
      'cashier'
    );
    raise exception 'Self role changes must be rejected';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.set_staff_role(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000003',
      'superadmin'
    );
    raise exception 'Unknown roles must be rejected';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.set_staff_role(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000099',
      'cashier'
    );
    raise exception 'Missing target profiles must be rejected';
  exception when sqlstate 'P0002' then null;
  end;
end
$roles_test$;

do $acl$
begin
  if has_function_privilege('anon','public.set_staff_role(uuid,uuid,text)','EXECUTE') then
    raise exception 'anon must not execute staff role RPC';
  end if;
  if has_function_privilege('authenticated','public.set_staff_role(uuid,uuid,text)','EXECUTE') then
    raise exception 'authenticated must not execute staff role RPC';
  end if;
  if not has_function_privilege('service_role','public.set_staff_role(uuid,uuid,text)','EXECUTE') then
    raise exception 'service_role must execute staff role RPC';
  end if;
end
$acl$;

select 'atomic staff role change regression tests passed' as result;
