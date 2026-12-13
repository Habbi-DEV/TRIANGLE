-- The deferred table lifecycle trigger is now the single source of truth.
-- Remove the legacy immediate trigger: it marks a table occupied before the
-- deferred trigger validates that the table was available, and it can race
-- with concurrent cancellation/new checkout operations.
begin;

drop trigger if exists trg_orders_occupancy on public.orders;
drop function if exists public.sync_table_occupancy();

commit;
