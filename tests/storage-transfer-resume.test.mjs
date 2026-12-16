import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { transferObjects } from '../scripts/storage-transfer-core.mjs';

const hash = (bytes) => createHash('sha256').update(bytes).digest('hex');
const files = [
  { path: 'Categories/a.webp', size: 3, mime: 'image/webp', bytes: Buffer.from('one') },
  { path: 'Supplements/b.webp', size: 3, mime: 'image/webp', bytes: Buffer.from('two') },
  { path: 'Menu/c.webp', size: 5, mime: 'image/webp', bytes: Buffer.from('three') },
];
const inventory = files.map(({ path, size, mime }) => ({ path, size, mime }));

function harness(initial = []) {
  const qa = new Map(initial.map((file) => [file.path, Buffer.from(file.bytes)]));
  const uploads = [];
  const io = {
    qa,
    uploads,
    downloadSource: async (path) => {
      const file = files.find((item) => item.path === path);
      if (!file) throw new Error('Missing source fixture: ' + path);
      return Buffer.from(file.bytes);
    },
    downloadQa: async (path) => {
      if (!qa.has(path)) throw new Error('QA object not found: ' + path);
      return Buffer.from(qa.get(path));
    },
    uploadQa: async (path, bytes) => {
      if (qa.has(path)) throw new Error('Object already exists: ' + path);
      uploads.push(path);
      qa.set(path, Buffer.from(bytes));
    },
  };
  return io;
}

test('resumes after an interruption without re-uploading verified objects', async () => {
  const io = harness();
  let interrupted = false;
  await assert.rejects(
    transferObjects({
      sourceFiles: inventory, qaFiles: [], ...io, hash, apply: true,
      uploadQa: async (path, bytes, mime) => {
        await io.uploadQa(path, bytes, mime);
        if (path === files[0].path && !interrupted) {
          interrupted = true;
          throw new Error('simulated process interruption after first upload');
        }
      },
    }),
    /simulated process interruption/,
  );
  assert.equal(io.qa.size, 1);
  assert.deepEqual([...io.qa.keys()], [files[0].path]);

  const result = await transferObjects({
    sourceFiles: inventory,
    qaFiles: [...io.qa].map(([path, bytes]) => {
      const file = files.find((item) => item.path === path);
      return { path, size: bytes.length, mime: file.mime };
    }),
    ...io,
    hash,
    apply: true,
  });
  assert.equal(result.copied, 2);
  assert.equal(result.alreadyVerified.size, 1);
  assert.equal(io.qa.size, 3);
  assert.deepEqual(io.uploads, [files[0].path, files[1].path, files[2].path]);
  for (const file of files) assert.deepEqual(io.qa.get(file.path), file.bytes);
});

test('refuses a conflicting existing QA object before uploading anything', async () => {
  const conflicting = { ...files[0], bytes: Buffer.from('bad') };
  const io = harness([conflicting]);
  await assert.rejects(
    transferObjects({
      sourceFiles: inventory,
      qaFiles: [{ path: files[0].path, size: 3, mime: 'image/webp' }],
      ...io,
      hash,
      apply: true,
    }),
    /does not match Production/,
  );
  assert.equal(io.uploads.length, 0);
  assert.equal(io.qa.size, 1);
});

test('dry-run verifies existing objects but never uploads missing objects', async () => {
  const io = harness([{ ...files[0] }]);
  const result = await transferObjects({
    sourceFiles: inventory,
    qaFiles: [{ path: files[0].path, size: 3, mime: 'image/webp' }],
    ...io,
    hash,
    apply: false,
  });
  assert.equal(result.copied, 0);
  assert.equal(result.alreadyVerified.size, 1);
  assert.equal(io.uploads.length, 0);
  assert.equal(io.qa.size, 1);
});

test('rejects an unexpected QA path before uploading any source object', async () => {
  const io = harness();
  await assert.rejects(
    transferObjects({
      sourceFiles: inventory,
      qaFiles: [{ path: 'Unexpected/extra.webp', size: 3, mime: 'image/webp' }],
      ...io,
      hash,
      apply: true,
    }),
    /Unexpected QA object path/,
  );
  assert.equal(io.uploads.length, 0);
  assert.equal(io.qa.size, 0);
});

test('detects corrupted bytes immediately after a new QA upload', async () => {
  const io = harness();
  await assert.rejects(
    transferObjects({
      sourceFiles: [inventory[0]],
      qaFiles: [],
      ...io,
      hash,
      apply: true,
      uploadQa: async (path) => {
        io.uploads.push(path);
        io.qa.set(path, Buffer.from('corrupt'));
      },
    }),
    /SHA-256 verification failed/,
  );
  assert.equal(io.uploads.length, 1);
  assert.deepEqual(io.qa.get(files[0].path), Buffer.from('corrupt'));
});

