// One-off: shrink the images ALREADY in the Supabase bucket, in place.
// Same path + same format => URLs stored in the DB keep working, no SQL needed.
//
//   npm i -D sharp
//   SUPABASE_URL=https://xxxx.supabase.co SUPABASE_SERVICE_ROLE_KEY=... node scripts/optimize-existing-images.mjs          # dry run
//   ... node scripts/optimize-existing-images.mjs --apply                                                                   # really overwrite
import { createClient } from '@supabase/supabase-js';
import sharp from 'sharp';

const BUCKET = 'menu-images';
const APPLY = process.argv.includes('--apply');
const MAX_DIM = { Logo: 512, Categories: 600, Variants: 600, Sauces: 600, Supplements: 600, Banniere: 1600, 'Menu Triangle': 1200 };
const MIN_BYTES = 150 * 1024; // skip files that are already small

const sb = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY);

async function listAll(prefix = '') {
  const out = [];
  const { data, error } = await sb.storage.from(BUCKET).list(prefix, { limit: 1000 });
  if (error) throw error;
  for (const it of data) {
    const path = prefix ? `${prefix}/${it.name}` : it.name;
    if (it.id === null) out.push(...(await listAll(path)));
    else out.push({ path, size: it.metadata?.size ?? 0 });
  }
  return out;
}

let before = 0, after = 0;
for (const f of await listAll()) {
  const ext = f.path.split('.').pop().toLowerCase();
  if (!['jpg', 'jpeg', 'png', 'webp'].includes(ext) || f.size < MIN_BYTES) continue;
  const folder = f.path.split('/')[0];
  const max = MAX_DIM[folder] ?? 1200;

  const { data: blob, error } = await sb.storage.from(BUCKET).download(f.path);
  if (error) { console.warn('skip', f.path, error.message); continue; }
  const input = Buffer.from(await blob.arrayBuffer());

  let img = sharp(input).rotate().resize({ width: max, height: max, fit: 'inside', withoutEnlargement: true });
  if (ext === 'png') img = img.png({ compressionLevel: 9, palette: true, quality: 85 });
  else if (ext === 'webp') img = img.webp({ quality: 80 });
  else img = img.jpeg({ quality: 80, mozjpeg: true });
  const output = await img.toBuffer();

  if (output.length >= input.length) continue;
  before += input.length; after += output.length;
  console.log(`${APPLY ? 'OPT ' : 'DRY '} ${f.path}: ${(input.length / 1024) | 0} KB -> ${(output.length / 1024) | 0} KB`);
  if (APPLY) {
    const type = ext === 'png' ? 'image/png' : ext === 'webp' ? 'image/webp' : 'image/jpeg';
    const { error: upErr } = await sb.storage.from(BUCKET).upload(f.path, output, { contentType: type, upsert: true, cacheControl: '31536000' });
    if (upErr) console.warn('  upload failed', upErr.message);
  }
}
console.log(`\nTotal: ${(before / 1048576).toFixed(1)} MB -> ${(after / 1048576).toFixed(1)} MB ${APPLY ? '(applied)' : '(dry run, nothing changed)'}`);
