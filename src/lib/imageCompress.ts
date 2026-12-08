/**
 * Client-side image optimizer.
 *
 * Static raster images are always re-encoded as WebP before upload.
 * Animated GIFs are intentionally preserved so their animation is not lost.
 * Unsupported formats / browser encoding failures throw an explicit error;
 * they are never silently uploaded in their original format.
 */
export async function optimizeImage(
  file: File,
  maxDim = 1200,
  quality = 0.82,
): Promise<File> {
  if (!file.type.startsWith('image/')) {
    throw new Error('The selected file is not an image.');
  }

  // Preserve animation; the upload API explicitly permits GIF as an exception.
  if (file.type === 'image/gif') return file;

  let bitmap: ImageBitmap | undefined;
  try {
    bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });

    const scale = Math.min(1, maxDim / Math.max(bitmap.width, bitmap.height));
    const width = Math.max(1, Math.round(bitmap.width * scale));
    const height = Math.max(1, Math.round(bitmap.height * scale));

    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;

    const context = canvas.getContext('2d');
    if (!context) throw new Error('Your browser could not prepare this image for conversion.');

    context.imageSmoothingEnabled = true;
    context.imageSmoothingQuality = 'high';
    // Canvas starts transparent; drawing PNG/WebP transparency preserves alpha.
    context.drawImage(bitmap, 0, 0, width, height);

    const blob = await new Promise<Blob>((resolve, reject) => {
      canvas.toBlob((result) => {
        if (!result) {
          reject(new Error('WebP conversion failed in this browser.'));
          return;
        }
        if (result.type !== 'image/webp') {
          reject(new Error('This browser does not support WebP image conversion.'));
          return;
        }
        resolve(result);
      }, 'image/webp', quality);
    });

    const baseName = file.name.replace(/\.[^.]+$/, '') || 'image';
    return new File([blob], `${baseName}.webp`, {
      type: 'image/webp',
      lastModified: Date.now(),
    });
  } catch (error) {
    if (error instanceof Error && /WebP|browser|image|convert|prepare/i.test(error.message)) {
      throw error;
    }
    throw new Error(
      'Could not convert this image to WebP. Please use a supported JPG or PNG image, or try another browser.',
    );
  } finally {
    bitmap?.close();
  }
}
