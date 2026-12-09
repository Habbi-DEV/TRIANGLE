/**
 * Safe Supabase Storage raster-to-WebP migration.
 * Dry run: node scripts/migrate-storage-images-webp.mjs
 * Apply in batches of 5: node scripts/migrate-storage-images-webp.mjs --apply
 * Custom batch size (1-50): node scripts/migrate-storage-images-webp.mjs --apply --limit=10
 * Apply all remaining referenced raster images: node scripts/migrate-storage-images-webp.mjs --apply --all
 *
 * Requires SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY.
 * Uses the existing sharp and @supabase/supabase-js dependencies.
 * Originals are retained; this script never deletes source objects.
 */
import { createClient } from '@supabase/supabase-js';
import sharp from 'sharp';

const BUCKET = process.env.SUPABASE_STORAGE_BUCKET || 'menu-images';
const MAX_EDGE = 1200;
const QUALITY = 82;
const PAGE_SIZE = 100;
const APPLY = process.argv.includes('--apply');
const ALL_REMAINING = process.argv.includes('--all');
if (ALL_REMAINING && !APPLY) throw new Error('--all requires --apply');
const limitArg = process.argv.find((arg) => arg.startsWith('--limit='));
const BATCH_LIMIT = limitArg ? Number(limitArg.split('=')[1]) : 5;
if (!ALL_REMAINING && (!Number.isInteger(BATCH_LIMIT) || BATCH_LIMIT < 1 || BATCH_LIMIT > 50)) {
  throw new Error('--limit must be an integer between 1 and 50');
}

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
  const byPath = new Map();
  for (const pair of TABLE_COLUMNS) {
    const table = pair[0];
    const column = pair[1];
    // Explicit range pagination avoids PostgREST's default max-row cap.
    for (let offset = 0; ; offset += 500) {
      const result = await client.from(table)
        .select(column)
        .not(column, 'is', null)
        .range(offset, offset + 499);
      if (result.error) throw new Error('Could not read ' + table + '.' + column + ': ' + result.error.message);
      const rows = result.data || [];
      for (const row of rows) {
        const url = row[column];
        const path = storagePathFromUrl(url);
        if (!path) continue;
        if (!byPath.has(path)) byPath.set(path, []);
        byPath.get(path).push({ table, column, url });
      }
      if (rows.length < 500) break;
    }
  }
  return byPath;
}

function toWebpPath(path) {
  return path.replace(/\.(png|jpe?g)$/i, '.webp');
}

async function updateReferences(client, refs, newUrl) {
  for (const ref of refs) {
    // Do not request a specific primary-key column: the referenced tables may
    // use different primary keys, or a settings table may not expose an "id".
    const result = await client.from(ref.table)
      .update({ [ref.column]: newUrl })
      .eq(ref.column, ref.url);
    if (result.error) {
      throw new Error('DB update failed for ' + ref.table + '.' + ref.column + ': ' + result.error.message);
    }
  }
}

async function main() {
  const client = createClient(requiredEnv('SUPABASE_URL'), requiredEnv('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  console.log('Mode: ' + (APPLY ? 'APPLY (originals retained)' : 'DRY RUN'));
  console.log('Bucket: ' + BUCKET);

  const results = await Promise.all([listFolder(client, ''), collectReferences(client)]);
  const objects = results[0];
  const references = results[1];
  const existingPaths = new Set(objects.map((object) => object.path));
  const allCandidates = objects.filter((object) =>
    /\.(png|jpe?g)$/i.test(object.path) && references.has(object.path)
  );
  const candidates = APPLY && !ALL_REMAINING ? allCandidates.slice(0, BATCH_LIMIT) : allCandidates;
  const unreferenced = objects.filter((object) =>
    /\.(png|jpe?g)$/i.test(object.path) && !references.has(object.path)
  );

  console.log('Objects found: ' + objects.length);
  console.log('Referenced PNG/JPG/JPEG candidates: ' + allCandidates.length);
  if (APPLY) console.log(ALL_REMAINING ? 'This run will process all remaining referenced raster candidates.' : 'This batch will process at most: ' + BATCH_LIMIT);
  console.log('Unreferenced raster files (left untouched): ' + unreferenced.length);

  let sourceBytes = 0;
  let webpBytes = 0;
  let converted = 0;
  let skipped = 0;

  for (const object of candidates) {
    const targetPath = toWebpPath(object.path);
    const refs = references.get(object.path) || [];
    sourceBytes += object.size;

    if (!APPLY) {
      console.log('PLAN ' + object.path + ' (' + object.size + ' bytes) -> ' + targetPath + '; refs=' + refs.length);
      continue;
    }

    let outputBytes = 0;
    const download = await client.storage.from(BUCKET).download(object.path);
    if (download.error || !download.data) {
      throw new Error('Download failed for ' + object.path + ': ' + (download.error && download.error.message || 'empty response'));
    }
    const input = Buffer.from(await download.data.arrayBuffer());
    const output = await sharp(input, { failOn: 'error' })
      .rotate()
      .resize({ width: MAX_EDGE, height: MAX_EDGE, fit: 'inside', withoutEnlargement: true })
      .webp({ quality: QUALITY, effort: 5 })
      .toBuffer();

    if (output.length >= input.length) {
      console.log('SKIP no size benefit: ' + object.path + ' (' + input.length + ' -> ' + output.length + ' bytes)');
      skipped++;
      continue;
    }

    if (existingPaths.has(targetPath)) {
      // Resume only when the existing destination is byte-for-byte identical
      // to the deterministic conversion of this exact source image.
      const existingDownload = await client.storage.from(BUCKET).download(targetPath);
      if (existingDownload.error || !existingDownload.data) {
        throw new Error('Existing destination cannot be verified: ' + targetPath);
      }
      const existingBuffer = Buffer.from(await existingDownload.data.arrayBuffer());
      if (!existingBuffer.equals(output)) {
        console.log('SKIP destination collision; existing WebP differs from source conversion: ' + targetPath);
        skipped++;
        continue;
      }
      console.log('RESUME verified matching WebP destination: ' + targetPath);
    } else {
      const upload = await client.storage.from(BUCKET).upload(targetPath, output, {
        contentType: 'image/webp',
        cacheControl: '31536000',
        upsert: false,
      });
      if (upload.error) throw new Error('WebP upload failed for ' + targetPath + ': ' + upload.error.message);
      existingPaths.add(targetPath);
      outputBytes = output.length;
    }

    // Validate the destination before changing any database URL.
    const targetDownload = await client.storage.from(BUCKET).download(targetPath);
    if (targetDownload.error || !targetDownload.data) {
      throw new Error('Destination WebP is missing or unreadable: ' + targetPath);
    }
    const targetBuffer = Buffer.from(await targetDownload.data.arrayBuffer());
    const targetMetadata = await sharp(targetBuffer, { failOn: 'error' }).metadata();
    if (targetMetadata.format !== 'webp') {
      throw new Error('Destination is not a valid WebP image: ' + targetPath);
    }

    const publicResult = client.storage.from(BUCKET).getPublicUrl(targetPath);
    const uniqueRefs = [...new Map(refs.map((ref) => [
      ref.table + '|' + ref.column + '|' + ref.url, ref,
    ])).values()];
    await updateReferences(client, uniqueRefs, publicResult.data.publicUrl);

    for (const ref of uniqueRefs) {
      const verify = await client.from(ref.table)
        .select('*', { count: 'exact', head: true })
        .eq(ref.column, ref.url);
      if (verify.error) throw new Error('Reference verification failed: ' + verify.error.message);
      if (verify.count) {
        throw new Error('Stale references remain in ' + ref.table + '.' + ref.column + ': ' + verify.count);
      }
    }

    converted++;
    webpBytes += outputBytes;
    existingPaths.add(targetPath);
    console.log('OK ' + object.path + ' -> ' + targetPath + '; new WebP bytes=' + outputBytes + '; DB references updated and verified');
  }

  console.log('\nSummary');
  console.log('Mode: ' + (APPLY ? 'APPLY' : 'DRY RUN'));
  console.log('Candidates: ' + candidates.length + '; converted: ' + converted + '; skipped: ' + skipped);
  if (APPLY) {
    console.log('Converted source bytes: ' + sourceBytes + '; WebP bytes: ' + webpBytes);
    console.log('Original files were NOT deleted. Verify the app before cleanup.');
  } else {
    console.log('Dry run only: no uploads, database changes, or deletions were performed.');
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
