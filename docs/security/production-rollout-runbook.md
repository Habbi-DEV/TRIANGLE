# TRIANGLE production security rollout runbook

Status: **preparation only**. This document does not authorize a production change.

Project: Supabase `fmndrfsmaggkdvhlddlp`  
Repository: `Habbi-DEV/TRIANGLE`  
Related draft PRs: #6, #7, #8, #9 (includes the profile-write follow-up)

## 1. Current production baseline (read-only audit, 2026-12-11)

The remote migration ledger currently lists only:

- `20260829160437_v11_security_add_pending_role`
- `20260829160458_v11_security_hardening`
- `20260829160511_v11_security_hardening_fix2`

The seven security migrations below are **not** in the remote ledger and have **not** been applied to production:

1. `20261209041700_restrict_public_order_inserts.sql`
2. `20261211170000_revoke_public_truncate.sql`
3. `20261211171000_harden_security_definer_functions.sql`
4. `20261211180000_restrict_order_driver_rls.sql`
5. `20261211190000_restrict_profile_updates.sql`
6. `20261211200000_revoke_browser_table_writes.sql`
7. `20261211210000_harden_menu_storage.sql`

Confirmed production exposure before remediation:

- `anon` and `authenticated` have effective INSERT and TRUNCATE privileges on `public.orders`.
- `anon` and `authenticated` have effective TRUNCATE privileges on `public.order_items`; broad table ACLs also exist on other public tables.
- `anon` can execute `public.is_driver()`.
- The public default ACLs owned by `postgres` grant broad table and sequence privileges and function EXECUTE; `supabase_admin` has broad schema-specific defaults in `public`.
- Eleven public SECURITY DEFINER functions were found with `search_path=public`.
- `orders_driver_scope_read` and `orders_driver_scope_update` are currently **RESTRICTIVE** policies. PostgreSQL combines permissive policies with OR and restrictive policies with AND. Do not claim that their `NOT is_driver() OR ...` expression alone gives pending users or anon order access.
- The confirmed role-boundary issue is that `is_staff()` currently treats `delivery_driver` as staff, allowing drivers to satisfy staff policies on menu/product and related operational tables.

The production queries used for this audit were read-only. No production SQL or schema change was made.


## 1A. Repository and historical migration layout — additional blocker found

A Git tree inspection shows that the default `main` branch has **no** `supabase/migrations/` directory. The existing historical SQL is stored as standalone files under `public/migration_v*.sql` and `supabase-migration-security.sql`, rather than as a complete timestamped Supabase migration chain.

Each security PR branch currently contains only its own new timestamped migration (PR #9 now includes follow-up profile-write, browser-table-write, and storage hardening migrations):

- PR #6 branch: only `20261209041700_restrict_public_order_inserts.sql`
- PR #7 branch: only `20261211170000_revoke_public_truncate.sql`
- PR #8 branch: only `20261211171000_harden_security_definer_functions.sql`
- PR #9 branch: `20261211180000_restrict_order_driver_rls.sql`, `20261211190000_restrict_profile_updates.sql`, `20261211200000_revoke_browser_table_writes.sql`, and `20261211210000_harden_menu_storage.sql`

The combined CI workflow explicitly fetches the other three branches and applies their SQL files in timestamp order. This is valid for that disposable test, but it does **not** create a deployable migration directory on any current branch. Do not point Supabase CLI at PR #9's branch and assume it contains all seven security migrations.

Before using `supabase db push`, a separately reviewed integration/reconciliation change must establish one canonical migration history on a single branch. It must account for the legacy scripts, all remote ledger versions, and all schema changes that were applied manually. Do not copy the seven files into production or invent baseline entries merely to make the CLI proceed.

Additional comparison of legacy SQL with the live production catalog:

- `public/migration_v11_security.sql` contains the `pending` enum addition, the self-role-escalation trigger/function, the new-user pending role, and function EXECUTE revocations.
- `public/migration_v12_staff_roles.sql` changes `prevent_self_role_escalation()` to permit `service_role` updates.
- The live production catalog confirms the `trg_profiles_prevent_role_escalation` trigger exists on `public.profiles`, and the live function body includes the `auth.role() = service_role` bypass described in v12. The live `handle_new_user()` creates `pending` profiles.
- The remote ledger, however, reports three timestamped records all named as v11 variants; it does not visibly identify a v12 ledger entry. The observed live effects do not prove which exact SQL file/version was applied or when. Preserve this as an unresolved history mismatch rather than fabricating a repair entry.
- Live function ACLs also confirm `current_user_role()` is executable by postgres/service_role only; `is_admin()` and `is_staff()` are executable by authenticated/service_role; `is_driver()` is currently executable by PUBLIC/anon/authenticated/service_role. The PR8 change specifically addresses the latter exposure.

This section is based on read-only repository/catalog inspection. No production change was made.

## 2. Preconditions — do not skip

Before any production rollout:

1. Obtain explicit approval for the exact production change window and migration set. Approval to inspect or prepare is not approval to deploy.
2. Verify Supabase backups and Point-in-Time Recovery (PITR) availability/retention for this project in the Dashboard. Record the latest restorable timestamp and confirm the restore procedure. Do not assume a backup exists.
3. Freeze unrelated schema changes during the rollout.
4. Save a fresh, access-controlled baseline of:
   - all `pg_policies` rows for affected public tables (including `qual`, `with_check`, roles, command and permissive mode);
   - table and sequence ACLs for orders/order_items and the other affected tables;
   - global and schema-specific default ACLs for `postgres` and `supabase_admin`;
   - function definitions, owners, SECURITY DEFINER flags, configuration/search_path and EXECUTE ACLs;
   - RLS enabled/forced flags and relevant triggers.
5. Confirm the exact PR head commits and successful CI runs again. The disposable PostgreSQL CI fixture is not a production backup and does not prove live API compatibility.
6. Confirm the application deployment that will be used with these database permissions is ready. A Vercel READY state proves deployment/build completion, not complete browser or authenticated workflow testing.

## 3. Migration review and order

The intended order is timestamp order: **#6 → #7 → #8 → #9 order/driver RLS → #9 profile-write → #9 table/sequence ACLs → #9 Storage hardening**.

- **#6 — restrict public order inserts:** drops broad public INSERT policies, revokes direct INSERT on orders/order_items, and removes client sequence access. It asserts service_role can still insert and use the identity sequences.
- **#7 — revoke public TRUNCATE:** removes TRUNCATE from PUBLIC/anon/authenticated on existing public tables and from the relevant future-table defaults. TRUNCATE bypasses RLS.
- **#8 — harden functions:** pins audited SECURITY DEFINER functions to an empty search_path, schema-qualifies auth references, hardens the delivery trigger function, restricts is_driver EXECUTE, and changes future function EXECUTE defaults. The global PUBLIC default EXECUTE change affects future functions created by postgres/supabase_admin across schemas; review any future function that intentionally needs PUBLIC execution.
- **#9 — order/driver RLS:** makes is_staff manager-only (admin/cashier/kitchen), limits order reads to authenticated managers and drivers in their delivery scope, removes direct browser order mutations, and moves named staff policies to authenticated.
- **#9 follow-up — profile writes:** revokes direct UPDATE on profiles from PUBLIC/anon/authenticated while retaining service_role UPDATE; driver online/offline changes now use the existing authenticated `/api/driver-orders` route, scoped to the caller's own profile id.
- **#9 follow-up — table/sequence ACLs:** removes browser INSERT/UPDATE/DELETE/REFERENCES/TRIGGER on all public tables and all sequence privileges; closes future default table/sequence grants while preserving existing SELECT and service_role access.
- **#9 follow-up — Storage:** keeps `menu-images` publicly readable, limits new uploads to WebP/GIF and 3 MB, and removes direct browser write policies. The existing `/api/upload` route remains the upload path.

The audited bodies of the functions whose search_path is changed use schema-qualified table/function references; `guard_delivery_transition()` has no table references. The PR8/PR9 helper definition is consistent: delivery_driver is excluded from is_staff.

Before rollout, re-review the actual SQL at the exact PR head SHAs. Do not apply a stale local copy.

## 4. Migration-ledger reconciliation — critical blocker

The production ledger is incomplete relative to the project's historical manual SQL changes. Supabase documents that `supabase migration repair` **only changes migration-history records**; it does not execute or undo SQL.

Therefore:

- Do not run `supabase db push` blindly.
- Do not mark any of the seven new migrations as applied before its SQL has actually completed successfully on production.
- Do not mark old migrations as applied merely because a similarly named function/policy currently exists. Verify the complete effect of each migration against the live schema first.
- First inspect the repository's full migration directory and run `supabase migration list` against the linked project in a controlled workstation. Reconcile every historical local/remote mismatch before considering db push.
- If the seven new migrations are executed manually in the Dashboard after explicit approval, record each version as applied with the documented CLI command only **after** the corresponding SQL transaction has committed and post-checks pass:
  ```bash
  supabase migration repair --status applied 20261209041700
  ```
  Repeat individually for the other exact versions only after each has been applied and verified.
- If the migration list shows any unexpected pending historical migrations, stop. Do not use repair to conceal drift. Create a reviewed baseline/reconciliation plan first.

Official reference: https://supabase.com/docs/reference/cli/supabase-migration-repair

## 5. Staged production execution (only after separate approval)

For each migration:

1. Confirm the expected PR head and SQL checksum.
2. Apply exactly one migration in a transaction. Stop immediately on any error; do not continue to the next migration.
3. Run the migration's privilege/policy/function post-checks.
4. Verify service_role still has required API write privileges and sequence usage.
5. Verify anon/authenticated no longer have the targeted INSERT/TRUNCATE/EXECUTE privileges.
6. Only then reconcile that migration's ledger entry, if it was applied manually.
7. Record timestamp, operator, SQL checksum, result, and verification output.

Do not combine all seven into an unreviewed single SQL paste. Each migration is already transaction-wrapped, but confirm the SQL editor execution mode reports a committed transaction before proceeding.

## 6. Application compatibility checks — no test orders

After the database stage, use existing safe read-only checks and normal authenticated UI flows. Do not create production test orders.

- Customer checkout and cashier checkout: verify the existing UI can submit through `POST /api/orders`; inspect API/server logs and use a pre-agreed real business order only if an actual customer order naturally occurs. Do not manufacture one for testing.
- Driver: verify login, available delivery list, assigned order view and permitted status transitions using an approved non-production test account/environment. Do not mutate a real production order as a test.
- Admin/cashier/kitchen: verify menu/product/inventory operations through their server routes.
- Realtime: confirm authenticated subscriptions still receive refresh events; confirm browser clients cannot directly mutate order rows.
- Customer tracking: verify the existing API/token flow, not direct anonymous table SELECT.
- Verify public menu/category reads and Storage image display/upload remain functional.

If a workflow fails, stop rollout and use a reviewed forward-fix. Do not restore broad grants or policies as an automatic rollback.

## 7. Rollback and recovery

- Prefer a narrowly scoped forward-fix that restores the intended business workflow without reintroducing public write/TRUNCATE privileges.
- Do not automatically restore the pre-change ACLs or broad policies; they are the security weakness being removed.
- PITR/project restore is a last-resort recovery operation and requires separate explicit approval because it can affect application data created after the restore point.
- Preserve logs and the pre/post snapshots for incident review.

## 8. Separate dashboard action

Supabase Auth's Leaked Password Protection was reported disabled by Security Advisor. This is not changed by migrations #6–#9. Review and enable it separately in Auth settings after checking its impact on existing password sign-ins.

## 9. Migration history reconciliation

The detailed read-only file-by-file comparison is in [`migration-history-reconciliation.md`](./migration-history-reconciliation.md). It documents the legacy filename collisions, current ledger mismatch, catalog evidence, unknowns, and the required safe reconciliation sequence. Do not replay legacy SQL or run migration repair/db push based on catalog presence alone.

## 10. Current go/no-go

**NO-GO for production deployment** until all of the following are true:

- migration history is reconciled without guessed or premature repair entries;
- backup/PITR is verified;
- exact PR heads and CI runs are rechecked;
- staged API/driver/admin compatibility checks are agreed;
- the user explicitly approves the production rollout.

Draft PRs must remain unmerged and production remains unchanged until that separate approval.
