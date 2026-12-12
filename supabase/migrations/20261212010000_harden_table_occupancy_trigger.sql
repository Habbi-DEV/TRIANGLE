-- Harden the legacy occupancy trigger function used by orders.
-- It is SECURITY DEFINER because it updates tables from an orders trigger;
-- pin its search_path to empty and schema-qualify every relation.
begin;

create or replace function public.sync_table_occupancy()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT'
     and new.order_type = 'dine_in'
     and new.table_number is not null then
    update public.tables
       set status = 'occupied'
     where table_number = new.table_number;
  end if;

  if tg_op = 'UPDATE'
     and new.status in ('completed', 'cancelled')
     and old.status not in ('completed', 'cancelled')
     and new.table_number is not null then
    update public.tables
       set status = 'available'
     where table_number = new.table_number;
  end if;

  return null;
end
$function$;

revoke all on function public.sync_table_occupancy() from public, anon, authenticated;
grant execute on function public.sync_table_occupancy() to service_role;

commit;
