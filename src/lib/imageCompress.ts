/**
 * Client-side image optimizer. Runs in the admin's browser BEFORE the file is
 * sent to /api/upload, so Supabase Storage (free plan: 1 GB storage / 5 GB
 * egress) only ever receives a small WebP instead of a multi-MB camera photo.
 *
 * - Resizes so the longest side is <= maxDim (never upscales).
 * - Re-encodes as WebP (keeps transparency for logos / PNG cut-outs).
 * - Falls back to the ORIGINAL file if anything fails (HEIC, animated GIF,
 *   old browser) or if the result would be larger than the original.
 */
export async function optimizeImage(file: File, maxDim = 1200, quality = 0.82): Promise<File> {
  try {
    if (!file.type.startsWith('image/')) return file;
    if (file.type === 'image/gif') return file; // may be animated — leave untouched

    const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
    const scale = Math.min(1, maxDim / Math.max(bitmap.width, bitmap.height));
    const w = Math.max(1, Math.round(bitmap.width * scale));
    const h = Math.max(1, Math.round(bitmap.height * scale));

    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    if (!ctx) return file;
    ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(bitmap, 0, 0, w, h);
    bitmap.close?.();

    const blob: Blob | null = await new Promise((resolve) => canvas.toBlob(resolve, 'image/webp', quality));
    // Browsers that can't encode WebP silently return PNG — don't use that.
    if (!blob || blob.type !== 'image/webp') return file;
    if (blob.size >= file.size && scale === 1) return file;

    const base = file.name.replace(/\.[^.]+$/, '') || 'image';
    return new File([blob], `${base}.webp`, { type: 'image/webp' });
  } catch {
    return file;
  }
}
