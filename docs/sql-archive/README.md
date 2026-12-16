# Legacy SQL cleanup

Historical SQL scripts previously stored under `public/` and at the repository root have been removed from the working tree after reconciliation against the production-derived schema baseline. Their prior contents remain available in Git history for audit; they are not a runnable migration source.

- They are not part of the Supabase CLI migration directory.
- Do not apply an archived file to production without reviewing it against the current migration history and obtaining explicit approval.
- The current schema snapshot used by the admin-only schema viewer is stored at supabase/schema.sql and is served through the authenticated /api/settings?schema=1 endpoint, not as a public static asset.
