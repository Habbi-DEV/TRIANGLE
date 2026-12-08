/**
 * Safely migrate referenced raster images in Supabase Storage to WebP.
 *
 * Dry run (default):
 *   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/migrate-storage-images-webp.mjs
 *
 * Apply (uploads WebP copies and updates known DB URL columns; DOES NOT delete originals):
 *   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/migrate-storage-images-webp.mjs --apply
 *
 * Requires the existing "sharp" and "@supabase/supabase-js" dependencies.
 * Run locally from a trusted machine. Never expose the service-role key in a browser.
 */
import { createClient } from '@supabase/supabase-js';
import sharp from 'sharp';

const BUCKET = process.env.SUPABASE_STORAGE_BUCKET || 'menu-images';
const MAX_EDGE = 1200;
const QUALITY = 82;
const PAGE_SIZE = 100;
const APPLY = process.argv.includes('--apply');

const TABLE_COLUMNS = [
  ['products', 'image_url'],
  ['categories', 'image_url'],
  ['product_images', 'url'],
  ['product_variants', 'image_url'],
  ['promotions', 'image_url'],
  ['sauces', 'image_url'],
  ['supplements', 'image_url'],
  ['settings', 'logo_url'],
  ['settings', 'light_logo_url'],
  ['settings', 'dark_logo_url'],
  ['settings', 'all_category_image_url'],
];

function requiredEnv(name) {
  const value = process.env[name];
  if (!value) throw new Error(\`Missing required environment variable: \${name}\`);
  return value;
}

function decodePath(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

function storagePathFromUrl(value) {
  if (typeof value !== 'string') return null;
  const marker = \`/storage/v1/object/public/\${BUCKET}/\`;
  const index = value.indexOf(marker);
  if (index < 0) return null;
  const raw = value.slice(index + marker.length).split(/[?#]/, 1)[0];
  return decodePath(raw).replace(/^\/+/, '');
}

async function listAllObjects(client, prefix = '') {
  const { data, error } = await client.storage.from(BUCKET).list(prefix, {
    limit: PAGE_SIZE,
    offset: 0,
    sortBy: { column: 'name', order: 'asc' },
  });
  if (error) throw new Error(\`Storage list failed at "\${prefix}": \${error.message}\`);

  const objects = [];
  for (const item of data || []) {
    const path = prefix ? \`\${prefix}/\${item.name}\` : item.name;
    // Storage folders have no id; actual objects have an id.
    if (item.id) {
      objects.push({
        path,
        size: Number(item.metadata?.size || 0),
        contentType: item.metadata?.mimetype || item.metadata?.contentType || '',
      });
    } else {
      objects.push(...await listAllObjects(client, path));
    }
  }

  // Supabase list() is paginated. Fetch remaining pages for this folder.
  if ((data || []).length === PAGE_SIZE) {
    let offset = PAGE_SIZE;
    while (true) {
      const { data: page, error: pageError } = await client.storage.from(BUCKET).list(prefix, {
        limit: PAGE_SIZE,
        offset,
        sortBy: { column: 'name', order: 'asc' },
      });
      if (pageError) throw new Error(\`Storage pagination failed at "\${prefix}": \${pageError.message}\`);
      if (!page?.length) break;
      for (const item of page) {
        const path = prefix ? \`\${prefix}/\${item.name}\` : item.name;
        if (item.id) {
          objects.push({
            path,
            size: Number(item.metadata?.size || 0),
            contentType: item.metadata?.mimetype || item.metadata?.contentType || '',
          });
        } else {
          objects.push(...await listAllObjects(client, path));
        }
      }
      if (page.length < PAGE_SIZE) break;
      offset += PAGE_SIZE;
    }
  }
  return objects;
}

async function collectReferences(client) {
  const byPath = new Map();
  for (const [table, column] of TABLE_COLUMNS) {
    const { data, error } = await client.from(table).select(column).not(column, 'is', null);
    if (error) throw new Error(\`Could not read \${table}.\${column}: \${error.message}\`);

    for (const row of data || []) {
      const url = row[column];
      const path = storagePathFromUrl(url);
      if (!path) continue;
      if (!byPath.has(path)) byPath.set(path, []);
      byPath.get(path).push({ table, column, url });
    }
  }
  return byPath;
}

function webpPath(path) {
  return path.replace(/\.(png|jpe?g)$/i, '.webp');
}

async function updateReferences(client, references, newUrl) {
  let updated = 0;
  for (const ref of references) {
    const { data, error } = await client
      .from(ref.table)
      .update({ [ref.column]: newUrl })
      .eq(ref.column, ref.url)
      .select('id');
    if (error) {
      throw new Error(\`DB update failed for \${ref.table}.\${ref.column}: \${error.message}\`);
    }
    updated += data?.length || 0;
  }
  return updated;
}

async function main() {
  const client = createClient(requiredEnv('SUPABASE_URL'), requiredEnv('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  console.log(\`Mode: \${APPLY ? 'APPLY (originals retained)' : 'DRY RUN'}\`);
  console.log(\`Bucket: \${BUCKET}\`);

  const [objects, references] = await Promise.all([
    listAllObjects(client),
    collectReferences(client),
  ]);
  const existingPaths = new Set(objects.map((object) => object.path));
  const candidates = objects.filter((object) =>
    /\.(png|jpe?g)$/i.test(object.path) && references.has(object.path)
  );

  const unreferenced = objects.filter((object) =>
    /\.(png|jpe?g)$/i.test(object.path) && !references.has(object.path)
  );

  console.log(\`Objects found: \${objects.length}\`);
  console.log(\`Referenced PNG/JPG/JPEG candidates: \${candidates.length}\`);
  console.log(\`Unreferenced raster files (left untouched): \${unreferenced.length}\`);

  let totalBefore = 0;
  let totalAfter = 0;
  let converted = 0;
  let skipped = 0;
  let failed = 0;

  for (const object of candidates) {
    const targetPath = webpPath(object.path);
    const refs = references.get(object.path) || [];
    totalBefore += object.size;

    if (existingPaths.has(targetPath)) {
      console.log(\`SKIP target already exists: \${object.path} -> \${targetPath}\`);
      skipped++;
      continue;
    }

    if (!APPLY) {
      console.log(\`PLAN \${object.path} (\${object.size} bytes) -> \${targetPath}; refs=\${refs.length}\`);
      continue;
    }

    try {
      const { data: file, error: downloadError } = await client.storage.from(BUCKET).download(object.path);
      if (downloadError || !file) throw new Error(downloadError?.message || 'Download returned no file');
      const input = Buffer.from(await file.arrayBuffer());

      const output = await sharp(input, { failOn: 'error' })
        .rotate()
        .resize({
          width: MAX_EDGE,
          height: MAX_EDGE,
          fit: 'inside',
          withoutEnlargement: true,
        })
        .webp({ quality: QUALITY, effort: 5 })
        .toBuffer();

      // Do not replace a source with a larger WebP; retain its original format.
      if (output.length >= input.length) {
        console.log(\`SKIP no size benefit: \${object.path} (\${input.length} -> \${output.length} bytes)\`);
        skipped++;
        continue;
      }

      const { error: uploadError } = await client.storage.from(BUCKET).upload(targetPath, output, {
        contentType: 'image/webp',
        cacheControl: '31536000',
        upsert: false,
      });
      if (uploadError) throw new Error(\`WebP upload failed: \${uploadError.message}\`);

      const { data: publicData } = client.storage.from(BUCKET).getPublicUrl(targetPath);
      const updatedRefs = await updateReferences(client, refs, publicData.publicUrl);

      // Verify every original URL in the discovered references no longer remains.
      for (const ref of refs) {
        const { count, error: verifyError } = await client
          .from(ref.table)
          .select('id', { count: 'exact', head: true })
          .eq(ref.column, ref.url);
        if (verifyError) throw new Error(\`Verification failed for \${ref.table}.\${ref.column}: \${verifyError.message}\`);
        if (count) throw new Error(\`Verification found \${count} stale reference(s) in \${ref.table}.\${ref.column}\`);
      }

      totalAfter += output.length;
      converted++;
      existingPaths.add(targetPath);
      console.log(\`OK \${object.path}: \${input.length} -> \${output.length} bytes; DB rows updated=\${updatedRefs}\`);
    } catch (error) {
      failed++;
      console.error(\`FAIL \${object.path}: \${error.message}\`);
      // Stop on first failure to avoid silently continuing after a partial DB update.
      throw error;
    }
  }

  console.log('\nSummary');
  console.log(\`Mode: \${APPLY ? 'APPLY' : 'DRY RUN'}\`);
  console.log(\`Candidates: \${candidates.length}; converted: \${converted}; skipped: \${skipped}; failed: \${failed}\`);
  if (APPLY) {
    console.log(\`Converted source bytes: \${totalBefore}; WebP bytes: \${totalAfter}\`);
    console.log('Original files were NOT deleted. Verify the app before any cleanup.');
  } else {
    console.log('Dry run only: no uploads, database changes, or deletions were performed.');
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
