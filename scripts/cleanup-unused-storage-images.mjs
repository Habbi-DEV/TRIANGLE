/**
 * Safely remove unreferenced image files from Supabase Storage.
 *
 * Dry run: node scripts/cleanup-unused-storage-images.mjs
 * Apply:   node scripts/cleanup-unused-storage-images.mjs --apply
 *
 * Deletes unreferenced image objects in the configured bucket, including PNG/JPG/JPEG/WebP/GIF/SVG and other image formats.
 * Any object still referenced by the known database image URL columns is protected.
 * Non-image objects are always left untouched.
 */
import { createClient } from '@supabase/supabase-js';

const BUCKET = process.env.SUPABASE_STORAGE_BUCKET || 'menu-images';
const PAGE_SIZE = 100;
const APPLY = process.argv.includes('--apply');
const IMAGE_EXT = /\.(png|jpe?g|webp|gif|svg|avif|bmp|tiff?|ico|heic|heif)$/i;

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
  if (!process.env[name]) throw new Error('Missing required environment variable: ' + name);
  return process.env[name];
}

function storagePathFromUrl(value) {
  if (typeof value !== 'string') return null;
  const marker = '/storage/v1/object/public/' + BUCKET + '/';
  const index = value.indexOf(marker);
  if (index < 0) return null;
  const raw = value.slice(index + marker.length).split(/[?#]/, 1)[0];
  try {
    return decodeURIComponent(raw).replace(/^\/+/, '');
  } catch {
    return raw.replace(/^\/+/, '');
  }
}

async function listFolder(client, prefix) {
  const objects = [];
  for (let offset = 0; ; offset += PAGE_SIZE) {
    const result = await client.storage.from(BUCKET).list(prefix, {
      limit: PAGE_SIZE,
      offset,
      sortBy: { column: 'name', order: 'asc' },
    });
    if (result.error) throw new Error('Storage list failed at ' + prefix + ': ' + result.error.message);
    const page = result.data || [];
    for (const item of page) {
      const path = prefix ? prefix + '/' + item.name : item.name;
      if (item.id) {
        objects.push({
          path,
          size: Number(item.metadata && item.metadata.size || 0),
          contentType: item.metadata && (item.metadata.mimetype || item.metadata.contentType) || '',
        });
      } else {
        objects.push(...await listFolder(client, path));
      }
    }
    if (page.length < PAGE_SIZE) break;
  }
  return objects;
}

async function collectReferences(client) {
  const paths = new Set();
  for (const [table, column] of TABLE_COLUMNS) {
    for (let offset = 0; ; offset += 500) {
      const result = await client.from(table)
        .select(column)
        .not(column, 'is', null)
        .range(offset, offset + 499);
      if (result.error) throw new Error('Could not read ' + table + '.' + column + ': ' + result.error.message);
      const rows = result.data || [];
      for (const row of rows) {
        const path = storagePathFromUrl(row[column]);
        if (path) paths.add(path);
      }
      if (rows.length < 500) break;
    }
  }
  return paths;
}

async function main() {
  const client = createClient(requiredEnv('SUPABASE_URL'), requiredEnv('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  console.log('Mode: ' + (APPLY ? 'APPLY — PERMANENT DELETE' : 'DRY RUN — NO CHANGES'));
  console.log('Bucket: ' + BUCKET);

  const [objects, references] = await Promise.all([
    listFolder(client, ''),
    collectReferences(client),
  ]);

  const images = objects.filter((object) => IMAGE_EXT.test(object.path) || /^image\\//i.test(object.contentType));
  const protectedObjects = images.filter((object) => references.has(object.path));
  const candidates = images.filter((object) => !references.has(object.path));
  const totalBytes = candidates.reduce((sum, object) => sum + object.size, 0);

  console.log('Total storage objects: ' + objects.length);
  console.log('Image files found: ' + raster.length);
  console.log('Referenced images protected: ' + protectedObjects.length);
  console.log('Unreferenced images selected for deletion: ' + candidates.length);
  console.log('Selected bytes: ' + totalBytes);

  for (const object of candidates) {
    console.log((APPLY ? 'DELETE ' : 'PLAN ') + object.path + ' (' + object.size + ' bytes)');
  }
  for (const object of protectedObjects) {
    console.log('KEEP referenced: ' + object.path);
  }

  if (!APPLY) {
    console.log('Dry run complete. No files were deleted.');
    return;
  }

  let deleted = 0;
  for (let offset = 0; offset < candidates.length; offset += 100) {
    const batch = candidates.slice(offset, offset + 100);
    if (!batch.length) continue;
    const result = await client.storage.from(BUCKET).remove(batch.map((object) => object.path));
    if (result.error) throw new Error('Storage deletion failed: ' + result.error.message);
    deleted += batch.length;
    console.log('Deleted batch: ' + batch.length);
  }

  const remaining = await listFolder(client, '');
  const remainingPaths = new Set(remaining.map((object) => object.path));
  const leftovers = candidates.filter((object) => remainingPaths.has(object.path));
  if (leftovers.length) {
    throw new Error('Verification failed; ' + leftovers.length + ' selected objects still remain: ' +
      leftovers.map((object) => object.path).join(', '));
  }

  console.log('Deletion verified. Objects deleted: ' + deleted + '; bytes selected: ' + totalBytes);
  console.log('All database-referenced images and all non-image objects were preserved.');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
