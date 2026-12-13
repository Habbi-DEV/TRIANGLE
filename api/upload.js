import supabase from './_lib/db-client.js';
import { setCors, requireAdmin } from './_lib/auth.js';
import { protectApi, internalError, audit, rateLimit  } from './_lib/validate.js';

const EXT_MIME = {
  gif: 'image/gif',
  webp: 'image/webp',
};
// Keep the raw image below 3 MB so its Base64 JSON payload stays below Vercel's 4.5 MB request-body limit.
const MAX_BYTES = 3 * 1024 * 1024;
const ALLOWED_FOLDERS = new Set(['Banniere', 'Categories', 'Logo', 'Menu Triangle', 'Sauces', 'Supplements', 'Variants']);
const DEFAULT_FOLDER = 'Menu Triangle';

// Validate the actual container signature, not just the filename or client MIME.
function hasValidSignature(buf, ext) {
  if (ext === 'gif') {
    const header = buf.subarray(0, 6).toString('ascii');
    return header === 'GIF87a' || header === 'GIF89a';
  }
  if (ext === 'webp') {
    return buf.length >= 12
      && buf.toString('ascii', 0, 4) === 'RIFF'
      && buf.toString('ascii', 8, 12) === 'WEBP';
  }
  return false;
}

export default async function handler(req, res) {
  if (!protectApi(req, res)) return;
  setCors(req, res, 'POST, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();

  try {
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });
    const admin = await requireAdmin(req, res);
    if (!admin) return;
    if (!rateLimit(req, res, { max: 20, windowMs: 60_000, key: 'upload' })) return;

    const { fileName, fileBase64, contentType, folder } = req.body || {};
    if (!fileName || !fileBase64) return res.status(400).json({ error: 'fileName and fileBase64 are required' });
    if (typeof fileBase64 !== 'string' || fileBase64.length > Math.ceil(MAX_BYTES * 4 / 3) + 1024) {
      return res.status(413).json({ error: 'Image is too large (max 3 MB)' });
    }

    const targetFolder = ALLOWED_FOLDERS.has(folder) ? folder : DEFAULT_FOLDER;
    const ext = String(fileName).split('.').pop()?.toLowerCase();
    const resolvedType = EXT_MIME[ext];
    if (!resolvedType) {
      return res.status(415).json({ error: 'Only WebP images are accepted. Animated GIF is allowed to preserve animation.' });
    }
    if (contentType !== resolvedType) {
      return res.status(400).json({ error: 'File extension does not match its content type' });
    }

    let buffer;
    try {
      buffer = Buffer.from(fileBase64, 'base64');
    } catch {
      return res.status(400).json({ error: 'Invalid file encoding' });
    }
    if (buffer.length > MAX_BYTES) return res.status(413).json({ error: 'Image is too large (max 3 MB)' });
    if (buffer.length === 0) return res.status(400).json({ error: 'Empty file' });
    if (!hasValidSignature(buffer, ext)) {
      return res.status(400).json({ error: 'File content does not match its extension and MIME type' });
    }
    // Retain the existing defense against obvious script / polyglot payloads.
    const head = buffer.subarray(0, 512).toString('latin1').toLowerCase();
    if (head.includes('<script') || head.includes('<html') || head.includes('<?php')) {
      return res.status(400).json({ error: 'Suspicious file content rejected' });
    }

    const base = String(fileName).split('/').pop().replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 100);
    const safeName = `${targetFolder}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}-${base}`;
    if (safeName.includes('..')) return res.status(400).json({ error: 'Invalid file name' });

    const { error } = await supabase.storage.from('menu-images')
      .upload(safeName, buffer, { contentType: resolvedType, upsert: false, cacheControl: '31536000' });
    if (error) return internalError(res, error, 'upload');
    await audit(supabase, { actorId: admin.id, action: 'media.upload', entity: 'storage', entityId: safeName });

    const { data: urlData } = supabase.storage.from('menu-images').getPublicUrl(safeName);
    return res.status(200).json({ url: urlData.publicUrl });
  } catch (err) {
    return internalError(res, err, 'upload API error');
  }
}
