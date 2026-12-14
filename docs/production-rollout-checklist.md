# TRIANGLE Production Security Rollout Checklist

**Status:** Preparation only. No production migration has been applied.
**Target:** Supabase project `fmndrfsmaggkdvhlddlp` / Vercel project `triangle`.
**Source branch:** `integration/lazy-load-on-security-pwa` (PR #27).
**Important:** `supabase/schema.sql` is a pre-hardening production snapshot and `supabase/bootstrap.sql` is for a new empty Supabase-compatible database only. **Never run either file against production.** Existing production upgrades must use the reviewed timestamped files in `supabase/migrations/` only.

## 1. Release gates — all required

- [ ] PR #27 and its required ancestors are reviewed and merged in the documented dependency order. Do not merge PR #26 together with PR #27; they are alternative lazy-loading integrations.
- [ ] Confirm the final production release commit includes the UUID-compatible customer-cancellation RPC and legacy stock-reconciliation guard.
- [ ] Verify a restorable database backup exists and perform/confirm a restore test. Record the backup/PITR point. Separately record Storage bucket configuration; database backups do not imply that Storage objects are backed up.
- [ ] Freeze new orders and staff/driver mutations for the migration window. The live database currently has in-flight orders; do not migrate while order writes continue.
- [ ] Re-run the read-only preflight against production immediately before the window. Confirm the migration ledger and compare live catalog objects with the reviewed production baseline.
- [ ] Confirm the exact migration list and checksums. Production ledger currently reports only three historical tracked versions; this does not prove that untracked manual SQL was never run.
- [ ] Confirm a named operator can run post-migration checks and a second operator can observe the customer, staff, and driver workflows.

## 2. Production starting-state facts (read-only audit, 2026-12-13)

- PostgreSQL 17.6; 18 public application tables in the catalog snapshot.
- Migration ledger contains three historical versions: `20260829160437`, `20260829160458`, `20260829160511`.
- Browser roles still have broad direct write privileges, TRUNCATE privileges, permissive order policies, and exposed function execution. These remain unapplied security findings.
- `orders.access_token` is UUID. The customer cancellation RPC therefore uses UUID, not TEXT.
- 59 products, 7 variants, one available pack, and three pack-component catalog rows. No negative product or variant stock and no orphan pack/product/variant references were found.
- 233 orders were present at audit time, including active and pending work. Freeze writes and refresh counts before rollout.
- 65 cancelled orders have a NULL `stock_restored_at` marker. Reconciliation found 36 with exact cancellation correction logs, 28 with no order-item rows, and order 6091 with a matching sale log but no cancellation restore log. The updated delete RPC handles these cases without double-restocking and blocks conflicting/ambiguous histories. Do not bulk-edit historical markers.
- Existing historical pack order lines have `pack_contents`; the new immutable `pack_components` field is added for future checkout snapshots. Do not infer old pack component quantities from today's editable `pack_items` catalog.

## 3. Migration execution

1. Enter the approved maintenance window and pause order creation, cancellation, stock adjustments, staff-role changes, driver status changes, and order deletion.
2. Take/verify the restorable backup and save the current migration ledger output.
3. Re-run read-only schema and data preflight. Stop if the ledger, column types, function signatures, grants, policies, triggers, or bucket metadata differ from the reviewed starting state.
4. Apply only the 16 timestamped migration files in lexical/timestamp order from `supabase/migrations/`. Do not apply `schema.sql`, `bootstrap.sql`, archived SQL, or old rollback scripts.
5. After each migration, verify its expected object/signature and confirm the transaction committed. Stop immediately on any unexpected object conflict or failed assertion; do not skip a migration to continue.
6. Confirm the final database state: browser write/TRUNCATE grants revoked, order/profile/storage policies restricted, SECURITY DEFINER functions hardened, required service-role RPCs present, stock/checkout/cancel/delete paths atomic, delivery OTP protections active, role transitions protected, and dine-in occupancy trigger state correct.
7. Deploy the matching application release from the reviewed merged commit while the maintenance window remains active. Do not deploy a frontend/backend revision that assumes RPCs or columns not yet present.
8. Run the smoke tests below. Resume traffic only after all critical tests pass.

## 4. Required smoke tests

- Anonymous customer: browse public menu and images; cannot directly write orders, order items, profiles, or Storage objects.
- Customer checkout: create an order through the server API; stock decrements exactly once; order and items commit atomically.
- Customer cancellation: valid UUID access token and in-window pending order succeeds; wrong token and expired window fail without changing stock/state.
- Staff: manager/cashier/kitchen access follows the intended role boundaries; direct browser writes remain denied; staff cancellation and inventory adjustment use atomic server RPCs.
- Driver: sees only available/assigned delivery work; cannot read another customer's private order details; online status uses the authenticated API action; valid driver cancellation restores stock once.
- Legacy deletion: a cancelled order with exact restore logs is not restocked twice; an empty cancelled order changes no stock; a sale-only legacy order restores once; ambiguous/conflicting evidence blocks deletion.
- Completed order deletion does not restock fulfilled sales.
- Pack checkout: immutable component snapshot is stored for new orders; concurrent stock reservation cannot oversell; legacy NULL snapshots are not reconstructed from mutable catalog data.
- Dine-in: table occupancy changes once and remains consistent through status transitions/cancellation.
- Push notifications: only approved push-provider endpoints are accepted.
- Menu image upload: WebP/GIF rules and size limit are enforced; public read remains available.
- PWA: public menu assets cache as designed; private API responses are not cached.

## 5. Stop / rollback rules

- Stop the rollout on any failed migration, unexpected catalog drift, stock mismatch, failed role boundary, or smoke-test regression.
- Do not automatically reverse stock changes, mark historical orders as restored, or replay cancellation functions during rollback.
- Do not restore broad browser grants as a quick fix. If the new app release must be rolled back, keep the database restrictions in place and use a compatible previous server release or a reviewed forward fix.
- Restore the database only under the approved recovery plan, after assessing data written since the backup. Coordinate database restore and application deployment; they are not independent.
- Record exact commit, migration versions, backup point, operator, test outcomes, and any follow-up issue.

## 6. Current status

This checklist is preparatory only. PR #27 remains draft/open/unmerged. No production SQL, schema, order, profile, inventory, Storage object, or Vercel deployment has been changed by this rollout preparation.

### Additional legacy NULL-product cancellation cases — 2026-12-13

A follow-up read-only query enumerated the ambiguous cancelled rows: 24 orders, 31 order-item lines, 38 total units, dated 2026-08-20 through 2026-08-26. The lines retain historical item names and quantities but have `product_id IS NULL`; none has a usable variant reference or pack snapshot. No inventory-log note matching either the historical order ID or the application's displayed order-number convention was found. Therefore these rows cannot be safely classified as restored or not restored from the available database evidence. The delete RPC explicitly blocks all such orders until an operator reconciles them from independent historical records. Do not manually increment stock based only on item names/quantities; do not delete these orders as part of routine cleanup.

## PR #27 merge gate — verified 2026-12-13

Automated CI is green on head `2afe787bf931269a2cf8492831920323ca87cdf9`, including the full 16-migration chain, bootstrap restore, RLS/API regressions, atomic inventory/checkout/cancellation, and lazy-loading production build. PR #27 remains Draft and must not be merged until every item below is checked against the exact final PR head:

- [ ] Vercel Preview deployment is `READY` for the exact head SHA (not an older commit). A Vercel Preview is now READY for exact head `fac6ce14b5ca6b1324db608aa2cc23113fd91197` (`https://triangle-byo9qt3w9-shopnows-projects.vercel.app`). The production build completed and generated 67 PWA precache entries (990.53 KiB); this resolves the earlier daily build-rate quota block for this commit.
- [ ] Customer smoke test: browse menu, add item, place cash-on-delivery order, view order status, and cancel an eligible order.
- [ ] Staff smoke test: manager/admin access, cashier/kitchen role boundaries, order status transitions, product/variant edit, inventory adjustment, and settings/schema endpoint authorization.
- [ ] Driver smoke test: go online/offline, see only available/assigned orders, accept an order, progress delivery, and complete with the delivery OTP; confirm customer PII, OTP and access tokens are not exposed in driver responses.
- [ ] Confirm customer, staff and driver actions still work with browser table writes revoked; no production client should rely on direct Supabase INSERT/UPDATE/DELETE or sequence access.
- [ ] Confirm image upload in the Preview (WebP transparency, GIF passthrough, size limit and rejected MIME types).
- [ ] Before production release, take a recoverable database backup and apply only the unapplied timestamped migrations in order. Never run `supabase/schema.sql` or `supabase/bootstrap.sql` against the existing production database.
- [ ] Re-run/verify CI and Preview on the exact head after any final change; then remove Draft status and merge once explicitly approved.

**Current decision:** HOLD merge. Automated CI is green, but Preview and authenticated role-based smoke tests are not yet complete. No production DB, Storage or deployment changes are authorized by this checklist.


### Read-only Preview smoke checks — 2026-12-13

On the READY Preview for `fac6ce14b5ca6b1324db608aa2cc23113fd91197`:

- [x] Homepage responds HTTP 200 and serves the TRIANGLE app shell.
- [x] Public products endpoint responds HTTP 200 with public-safe fields; public variants expose `in_stock`, not raw stock counts.
- [x] Categories and sauces endpoints respond HTTP 200.
- [x] Unauthenticated schema endpoint responds HTTP 401.
- [x] Unauthenticated driver-orders, staff, inventory and stats endpoints respond HTTP 401.
- [x] Unauthenticated lookup of a real legacy order ID responds HTTP 403 without customer data, OTP or access token.

These checks are read-only. They do not replace authenticated customer/staff/driver workflow tests or the image-upload test; those remain merge gates.

### Critical Preview environment isolation finding — 2026-12-13

Vercel project environment metadata (queried without decrypting any values) shows `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` are configured for both `production` and `preview`. Therefore the current Vercel Preview is connected to the production Supabase project; it is not a safe staging environment. Do not submit test orders, cancel/delete orders, adjust inventory, change driver online status, edit products/staff/settings, or upload/delete Storage objects from this Preview. Only read-only smoke checks were performed. Before authenticated end-to-end tests, provision/configure a separate isolated Supabase test project and map the Preview environment to its URL and keys; never expose or copy production service-role credentials into test output. Do not create a paid Supabase branch as part of this step.

**Deployment sequencing warning:** the new application code depends on the pending RPCs and security migrations, while the current production app may still rely on pre-hardening behavior. Plan a controlled maintenance/release window: verified backup, apply the reviewed timestamped migrations in order, deploy the matching application commit immediately, then run production read-only health checks. Do not run `schema.sql` or `bootstrap.sql` against the existing production database. This sequencing requires explicit production approval and a rollback plan.

### Additional source and live-project review — 2026-12-13

- Reviewed the main customer, admin, driver, auth, API-client, online-status, cancellation, and order components for direct browser Supabase mutations. The inspected frontend paths use the API for mutations; the only direct profile reads found were role and `is_online` SELECTs. Driver online/offline mutation is routed through authenticated `PUT /api/driver-orders`. This was a targeted source review, not a claim that every one of the 94 source files was exhaustively proven mutation-free.
- Reviewed `api/upload.js`: admin-only, 20/minute endpoint limit, 3 MiB maximum, strict WebP/GIF extension+MIME+signature checks, safe folder allowlist, and Storage upload via the server-side client. GIF is explicitly retained for animation.
- Reviewed `api/staff.js` and `api/inventory.js`: role changes and inventory adjustments use atomic RPCs and server-verified actor identity.
- Reviewed `api/tables.js`: table CRUD is manager-only and validates IDs/ranges; its open-order guard is an application-level pre-check, not a transactionally locked database invariant. Consider a DB-level atomic guard if concurrent table/order operations become a supported workflow.
- Live Supabase advisor currently reports the production catalog still has the anonymous EXECUTE warning for `public.is_driver()` and mutable search_path warning for `public.guard_delivery_transition()`; the pending PR migration chain is designed to fix these. It also reports leaked-password protection disabled and RLS initplan/multiple-permissive-policy performance warnings. Re-run advisors after the approved migration rollout; evaluate the Auth setting separately. No production changes were made.
- Production migration ledger still shows only the three historical 2026-08-29 security versions. This reinforces that PR #27's pending timestamped migrations have not been applied to production; do not infer migration completion from the Preview build.
- A new isolated Supabase project was quoted at **$0/month** by the connected project-cost endpoint. No project was created. Supabase requires the owner to choose the destination organization before project creation; do not create a paid branch.

## Preview isolation and exact-head recheck — 2026-12-14

This addendum supersedes the earlier Preview-environment status recorded above; that earlier finding described the environment before the Preview variables were isolated.

- PR #27 exact head: `f7c14a7c0752f6a2757030d9365b9bb5280873e8`; PR remains open, Draft, and unmerged.
- The Vercel Preview deployment `triangle-9xbakmw4u-shopnows-projects.vercel.app` is `READY` and its Git metadata matches that exact commit and branch `integration/lazy-load-on-security-pwa`.
- All 8 GitHub Actions workflows queried for that exact commit completed with conclusion `success`.
- Preview URL and publishable/anon keys now target the isolated QA Supabase project `murjfwmddsgksqpmjasx`; Production environment variables were not changed.
- Important limitation: Preview's `SUPABASE_SERVICE_ROLE_KEY` is intentionally set to the QA anon key as a fail-closed placeholder because the service-role secret was not available through the connected read-only key interface. Privileged server-side workflows that require service-role access are therefore not validated and may fail under RLS. Do not treat this Preview as ready for authenticated customer/staff/driver end-to-end tests until a genuine QA service-role secret is configured securely.
- No Preview share/bypass link was created. Deployment protection remains enabled.
- QA database is healthy and contains the baseline plus the 16 migration chain. QA checks confirmed 18 public tables with RLS enabled, 29 public RLS policies, and no direct browser-role table write grants. These QA results do not prove the production rollout is safe without a fresh production preflight.
- Production remains untouched. Its migration ledger still reports only the three historical versions; compare every pending migration's expected preconditions and effects with the live production catalog before scheduling any rollout. Never replay the baseline or bootstrap on production.

**Updated decision: HOLD merge and production rollout.** CI and exact-commit Preview deployment are verified, but privileged Preview workflows and authenticated customer/staff/driver smoke tests remain blocked by the missing QA service-role credential. Production backup/restore verification, fresh catalog comparison, maintenance window, and explicit production authorization are also still required.
