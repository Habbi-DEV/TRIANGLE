# Archived SQL files

These SQL files were historically stored in the public web-assets folder, which made them directly downloadable from the deployed website. They are retained here for repository history and manual reference only.

- They are not part of the Supabase CLI migration directory.
- Do not apply an archived file to production without reviewing it against the current migration history and obtaining explicit approval.
- The current schema snapshot used by the admin-only schema viewer is stored at supabase/schema.sql and is served through the authenticated /api/settings?schema=1 endpoint, not as a public static asset.
