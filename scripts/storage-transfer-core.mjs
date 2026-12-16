/**
 * Resumable, checksum-verified object transfer core.
 * All I/O is injected so the behavior can be tested without Supabase credentials.
 */
export async function transferObjects({
  sourceFiles,
  qaFiles,
  downloadSource,
  downloadQa,
  uploadQa,
  hash,
  apply = false,
  log = () => {},
}) {
  const sourceByPath = new Map(sourceFiles.map((file) => [file.path, file]));
  const alreadyVerified = new Set();

  // Verify every existing destination object before uploading anything.
  for (const qaFile of qaFiles) {
    const sourceFile = sourceByPath.get(qaFile.path);
    if (!sourceFile) {
      throw new Error('Unexpected QA object path: ' + qaFile.path);
    }
    if (qaFile.size !== sourceFile.size || qaFile.mime !== sourceFile.mime) {
      throw new Error('Existing QA metadata conflicts with Production for ' + qaFile.path +
        '; no new files were uploaded.');
    }
    const [sourceBytes, qaBytes] = await Promise.all([
      downloadSource(sourceFile.path),
      downloadQa(qaFile.path, 'QA'),
    ]);
    if (sourceBytes.length !== sourceFile.size || qaBytes.length !== sourceBytes.length ||
        hash(qaBytes) !== hash(sourceBytes)) {
      throw new Error('Existing QA object does not match Production: ' + qaFile.path +
        '; no new files were uploaded.');
    }
    alreadyVerified.add(qaFile.path);
    log('ALREADY PRESENT + VERIFIED ' + qaFile.path);
  }

  log('Existing QA objects verified for safe resume: ' + alreadyVerified.size);
  if (!apply) return { copied: 0, alreadyVerified };

  let copied = 0;
  for (const file of sourceFiles) {
    if (alreadyVerified.has(file.path)) continue;
    const bytes = await downloadSource(file.path);
    if (bytes.length !== file.size) {
      throw new Error('Production size changed during transfer for ' + file.path);
    }
    const digest = hash(bytes);
    await uploadQa(file.path, bytes, file.mime);
    const qaBytes = await downloadQa(file.path, 'QA verification');
    if (qaBytes.length !== bytes.length || hash(qaBytes) !== digest) {
      throw new Error('SHA-256 verification failed for ' + file.path);
    }
    copied++;
    log('COPIED + VERIFIED ' + file.path + ' (' + bytes.length + ' bytes)');
  }
  return { copied, alreadyVerified };
}
