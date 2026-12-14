/**
 * Copy menu-images objects from Production to the isolated QA project.
 *
 * Dry run: node scripts/transfer-storage-to-qa.mjs
 * Apply:   node scripts/transfer-storage-to-qa.mjs --apply
 *
 * This script NEVER changes database URLs or writes to the source project.
 * It requires an empty destination bucket and rejects files that violate QA
 * bucket MIME/size limits before uploading anything.
 */
import { createClient } from '@supabase/supabase-js';
import { createHash } from 'node:crypto';

const BUCKET = 'menu-images';
const PAGE_SIZE = 100;
const APPLY = process.argv.includes('--apply');
const MAX_FILE_BYTES = 3 * 1024 * 1024;
const ALLOWED_MIME = new Set(['image/webp', 'image/gif']);

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error('Missing required environment variable: ' + name);
  return value;
}
function client(url, key) {
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}
async function listAll(storage, prefix = '') {
  const files = [];
  for (let offset = 0; ; offset += PAGE_SIZE) {
    const { data, error } = await storage.from(BUCKET).list(prefix, {
      limit: PAGE_SIZE, offset, sortBy: { column: 'name', order: 'asc' },
    });
    if (error) throw new Error('Cannot list ' + (prefix || '/') + ': ' + error.message);
    const page = data || [];
    for (const item of page) {
      const path = prefix ? prefix + '/' + item.name : item.name;
      if (item.id) {
        files.push({
          path,
          size: Number(item.metadata?.size ?? 0),
          mime: String(item.metadata?.mimetype ?? item.metadata?.contentType ?? '').toLowerCase(),
        });
      } else {
        files.push(...await listAll(storage, path));
      }
    }
    if (page.length < PAGE_SIZE) break;
  }
  return files;
}
function sha256(bytes) {
  return createHash('sha256').update(bytes).digest('hex');
}
async function main() {
  const sourceUrl = required('SOURCE_SUPABASE_URL');
  const sourceKey = required('SOURCE_SUPABASE_SERVICE_ROLE_KEY');
  const qaUrl = required('QA_SUPABASE_URL');
  const qaKey = required('QA_SUPABASE_SERVICE_ROLE_KEY');
  if (sourceUrl.replace(/\/$/, '') === qaUrl.replace(/\/$/, '')) {
    throw new Error('Source and QA URLs are identical; refusing to continue.');
  }
  const source = client(sourceUrl, sourceKey);
  const qa = client(qaUrl, qaKey);

  console.log('Mode: ' + (APPLY ? 'APPLY — COPY TO QA' : 'DRY RUN — READ ONLY'));
  console.log('Bucket: ' + BUCKET);
  const [sourceFiles, qaFiles, qaBucketResult] = await Promise.all([
    listAll(source.storage),
    listAll(qa.storage),
    qa.storage.getBucket(BUCKET),
  ]);
  if (qaBucketResult.error) throw new Error('Cannot inspect QA bucket: ' + qaBucketResult.error.message);
  const qaBucket = qaBucketResult.data;
  if (!qaBucket) throw new Error('QA bucket was not found: ' + BUCKET);
  if (qaFiles.length) {
    throw new Error('QA bucket is not empty (' + qaFiles.length + ' objects). Refusing to overwrite or mix data.');
  }

  const totalBytes = sourceFiles.reduce((sum, f) => sum + f.size, 0);
  const incompatible = sourceFiles.filter((f) =>
    !ALLOWED_MIME.has(f.mime) || f.size <= 0 || f.size > MAX_FILE_BYTES
  );
  console.log('Source objects: ' + sourceFiles.length);
  console.log('Total bytes: ' + totalBytes);
  console.log('QA bucket limit: ' + qaBucket.fileSizeLimit + ' bytes');
  console.log('QA allowed MIME types: ' + JSON.stringify(qaBucket.allowedMimeTypes));
  console.log('Destination objects before transfer: ' + qaFiles.length);

  if (incompatible.length) {
    console.error('Preflight failed. No objects were uploaded. Incompatible source objects:');
    for (const f of incompatible) console.error('BLOCKED ' + f.path + ' | ' + f.mime + ' | ' + f.size + ' bytes');
    throw new Error(incompatible.length + ' objects do not satisfy QA constraints.');
  }
  if (qaBucket.fileSizeLimit && sourceFiles.some((f) => f.size > qaBucket.fileSizeLimit)) {
    throw new Error('At least one source file exceeds the configured QA bucket size limit.');
  }
  if (qaBucket.allowedMimeTypes?.length &&
      sourceFiles.some((f) => !qaBucket.allowedMimeTypes.includes(f.mime))) {
    throw new Error('At least one source MIME type is not allowed by QA bucket configuration.');
  }

  console.log('Preflight passed: every source object meets the QA bucket constraints.');
  if (!APPLY) {
    console.log('Dry run complete. No files copied; source and QA remain unchanged.');
    return;
  }

  let copied = 0;
  for (const file of sourceFiles) {
    const download = await source.storage.from(BUCKET).download(file.path);
    if (download.error) throw new Error('Download failed for ' + file.path + ': ' + download.error.message);
    const bytes = Buffer.from(await download.data.arrayBuffer());
    if (bytes.length !== file.size) {
      throw new Error('Source size changed during transfer for ' + file.path);
    }
    const digest = sha256(bytes);
    const upload = await qa.storage.from(BUCKET).upload(file.path, bytes, {
      contentType: file.mime,
      cacheControl: '3600',
      upsert: false,
    });
    if (upload.error) throw new Error('QA upload failed for ' + file.path + ': ' + upload.error.message);

    const verify = await qa.storage.from(BUCKET).download(file.path);
    if (verify.error) throw new Error('QA verification download failed for ' + file.path + ': ' + verify.error.message);
    const qaBytes = Buffer.from(await verify.data.arrayBuffer());
    if (qaBytes.length !== bytes.length || sha256(qaBytes) !== digest) {
      throw new Error('SHA-256 verification failed for ' + file.path);
    }
    copied++;
    console.log('COPIED + VERIFIED ' + file.path + ' (' + bytes.length + ' bytes)');
  }

  const finalFiles = await listAll(qa.storage);
  if (finalFiles.length !== sourceFiles.length) {
    throw new Error('Final object count mismatch: source=' + sourceFiles.length + ', QA=' + finalFiles.length);
  }
  const sourcePaths = new Set(sourceFiles.map((f) => f.path));
  const missing = finalFiles.filter((f) => !sourcePaths.has(f.path));
  if (missing.length) throw new Error('Unexpected QA object paths: ' + missing.map((f) => f.path).join(', '));

  console.log('TRANSFER VERIFIED: ' + copied + ' objects, ' + totalBytes + ' source bytes.');
  console.log('No database records or image URLs were modified.');
}
main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
