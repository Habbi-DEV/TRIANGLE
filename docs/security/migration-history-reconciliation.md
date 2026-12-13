# TRIANGLE — migration history reconciliation (read-only audit)

**Audit date:** 2026-12-11  
**Supabase project:** `fmndrfsmaggkdvhlddlp`  
**Git branch reviewed:** `main` (plus the security PR branches documented in the rollout runbook)  
**Production changes made during this audit:** none. No DDL, DML, migration repair, db push, or test order was executed.

## Executive finding

The repository does not currently contain a canonical `supabase/migrations/` chain on `main`. The historical SQL is spread across `public/` and the root-level `supabase-migration-security.sql`, while security PRs #6–#9 carry the security migrations, with PR #9 carrying the order/driver migration and a timestamped profile-write follow-up on their own branch. The remote Supabase migration ledger currently reports only these three entries:

- `20260829160437_v11_security_add_pending_role`
- `20260829160458_v11_security_hardening`
- `20260829160511_v11_security_hardening_fix2`

Therefore, the ledger does **not** prove that the other historical SQL files were or were not executed. Live catalog evidence proves that many of their intended effects exist now, but cannot establish the exact execution date, exact script version, or whether changes were applied manually or by a different script.

**Do not run `supabase db push`, `migration repair`, or replay the legacy scripts based on this document.** First create a reviewed canonical baseline and reconcile every remote/local version, including the missing base-schema provenance.

## Repository inventory and naming hazards

- Base files: `public/schema.sql`, `public/schema_driver_dashboard.sql`, `public/schema_driver_dashboard_v2.sql`, `public/schema_driver_dashboard_v3.sql`.
- Important overlap: the current `public/schema.sql` already creates `product_images`, `sauces`, and `order_items.sauces` (the same main objects as v2). Therefore, seeing those objects live cannot tell us whether v2 ran; replaying v2 after this schema may fail because its CREATE TABLE statements are not all guarded with `IF NOT EXISTS`.
- `public/schema_driver_dashboard_v3.sql` independently defines the delivery_status enum, driver columns, guard trigger, `is_driver()`, and restrictive driver RLS policies. The corresponding live objects exist. This is another base-schema lineage dependency that must be reconciled before ordering the numbered migrations.
- Legacy numbered files: `public/migration_v2.sql` through `public/migration_v24_*.sql`.
- There are **two different v3 files**:
  - `public/migration_v3.sql`: creates the singleton `settings` table.
  - `public/migration-v3.sql` (hyphen): adds `sauces.image_url`.
- There are two distinct v14 files: driver-cancellation history and customer push subscriptions.
- v22, v23 and v24 each have a separate rollback script. Rollback scripts are not forward migrations and must not be included in forward replay order.
- v10 filename contains a space: `public/migration_v10_menu_triangle 1.sql`.
- Security PR migrations #6–#9 are branch-local (PR #9 includes four ordered migration files), not a single ordered migration directory on `main`.

## Reconciliation matrix

Status describes **live effect evidence**, not historical execution proof.

| File | Intended material effects | Live evidence | Assessment |
|---|---|---|---|
| v2 | `product_images`, `sauces`, `order_items.sauces` | Both tables and the JSONB snapshot column exist. | **Effects present** |
| v3 (underscore) | Singleton `settings`, configuration columns and row | `settings` exists and one row with id=1 exists; later migrations removed some original settings columns. | **Effects present; later evolved** |
| v3 (hyphen) | `sauces.image_url` | Column exists in the live catalog. | **Effect present** |
| v4 | `categories.allows_sauces` | Column is absent; v6 explicitly drops it. | **Superseded; execution sequence ambiguous** |
| v5 | `supplements`, `product_supplements`, `order_items.supplements` | Both tables and snapshot column exist. | **Effects present** |
| v6 | `product_sauces`; drop `categories.allows_sauces` | Link table exists; old category column is absent. | **Effects present; seed row count not checked** |
| v7 | `categories.image_url`, `promotions` | Column and table exist; promotions contains live rows. | **Effects present** |
| v8 | `settings.all_category_image_url` | Column exists. | **Effect present** |
| v9 | Remove tax/currency/card settings; cash default; add `orders.delivery_fee`; replace order-total function | Tax columns and old settings fields are absent; payment default is cash; delivery_fee exists. | **Effects present** |
| v10 | TRIANGLE seed data, logo, categories, products, sauces and promotions | 11 expected category names exist; 59 products and 5 promotions exist; live sauce list has 3 names vs 4 in seed script; live logo URL differs from the seed URL. | **Partial / manually evolved data** |
| v11 | Pending role, signup/role-escalation protections, access token/OTP and audit logging | Role-protection trigger and function exist; profiles are created pending per prior live-function inspection; orders access_token/OTP and audit_logs exist. | **Core effects present; full script not proven** |
| v12 | service_role bypass in `prevent_self_role_escalation()` | Live function definition contains the `auth.role() = 'service_role'` bypass. | **Effect present** |
| v13 | `orders.delivery_lat`, `delivery_lng`, `cancel_reason` | All three columns exist. | **Effects present** |
| v14 driver cancel | Keep driver assignment for driver-initiated cancellation | Live `guard_delivery_transition()` definition matches the described cancellation behavior. | **Effect present** |
| v14 push | `push_subscriptions` with RLS and no client policies | Table exists and RLS is enabled; no client policy was observed in the inspected policy set. | **Effects present** |
| v15 | `profiles.is_online` | Column exists. | **Effect present** |
| v16 | `orders.cancelled_by`, allowed-value check and index | Column and check constraint exist. | **Effects present** |
| v17 | `settings.light_logo_url`, `dark_logo_url` | Both columns exist. | **Effects present** |
| v18 | `product_variants`, `order_items.variant_id`, `variant_name` | Table, columns, FK and core checks exist. | **Effects present** |
| v19 | `product_variants.image_url` | Column exists. | **Effect present** |
| v20 | Variant stock, inventory variant reference, stock-restoration marker and stock functions | `product_variants.stock`, `inventory_logs.variant_id`, `orders.stock_restored_at`, stock triggers/functions exist. | **Core effects present; full function-body equivalence not established** |
| v21 | Product badge and `settings.free_delivery_threshold` | `products.badge`, its allowed-value check and free-delivery setting exist. | **Effects present** |
| v22 | Pack flag, `pack_items`, order item pack snapshot | `products.is_pack`, `pack_items`, and `order_items.pack_contents` exist; RLS enabled on pack_items. | **Effects present** |
| v23 | Variant-aware pack item uniqueness and `pack_items.variant_id` | Variant FK exists and unique index `pack_items_unique_line` exists. | **Effects present** |
| v24 | `settings.default_theme`, `brand_color_2` and checks | Both columns and their check constraints exist. | **Effects present** |
| `supabase-migration-security.sql` | order access token/OTP, audit_logs and non-negative checks | Main columns/table and product price/stock plus variant stock checks exist. | **Partial effects present; full ACL/policy equivalence not verified** |

## Important live catalog observations

1. All 18 inspected application tables exist: audit_logs, categories, inventory_logs, order_items, orders, pack_items, product_images, product_sauces, product_supplements, product_variants, products, profiles, promotions, push_subscriptions, sauces, settings, supplements and tables.
2. RLS is enabled on all 18 inspected tables. RLS is **not forced** on them; this is recorded as a catalog fact, not automatically a defect. `push_subscriptions` and `audit_logs` have no client-facing RLS policies in the inspected catalog.
3. The public Storage bucket `menu-images` exists and is public. Its `file_size_limit` and `allowed_mime_types` are null (no bucket-level restriction was observed in those fields). Storage object policies allow public SELECT for this bucket and gate INSERT/UPDATE/DELETE through `is_admin()` (the policies target `public`, with the function deciding authorization).
4. The live `is_staff()` definition still includes `delivery_driver`. This is one of the security defects addressed by PR #9; the PR remains unmerged.
5. The live `guard_delivery_transition()` is SECURITY INVOKER and has no pinned search_path in its current catalog configuration. PR #8 addresses the search_path hardening.
6. The live stock-related SECURITY DEFINER functions still show `search_path=public` in the inspected catalog. This must be considered when validating PR #8 and the legacy v20 function definitions.
7. The live `orders` and `order_items` policies still include public INSERT policies in the inspected catalog. PR #6 addresses direct public inserts; PR #9 narrows RLS.
8. Default ACL inspection found broad defaults for both `postgres` and `supabase_admin` in `public`: future tables grant anon/authenticated all table privileges (including TRUNCATE), future sequences grant anon/authenticated sequence privileges, and future functions grant anon/authenticated EXECUTE. PR #7 removes only the TRUNCATE part of the table default ACL; PR #8 addresses default function EXECUTE. Other default table/sequence grants remain a separate hardening question and must be assessed against RLS and application needs.
9. Sampled existing tables (`orders`, `order_items`, `products`, `profiles`, `settings`, `audit_logs`, `push_subscriptions`, `pack_items`) also show broad anon/authenticated table grants. RLS currently limits row access where policies are enabled; `audit_logs` and `push_subscriptions` have no policies and therefore fail closed for ordinary client roles. Broad grants remain risky if a future table is created without RLS or a policy is accidentally broadened.
10. The current live menu data has evolved beyond the literal v10 seed script: the stored logo URL differs, the live sauces list is not identical to the seed list, and counts alone cannot establish which rows came from that seed.



### Base schema lineage findings

- `public/schema.sql` is a core initial schema, not a complete export of the current production database. It declares the original `user_role` enum without `pending`; the live enum contains the additional `pending` value, consistent with the v11 role-hardening evolution.
- The core schema creates the initial POS/menu tables and includes the current public INSERT policies for `orders` and `order_items`. The live database retains those policy names and their permissive `WITH CHECK (true)` definitions.
- The current live schema has evolved beyond that base file with delivery fields/status, settings, promotions, sauces/supplements relations, product variants, pack composition, push subscriptions, audit logs, and additional order/security fields. These are layered through the numbered scripts and driver-dashboard schema files.
- `schema_driver_dashboard.sql`, `_v2.sql`, and `_v3.sql` are not interchangeable: v2 re-creates/replaces the reset-on-cancel trigger and policies, while v3 removes the old reset function and installs `guard_delivery_transition()`. The live database currently has the v3-style guard function/trigger, so v3 is the closest observed lineage for delivery transitions. This still does not prove the exact file was executed.
- Consequently, neither `schema.sql` nor any single driver-dashboard schema file is safe to replay against production as a migration. Treat them as historical source material only until a canonical live-schema baseline is generated and reviewed.

## Expanded privileges, policy and application-path review

### Table privileges versus RLS

A complete inventory of the 18 current `public` tables found that both `anon` and `authenticated` have all seven ordinary table-level privileges (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`) on every inspected table. This includes sensitive or server-managed tables such as `profiles`, `orders`, `order_items`, `audit_logs`, `inventory_logs`, `push_subscriptions`, and `pack_items`.

This is a **least-privilege weakness**, but it must be described accurately: ordinary INSERT/UPDATE/DELETE still pass through RLS when RLS is enabled; broad SQL grants alone do not bypass RLS. `TRUNCATE` is not protected by RLS, which is why PR #7 is important. Tables with RLS enabled and no policies (`audit_logs`, `pack_items`, `push_subscriptions`) currently fail closed for anon/authenticated despite the broad table grants. The public API uses the server-side service-role client for those server operations.

All 18 tables currently have RLS enabled and not forced. Every inspected table's current client-facing policy set is scoped to the `public` role target (rather than `authenticated`); several write policies depend on helper functions such as `is_staff()` / `is_admin()`. PR #9 moves staff policies to authenticated and removes unnecessary direct order mutation paths. A separate least-privilege grant plan should revoke direct client DML broadly, then grant only the required SELECT privileges and any narrowly justified client operation. Do not blindly revoke SELECT: browser profile lookup and realtime subscriptions need to be preserved, and the menu/API read paths should be tested.


### Specific live policy findings

- `orders_public_insert` and `order_items_public_insert` are currently PERMISSIVE policies targeting `public` with `WITH CHECK (true)`. Combined with the current table INSERT grants, this permits direct anonymous/authenticated order-row insertion through PostgREST. PR #6 removes these direct insert paths; PR #9 keeps the server API as the intended checkout path.
- Public menu tables intentionally have public SELECT policies (`USING (true)`) for categories, products, product images, sauces, supplements, product-sauce/product-supplement links, variants, promotions, settings, and tables.
- Staff write policies currently target `public` and rely on `is_staff()`. Because the live `is_staff()` currently includes `delivery_driver`, this lets a driver satisfy those policies for menu/catalog/inventory-related writes. PR #9 removes the driver role from `is_staff()` and retargets staff policies to authenticated.
- `profiles_select_own_or_admin` limits SELECT to the caller's own profile or an admin. `profiles_update_own` permits self-update; the live `prevent_self_role_escalation()` trigger resets a caller's attempted role change unless the caller is admin or service_role. This guard function itself is SECURITY DEFINER with `search_path=public`, so PR #8's function hardening remains relevant.
- `audit_logs`, `pack_items`, and `push_subscriptions` currently have RLS enabled but no policies. They are not intended for direct client access in the inspected application flow; the API accesses the corresponding data server-side. Keep them closed to clients unless a separately tested feature requires a narrow policy.

### Application-path cross-check

The inspected server routes use the service-role database client and enforce server authorization for writes:

- `api/products.js`, `api/categories.js`, `api/sauces.js`, `api/inventory.js`: manager-only writes.
- `api/settings.js`: admin-only writes.
- `api/orders.js`: manager/staff/admin checks for management operations; public checkout is validated server-side.
- `api/driver-orders.js`: authenticated driver/admin role check and order ownership checks.
- The browser's `AuthContext` directly reads only the signed-in user's profile role; this depends on a narrow self-profile SELECT policy.
- Product menu reads, variants, pack composition and order creation validation are handled through server API routes; server-side pack reads/writes use the service-role client. The lack of client RLS policies on `pack_items` therefore appears intentional for the current code path, but should be covered by integration tests.

This review is based on source inspection of the current PR #9 branch. It does not substitute for live browser/API integration tests.

### Duplicate constraints and indexes

- No duplicate index definitions were found in the inspected public schema.
- Four pairs of duplicate CHECK constraints were found:
  - `products_price_check` and `products_price_nonneg`
  - `products_stock_check` and `products_stock_nonneg`
  - `sauces_price_check` and `sauces_price_nonneg`
  - `supplements_price_check` and `supplements_price_nonneg`
- Each pair enforces the same predicate. This is redundant validation and adds maintenance/write overhead, but does not by itself permit invalid data. Do not drop either constraint during security rollout; schedule cleanup separately after verifying migration provenance and dependency expectations.

### SECURITY DEFINER function inventory

The live public schema currently has 11 SECURITY DEFINER functions. All 11 show `search_path=public`; `is_driver()` currently has PUBLIC/anon EXECUTE, while the other inspected function ACLs are more restricted. PR #8 is intended to pin safe search paths and tighten helper-function/default EXECUTE privileges. This live inventory supports the need for PR #8 but does not prove the PR migration has been applied.

## What remains unproven

- Exact historical application time/source for every legacy script.
- Whether all statements in v11 and `supabase-migration-security.sql` were applied exactly as written.
- Exact historical contents of v10 seed data before subsequent admin edits.
- Full function-body and ACL equivalence for every v20/security-script function.
- All schemas outside public and storage.objects were not exhaustively reconciled in this pass. The public-table inventory, constraints, indexes, RLS, policies, targeted grants, public default ACLs for postgres/supabase_admin, and storage.objects policies for menu-images were inspected.
- The original base schema provenance and the exact sequence among `schema.sql`, driver dashboard v1/v2/v3, and the numbered scripts. The current `schema.sql` overlaps v2; driver dashboard v3 overlaps driver columns/policies/functions that later v13/v14 files modify.
- Whether any manually applied SQL exists that was never committed to Git.

## Required safe next steps

1. Preserve a read-only snapshot of the complete production catalog (columns, types, constraints, indexes, triggers, function definitions/config/ACLs, policies, grants/default ACLs, storage buckets and policies).
2. Compare the four base schema files and the root security script with the live catalog; identify the exact initial schema lineage.
3. Retrieve the full remote migration ledger and compare it to every local script filename/version. Do not invent ledger rows for manually applied changes.
4. Resolve the v3 naming collision, the two v14 scripts, and the rollback-file ordering explicitly.
5. Build a canonical baseline from the **observed live schema**, then separately author forward-only migrations for the pending six security migrations carried by PRs #6–#9. Review/test that plan on disposable PostgreSQL before any production rollout.
6. Only after that, decide whether a migration-ledger repair is appropriate. Repair records history; it does not execute SQL and must not be used to disguise unknown history.
7. Verify backups/PITR and stage API/browser/driver/admin flows before a separately approved production deployment.

**Current decision: NO-GO for production migration deployment.** PRs #6–#9 remain open/draft/unmerged. This reconciliation document is documentation only and makes no database changes.


## Additional profile-write hardening (PR #9 branch update, 2026-12-11)

A focused client-code review found that `src/hooks/useDriverOnlineStatus.ts` directly updated `profiles.is_online` through the browser Supabase client. The production ACL inspection also showed table-level UPDATE for anon and authenticated on `public.profiles`. The existing self-update RLS policy and role-escalation trigger do not make arbitrary profile-field updates a safe browser capability.

The follow-up migration `20261211190000_restrict_profile_updates.sql` revokes table UPDATE from PUBLIC/anon/authenticated and explicitly preserves UPDATE for service_role. The hook now sends `action: set_online` to the existing `/api/driver-orders` route; the server updates only the authenticated user's own profile id and validates a boolean. Profile SELECT remains available to authenticated users under the existing own/admin RLS policy. This migration is branch-local and has **not** been applied to production.


## Broad browser table-write revocation (PR #9 follow-up, 2026-12-11)

The production ACL snapshot showed anon and authenticated held INSERT, UPDATE, DELETE, REFERENCES, TRIGGER and (before PR #7) TRUNCATE on all 18 public tables, even where RLS had no client policies. Focused review of the API routes and primary UI paths found table mutations are performed server-side with the service-role client; the browser reads its own profile and uses authenticated Realtime subscriptions for order refresh. The follow-up migration `20261211200000_revoke_browser_table_writes.sql` revokes direct INSERT/UPDATE/DELETE/REFERENCES/TRIGGER on all current public tables and all sequence privileges from PUBLIC/anon/authenticated, and closes default privileges for future tables/sequences created by postgres or supabase_admin. Existing SELECT grants are deliberately preserved; PR #6/#9 continue to remove order SELECT where intended, and service_role is unchanged. This remains branch-local and has not been applied to production.


## Storage upload hardening (PR #9 follow-up, 2026-12-11)

The read-only production Storage audit found `menu-images` is intentionally public for image delivery, but its bucket-level `file_size_limit` and `allowed_mime_types` were both NULL. The app's `api/upload.js` route already authenticates admins, limits uploads to 3 MB, validates actual WebP/GIF signatures, and writes through the service-role client. Production inventory contained 83 WebP images plus two empty folder placeholders; no existing object exceeded 3 MB. The migration `20261211210000_harden_menu_storage.sql` sets the bucket limit to 3 MB and allowed MIME types to WebP/GIF, removes direct browser INSERT/UPDATE/DELETE policies on `storage.objects`, and preserves the public SELECT policy. It does not alter or delete existing objects. This migration is branch-local and has not been applied to production.


## Forward-replay hazards confirmed by source inspection (2026-12-11)

The numbered SQL files are not a safe replay queue, even when their intended schema effects are already visible:

- `migration_v10_menu_triangle 1.sql` is a data/seed script, not schema-only. It updates product records, sets stock values, deletes promotion rows by image URL pattern, then inserts promotions. Replaying it could overwrite live catalog values or remove promotions created/edited after its original use. Do not include it in a schema baseline replay.
- `migration_v15_driver_online_status.sql` adds `profiles.is_online` and then resets every delivery driver's online status to false. That UPDATE is a one-time operational data change and must not be replayed during a schema reconstruction.
- `migration_v20_variant_stock.sql` backfills variant stock and replaces stock-decrement/restoration functions and triggers. Its data backfill and function changes need semantic comparison against live definitions and current inventory before any forward migration is authored.
- The two v14 scripts are independent features but share the same informal version label. They cannot both be mapped to a single migration version without distinct canonical timestamps/names.
- The base `schema.sql` and driver-dashboard v1/v2/v3 files are bootstrap/evolution snapshots with overlapping CREATE/ALTER/policy/trigger statements, not a linear, idempotent migration series.
- The remote ledger's three v11 entries do not identify the exact historical source files for all live v11 effects. The v12 live function effect is observable, but no matching ledger row or uniquely attributable execution record was found.

### Practical migration decision

Do not convert every `migration_v*.sql` file mechanically into `supabase/migrations`. First derive a schema-only baseline from a reviewed production catalog snapshot. Then author new forward-only security migrations from the live state, preserving live data and explicitly testing each change on a disposable PostgreSQL 16 database. Keep historical scripts as archived evidence; do not replay seed, stock-backfill, rollback, or bootstrap scripts. Migration-ledger repair remains a separate, later decision and must record only versions whose execution can be substantiated.


## Production catalog snapshot and linter baseline (2026-12-11 18:26 UTC)

Read-only catalog summary on PostgreSQL 17.6: 9 non-system schemas; 18 public application tables, all with RLS enabled and none FORCE RLS; 37 public policies; 7 public enum types; 17 public triggers; 14 public functions, of which 11 are SECURITY DEFINER. Five extensions are installed: pg_stat_statements 1.11, pgcrypto 1.3, plpgsql 1.0, supabase_vault 0.3.1, uuid-ossp 1.1. This summary excludes table contents, auth records, Storage object data, and secret values.

Supabase linter findings: anon can execute SECURITY DEFINER public.is_driver(); authenticated can execute SECURITY DEFINER is_admin(), is_driver(), and is_staff(); guard_delivery_transition() has a mutable search_path; leaked-password protection is disabled in Auth. Four RLS policies have per-row auth/current_setting evaluation (two orders, two profiles). Three tables (audit_logs, pack_items, push_subscriptions) have RLS enabled with no policies and therefore fail closed for browser roles in the current API design. Six foreign keys lack covering indexes: inventory_logs.created_by, order_items.variant_id, orders.created_by, pack_items.product_id, pack_items.variant_id, promotions.link_product_id. Fourteen indexes were reported unused by current statistics; do not remove them based on this alone.

These findings do not by themselves prove exploitability. PR #8 addresses the function execution/search_path issues; PR #9 addresses the proposed RLS model. Leaked-password protection is an Auth setting, not a SQL migration. The four auth RLS expressions and six FK indexes should be handled as a separate measured performance pass. The security CI uses PostgreSQL 16 while production is PostgreSQL 17.6, so it is not an exact-version rehearsal.

No production changes were made during this snapshot or linter pass.


## Foreign-key index review against API queries and live statistics (2026-12-11)

The six Supabase advisor FK-index warnings were checked against the current API query patterns, live index definitions, and pg_stat_statements. No index was created.

### What the application actually queries

- inventory_logs: the admin endpoint reads the latest 100 rows ordered by created_at DESC. Existing idx_inventory_logs_product(product_id, created_at DESC) and idx_inventory_logs_variant(variant_id) are present. The current API does not filter inventory_logs by created_by.
- order_items: the API repeatedly filters by order_id; idx_order_items_order_id is already heavily used (5,818 scans in the observed statistics). The current inspected API does not filter order_items by variant_id.
- pack_items: both product and order creation flows fetch rows by pack_id; idx_pack_items_pack(pack_id) exists. The observed pg_stat_statements entry shows 119 calls, mean execution ~0.244 ms. No current inspected query filters by product_id or variant_id.
- orders: the current inspected application flows do not filter orders by created_by. Order list and driver flows filter by status, order_type, driver_id, and created_at; corresponding indexes exist, including status/created_at and partial driver indexes.
- promotions: link_product_id is used as a stored destination relationship; no current inspected query filters promotions by link_product_id.

### Decision

Do not add the six advisor-suggested FK indexes immediately. The live estimated row counts are very small for the affected tables (inventory_logs 17, order_items 16, orders 12, pack_items 0, promotions 2); statistics estimates may be stale, and pg_stat_database.stats_reset is NULL, so unused-index counters cannot be treated as proof of non-use. The advisor warnings remain valid for FK maintenance (especially SET NULL/RESTRICT checks when referenced rows are deleted), but current query evidence does not justify the write/storage cost of six new indexes at this scale.

Revisit when row counts and delete/update latency grow. At that point, test the candidates on a production-shaped disposable PostgreSQL 17.6 database, compare EXPLAIN (ANALYZE, BUFFERS) for representative parent-delete and application queries, and measure insert/update overhead. Do not remove existing indexes from zero-scan counters alone.

The observed pg_stat_statements data also confirms meaningful use of existing indexes: order_items(order_id) 5,818 scans, orders(created_at DESC) 6,067 scans, and orders(status) 2,537 scans. These counters are environment-wide and cumulative for the available statistics window, not a benchmark or guarantee of future workload.

No production schema or data was changed during this review.


## Order cancellation and stock-race audit (2026-12-11)

Read-only review of the current API handlers and the live PostgreSQL 17.6 trigger/function definitions confirmed the following correctness defects. No production data or schema was changed.

### Confirmed high-priority defects

1. **Driver cancellation bypasses the idempotent restore RPC.** In api/driver-orders.js, restoreStockForCancelledOrder() reads current product stock, calculates an absolute replacement value in application code, and writes it back. It does not call restore_order_stock(), does not restore product_variants stock for variant order lines, and has no stock_restored_at claim/idempotency guard. Repeated execution can double-credit stock; concurrent inventory changes can be overwritten; orders containing variants will not restore the variant stock correctly. In contrast, customer/staff cancellation paths call restore_order_stock(), whose live implementation atomically claims orders.stock_restored_at and restores variant/product buckets in one database transaction. **Recommended fix:** remove the bespoke driver helper and call the same service-role RPC after the driver cancellation has successfully changed the order state. Add regression tests for plain products, variants, duplicate calls, and concurrent calls.

2. **Order creation has a read-then-write oversell race.** api/orders.js reads products/product_variants stock and validates aggregate cart demand in application code. Later it inserts the order and order_items; the live AFTER INSERT trigger trg_order_items_stock calls decrement_product_stock(). That trigger uses greatest(stock - quantity, 0), which prevents negative stock but does not reject an order when stock was consumed by another concurrent request after the earlier read. Two simultaneous requests can both pass the stale stock check and both be accepted while stock ends at zero. **Recommended fix:** move stock reservation/validation and order+line creation into one database transaction (RPC or equivalent server-side transaction), lock stock rows in deterministic order, reject insufficient stock, and only commit the order if every line can be reserved. Preserve variant and pack semantics and make the operation idempotent against client retries.

### Additional race to close

The manager status path reads the existing order state, checks ORDER_TRANSITIONS in JavaScript, then updates by id only. It does not include the previously-read status in the UPDATE predicate. Concurrent staff actions can therefore pass a stale transition check and overwrite a newer state. The driver cancel path similarly checks CANCELLABLE_STATUSES in memory, then updates by id and driver_id only; it should include the observed delivery_status and order status/state preconditions in the atomic UPDATE. Customer cancellation already includes status='pending' in its UPDATE predicate, and driver accept already uses a conditional claim.

### Existing live database facts

- trg_order_items_stock is an AFTER INSERT trigger on public.order_items.
- decrement_product_stock() is SECURITY DEFINER and currently clamps stock to zero rather than raising an insufficient-stock error.
- restore_order_stock(bigint,text) exists, is SECURITY DEFINER, and is executable by service_role. It claims stock_restored_at only once and restores product or variant quantities.
- products.stock and product_variants.stock both have CHECK constraints preventing negative values, but those constraints do not prevent overselling when the trigger clamps to zero.

### Safe remediation order

1. Fix driver cancellation to use restore_order_stock() and add automated regression coverage.
2. Design transactional order creation/stock reservation with deterministic row locking and an all-or-nothing failure path; test simultaneous orders on a disposable PostgreSQL 17.6 database.
3. Make all order-state transitions compare-and-set updates using the expected prior state.
4. Keep stock changes and inventory_logs writes in the same transaction; return an error to the caller if the transaction fails.

Do not patch the live database manually. These changes need reviewed code, tests, and a coordinated rollout. This audit only records the confirmed findings.
