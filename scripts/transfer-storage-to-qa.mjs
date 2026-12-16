/**
 * Copy menu-images objects from Production to the isolated QA project.
 *
 * Dry run: node scripts/transfer-storage-to-qa.mjs
 * Apply:   node scripts/transfer-storage-to-qa.mjs --apply
 *
 * This script NEVER changes database URLs or writes to the source project.
 * It validates the actual QA bucket configuration before uploading anything.
 * Apply is resumable: already-present objects are skipped only after their
 * bytes are verified against Production. Conflicts abort before new uploads.
 */
import { createClient } from '@supabase/supabase-js';
import { createHash } from 'node:crypto';

const BUCKET = 'menu-images';
const PAGE_SIZE = 100;
const APPLY = process.argv.includes('--apply');
const EMPTY_FOLDER_MARKER = '.emptyFolderPlaceholder';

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
      if (item.id !== null && item.id !== undefined) {
        const rawSize = item.metadata?.size ?? item.metadata?.contentLength;
        const size = rawSize === undefined || rawSize === null ? Number.NaN : Number(rawSize);
        const mime = String(
          item.metadata?.mimetype ?? item.metadata?.contentType ?? item.metadata?.content_type ?? ''
        ).toLowerCase();
        if (item.name === EMPTY_FOLDER_MARKER && size === 0) {
          console.log('IGNORED empty folder marker: ' + path);
          continue;
        }
        files.push({ path, size, mime });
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
async function downloadBytes(storage, path, label) {
  const result = await storage.from(BUCKET).download(path);
  if (result.error) throw new Error(label + ' download failed for ' + path + ': ' + result.error.message);
  return Buffer.from(await result.data.arrayBuffer());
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

  const bucketFileSizeLimit = Number(qaBucket.fileSizeLimit ?? qaBucket.file_size_limit);
  const bucketAllowedMimeTypes = qaBucket.allowedMimeTypes ?? qaBucket.allowed_mime_types;
  if (!Number.isFinite(bucketFileSizeLimit) || bucketFileSizeLimit <= 0) {
    throw new Error('QA bucket file size limit is missing or invalid; refusing to continue.');
  }
  if (!Array.isArray(bucketAllowedMimeTypes) || bucketAllowedMimeTypes.length === 0) {
    throw new Error('QA bucket allowed MIME types are missing or invalid; refusing to continue.');
  }
  const allowedMime = new Set(bucketAllowedMimeTypes.map((value) => String(value).toLowerCase()));
  const totalBytes = sourceFiles.reduce((sum, file) => sum + file.size, 0);
  const incompatible = sourceFiles.filter((file) =>
    !allowedMime.has(file.mime) || !Number.isSafeInteger(file.size) ||
    file.size <= 0 || file.size > bucketFileSizeLimit
  );
  const hasDuplicatePaths = (files) => {
    const paths = new Set();
    for (const file of files) {
      if (paths.has(file.path)) return true;
      paths.add(file.path);
    }
    return false;
  };
  if (hasDuplicatePaths(sourceFiles)) {
    throw new Error('Production listing contains duplicate object paths; refusing to continue.');
  }
  if (hasDuplicatePaths(qaFiles)) {
    throw new Error('QA listing contains duplicate object paths; refusing to continue.');
  }
  const sourceByPath = new Map(sourceFiles.map((file) => [file.path, file]));
  const unexpected = qaFiles.filter((file) => !sourceByPath.has(file.path));

  console.log('Source objects (excluding empty folder markers): ' + sourceFiles.length);
  console.log('Total bytes: ' + totalBytes);
  console.log('QA bucket limit: ' + bucketFileSizeLimit + ' bytes');
  console.log('QA allowed MIME types: ' + JSON.stringify([...allowedMime]));
  console.log('Destination objects before transfer: ' + qaFiles.length);

  if (incompatible.length) {
    console.error('Preflight failed. Incompatible source objects:');
    for (const file of incompatible) console.error('BLOCKED ' + file.path + ' | ' + file.mime + ' | ' + file.size + ' bytes');
    throw new Error(incompatible.length + ' objects do not satisfy QA constraints.');
  }
  if (unexpected.length) {
    throw new Error('QA contains unexpected object paths; refusing to modify it: ' +
      unexpected.map((file) => file.path).join(', '));
  }

  // Validate every existing QA object before making any new upload. This makes
  // reruns safe after interruption and prevents silently accepting collisions.
  const alreadyVerified = new Set();
  for (const qaFile of qaFiles) {
    const sourceFile = sourceByPath.get(qaFile.path);
    if (qaFile.size !== sourceFile.size || qaFile.mime !== sourceFile.mime) {
      throw new Error('Existing QA metadata conflicts with Production for ' + qaFile.path +
        '; no new files were uploaded.');
    }
    const [sourceBytes, qaBytes] = await Promise.all([
      downloadBytes(source.storage, sourceFile.path, 'Production'),
      downloadBytes(qa.storage, qaFile.path, 'QA'),
    ]);
    if (sourceBytes.length !== sourceFile.size || qaBytes.length !== sourceBytes.length ||
        sha256(qaBytes) !== sha256(sourceBytes)) {
      throw new Error('Existing QA object does not match Production: ' + qaFile.path +
        '; no new files were uploaded.');
    }
    alreadyVerified.add(qaFile.path);
    console.log('ALREADY PRESENT + VERIFIED ' + qaFile.path);
  }

  console.log('Preflight passed: all Production objects meet QA constraints.');
  console.log('Existing QA objects verified for safe resume: ' + alreadyVerified.size);
  if (!APPLY) {
    console.log('Dry run complete. No files copied; source and QA remain unchanged.');
    return;
  }

  let copied = 0;
  for (const file of sourceFiles) {
    if (alreadyVerified.has(file.path)) continue;
    const bytes = await downloadBytes(source.storage, file.path, 'Production');
    if (bytes.length !== file.size) {
      throw new Error('Production size changed during transfer for ' + file.path);
    }
    const digest = sha256(bytes);
    const upload = await qa.storage.from(BUCKET).upload(file.path, bytes, {
      contentType: file.mime,
      cacheControl: '3600',
      upsert: false,
    });
    if (upload.error) {
      throw new Error('QA upload failed for ' + file.path + ': ' + upload.error.message);
    }
    const qaBytes = await downloadBytes(qa.storage, file.path, 'QA verification');
    if (qaBytes.length !== bytes.length || sha256(qaBytes) !== digest) {
      throw new Error('SHA-256 verification failed for ' + file.path);
    }
    copied++;
    console.log('COPIED + VERIFIED ' + file.path + ' (' + bytes.length + ' bytes)');
  }

  const finalFiles = await listAll(qa.storage);
  if (finalFiles.length !== sourceFiles.length) {
    throw new Error('Final object count mismatch: source=' + sourceFiles.length +
      ', QA=' + finalFiles.length + '. Rerun apply to safely resume after reviewing the error.');
  }
  const finalByPath = new Map(finalFiles.map((file) => [file.path, file]));
  for (const sourceFile of sourceFiles) {
    const finalFile = finalByPath.get(sourceFile.path);
    if (!finalFile || finalFile.size !== sourceFile.size || finalFile.mime !== sourceFile.mime) {
      throw new Error('Final QA inventory mismatch for ' + sourceFile.path +
        '. Rerun apply to safely resume after reviewing the error.');
    }
    const [sourceBytes, qaBytes] = await Promise.all([
      downloadBytes(source.storage, sourceFile.path, 'Final Production verification'),
      downloadBytes(qa.storage, sourceFile.path, 'Final QA verification'),
    ]);
    if (sourceBytes.length !== sourceFile.size || qaBytes.length !== sourceBytes.length ||
        sha256(qaBytes) !== sha256(sourceBytes)) {
      throw new Error('Final SHA-256 verification failed for ' + sourceFile.path +
        '. Rerun apply to safely resume after reviewing the error.');
    }
    console.log('FINAL SHA-256 VERIFIED ' + sourceFile.path);
  }

  console.log('TRANSFER VERIFIED: ' + sourceFiles.length + ' objects, ' + totalBytes +
    ' source bytes; newly copied=' + copied + ', safely resumed=' + alreadyVerified.size + '.');
  console.log('No database records or image URLs were modified.');
}
main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
