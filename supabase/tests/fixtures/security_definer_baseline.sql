-- Disposable PostgreSQL fixture for function hardening tests.
do $$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname='supabase_admin') then create role supabase_admin nologin; end if;
end $$;

create schema if not exists auth;
create schema if not exists storage;
create schema if not exists graphql;
create schema if not exists graphql_public;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create or replace function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;

create type public.user_role as enum ('admin','cashier','kitchen','delivery_driver','pending');
create table public.profiles (id uuid primary key, role public.user_role not null);

-- Reproduce PostgreSQL's default PUBLIC EXECUTE grant globally, plus the
-- explicit Supabase API-role grants configured for this schema.
alter default privileges for role postgres
  grant execute on functions to public;
alter default privileges for role supabase_admin
  grant execute on functions to public;
alter default privileges for role postgres in schema public
  grant execute on functions to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema public
  grant execute on functions to anon, authenticated, service_role;

-- Model Supabase's existing explicit API-role defaults in adjacent schemas.
alter default privileges for role postgres in schema storage
  grant execute on functions to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema graphql
  grant execute on functions to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema graphql_public
  grant execute on functions to anon, authenticated, service_role;

create function public.current_user_role() returns public.user_role language sql stable security definer set search_path=public as $$ select p.role from public.profiles p where p.id=auth.uid() $$;
create function public.decrement_product_stock() returns trigger language plpgsql security definer set search_path=public as $$ begin return null; end $$;
create function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$ begin return new; end $$;
create function public.is_admin() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin') $$;
create function public.is_driver() returns boolean language sql stable security definer set search_path=public as $$ select public.current_user_role()='delivery_driver' $$;
create function public.is_staff() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role in ('admin','cashier','kitchen','delivery_driver')) $$;
create function public.prevent_self_role_escalation() returns trigger language plpgsql security definer set search_path=public as $$ begin if new.role is distinct from old.role and not public.is_admin() and auth.role() is distinct from 'service_role' then new.role:=old.role; end if; return new; end $$;
create function public.recalc_order_totals() returns trigger language plpgsql security definer set search_path=public as $$ begin return null; end $$;
create function public.restore_order_stock(bigint,text) returns boolean language sql security definer set search_path=public as $$ select false $$;
create function public.sync_product_stock_from_variants() returns trigger language plpgsql security definer set search_path=public as $$ begin return null; end $$;
create function public.sync_table_occupancy() returns trigger language plpgsql security definer set search_path=public as $$ begin return null; end $$;
create function public.guard_delivery_transition() returns trigger language plpgsql set search_path=public as $$ begin return new; end $$;
