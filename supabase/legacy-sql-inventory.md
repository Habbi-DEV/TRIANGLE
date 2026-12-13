# TRIANGLE SQL inventory and production-schema provenance

Snapshot date: 2026-12-13  
Database engine: PostgreSQL 17.6  
Purpose: distinguish the current live schema from historical/manual SQL scripts and pending migrations.

## Canonical schema snapshot

- `supabase/schema.sql` is generated from read-only PostgreSQL catalog inspection of the live Supabase project.
- It contains the current **schema state**, not the history of how the database reached that state.
- It includes 18 public tables, 7 public enum types, 14 identity sequences, constraints, indexes, 14 public functions, 17 triggers, RLS policies, current grants/default privileges, and the `menu-images` bucket metadata/storage policies.
- It contains no application rows, users, orders, products, storage objects, credentials, or secrets.
- It intentionally captures the **pre-hardening production baseline**, including the currently permissive policies and grants. It is a test baseline, not a secure deployment schema.
- It depends on Supabase-managed `auth` and `storage` schemas, roles, and auth helper functions. It is not a generic vanilla-PostgreSQL dump.
- Do not apply this snapshot to production. Use it only to reproduce a baseline in a disposable PostgreSQL 17/Supabase test environment.

## Migration history recorded by Supabase

The Supabase migration ledger currently reports only these three tracked versions:

- `20260829160437_v11_security_add_pending_role`
- `20260829160458_v11_security_hardening`
- `20260829160511_v11_security_hardening_fix2`

The ledger does not record every SQL script that may have been run manually through the Supabase SQL Editor. Therefore, an absent ledger entry does **not** prove a manual script was never executed. The live catalog is the authoritative description of the current state.

## Current pending migration chain in `supabase/migrations/`

These 16 files are in timestamp order in the repository. They are not listed as applied in the current production migration ledger:

1. `20261209041700_restrict_public_order_inserts.sql`
2. `20261211170000_revoke_public_truncate.sql`
3. `20261211171000_harden_security_definer_functions.sql`
4. `20261211180000_restrict_order_driver_rls.sql`
5. `20261211190000_restrict_profile_updates.sql`
6. `20261211200000_revoke_browser_table_writes.sql`
7. `20261211210000_harden_menu_storage.sql`
8. `20261211220000_reject_overselling_stock.sql`
9. `20261211230000_pack_component_stock_snapshots.sql`
10. `20261211240000_atomic_cancel_delete_stock_restore.sql`
11. `20261211250000_atomic_checkout_stock_reservation.sql`
12. `20261211260000_delivery_otp_attempt_limits.sql`
13. `20261211270000_atomic_inventory_adjustments.sql`
14. `20261211280000_atomic_staff_role_changes.sql`
15. `20261211290000_dine_in_table_lifecycle.sql`
16. `20261212010000_harden_table_occupancy_trigger.sql`

They must be tested against the production-derived baseline in a disposable database before any rollout.

## Historical SQL removed from the working tree

After the live schema baseline was restored successfully and the full 16-file migration chain passed on disposable PostgreSQL 17, obsolete historical SQL copies were removed from the active working tree. Their prior versions remain recoverable through Git history. The descriptions below document their purpose and provenance; they are not executable instructions.

Before cleanup, the historical set included the following categories. The script files have now been removed from the working tree; this list is a provenance index only, not an executable batch:

- `migration_v2.sql` through `migration_v9.sql`: earlier product images, sauces, settings, supplements, product relations, promotions, category/settings changes, and order/payment adjustments.
- `migration_v10_menu_triangle 1.sql`: menu/category/product/promotion seed and data-update statements. It contains DML and is deliberately excluded from a schema-only snapshot.
- `migration_v11_security.sql` and `migration_v12_staff_roles.sql`: role/profile triggers and security-function changes.
- `migration_v13_delivery_maps.sql`, `migration_v14_driver_cancel_history.sql`, `migration_v14_push_subscriptions.sql`, `migration_v15_driver_online_status.sql`, `migration_v16_customer_self_cancel.sql`: driver, delivery, push, and cancellation changes.
- `migration_v17_logo_light_dark.sql` through `migration_v24_brand_colors.sql`: branding, variants, stock, badges, free delivery, packs, pack variants, and theme/brand fields.
- `schema_driver_dashboard.sql`, `schema_driver_dashboard_v2.sql`, `schema_driver_dashboard_v3.sql`: successive driver dashboard schema alternatives/revisions.
- `migration_v22_packs_ROLLBACK.sql`, `migration_v23_pack_variants_ROLLBACK.sql`, `migration_v24_brand_colors_ROLLBACK.sql`: rollback scripts. Never include these in a forward migration chain.

The live catalog currently contains many resulting objects from these historical feature areas (including product variants, pack items, driver fields/status, push subscriptions, and brand/theme settings). That confirms those end-state objects exist; it does not prove which exact historical file/version was executed.

## Removed root-level SQL scripts

The following one-off scripts were removed after their schema effects were checked against the live catalog snapshot. Their exact prior contents remain in Git history.

### `supabase-migration-security.sql` (removed)

This script adds order access tokens and delivery OTP fields, creates `audit_logs`, and adds non-negative price/stock constraints. The corresponding columns, table, and named constraints are present in the live catalog. However, this script is not represented as a distinct tracked migration in the Supabase ledger, so its exact execution time/provenance cannot be established from the ledger alone.

### `fix-admin-access.sql` (removed)

This is primarily a diagnostic/manual admin-access guide. Its conditional block would create a policy named `profiles_select_own`. The live database instead has `profiles_select_own_or_admin`; the exact policy from this file is absent. Treat the file as a historical troubleshooting script, not as part of the canonical schema restore.

## Why the snapshot is not a concatenation

Historical SQL scripts include repeated revisions, conditional DDL, data updates, rollback operations, and statements that supersede earlier definitions. Concatenating them can recreate an obsolete state or execute destructive DML. The canonical baseline is therefore derived from the live catalog's final definitions; historical files are retained separately for audit and provenance.

## Verification limits

- The snapshot was generated through read-only catalog queries; no production DDL or DML was executed.
- It is schema-only; it does not contain row data or sequence current values.
- The snapshot must still be restored into a disposable PostgreSQL 17/Supabase-compatible test database and compared object-by-object before it is accepted as the full-chain migration test baseline.
