# Supabase Storage WebP migration

This is a **manual, local maintenance task** for the `menu-images` bucket. It is not part of the app runtime and must not be deployed as a public API.

## Safety model

- Default execution is a read-only dry run.
- Only PNG/JPG/JPEG objects referenced by the listed database URL columns are candidates.
- Unreferenced images and GIFs are left untouched.
- New files use the same storage path with a `.webp` extension.
- Database URLs are changed only after the WebP object is downloaded back and validated.
- Original objects are never deleted.
- Apply mode handles five objects per invocation by default and can be resumed by running it again.
- If a same-name WebP destination already exists, the script skips that source and leaves its database references unchanged. This avoids accidentally linking an old image to an unrelated pre-existing WebP file.

## Requirements

- Node.js 20.9 or newer (required by the locked Sharp version).
- Access to the TRIANGLE repository.
- Supabase project URL and **service-role key** for the correct project.
- A backup/export of the relevant database rows is recommended before apply mode.

Never put the service-role key in frontend code, Vercel client environment variables, screenshots, commits, or chat messages.

## Run a dry run

From the repository root:

```bash
npm ci
export SUPABASE_URL="https://YOUR_PROJECT_REF.supabase.co"
export SUPABASE_SERVICE_ROLE_KEY="YOUR_SERVICE_ROLE_KEY"
node scripts/migrate-storage-images-webp.mjs
```

The dry run lists all referenced image candidates and planned destination paths. It does not upload files or update database rows.

## Apply in small batches

Only after reviewing the dry-run output and confirming the project URL:

```bash
node scripts/migrate-storage-images-webp.mjs --apply
```

This processes up to five candidates. Run the same command again to process the next batch. To choose another batch size from 1 to 50:

```bash
node scripts/migrate-storage-images-webp.mjs --apply --limit=10
```

Do not run two apply processes simultaneously.

## After each batch

1. Review the terminal summary and any errors.
2. Open the affected menu, category, promotion and settings screens in the app.
3. Confirm images load and transparent logos still look correct.
4. Keep the original PNG/JPG/JPEG objects. Do not clean them up as part of this migration.

If any batch fails, stop and inspect the error before retrying. The script deliberately fails closed rather than silently continuing after a failed storage or database operation.
