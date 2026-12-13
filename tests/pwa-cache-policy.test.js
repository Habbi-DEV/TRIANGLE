import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../vite.config.ts', import.meta.url), 'utf8');

test('PWA precaches the app shell but not the full product-image library', () => {
  assert.match(source, /globPatterns:\s*\['\*\*\/\*\.\{js,css,html,svg,woff2\}'\]/);
  assert.doesNotMatch(source, /globPatterns:\s*\[[^\]]*\b(?:png|jpe?g|webp)\b/s);
});

test('all manifest icons remain explicitly included in the precache', () => {
  for (const asset of [
    'icons/favicon-16.png',
    'icons/favicon-32.png',
    'icons/apple-touch-icon.png',
    'icons/icon-192.png',
    'icons/icon-512.png',
    'icons/icon-192-maskable.png',
    'icons/icon-512-maskable.png',
    'favicon.svg',
  ]) {
    assert.ok(source.includes(`'${asset}'`), `${asset} must remain precached`);
  }
});

test('images are still cached on first use and reused offline', () => {
  assert.match(source, /request\.destination === 'image' \|\| url\.pathname\.startsWith\('\/images\/'\)/);
  assert.match(source, /cacheName: 'triangle-images'[\s\S]*?handler: 'CacheFirst'/);
  assert.match(source, /cacheName: 'triangle-images'[\s\S]*?expiration: \{ maxEntries: 150, maxAgeSeconds: 60 \* 60 \* 24 \* 30 \}/);
});

test('sensitive API routes remain excluded from runtime cache', () => {
  assert.match(source, /SECURITY: sensitive APIs \(orders\/driver-orders\/stats\/staff\) are[\s\S]*?NetworkOnly/);
});
