import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../vite.config.ts', import.meta.url), 'utf8');
const menuPage = readFileSync(new URL('../src/pages/MenuPage.tsx', import.meta.url), 'utf8');
const productsApi = readFileSync(new URL('../api/products.js', import.meta.url), 'utf8');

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
  assert.match(source, /handler: 'CacheFirst'[\s\S]*?cacheName: 'triangle-images'/);
  assert.match(source, /cacheName: 'triangle-images'[\s\S]*?expiration: \{ maxEntries: 150, maxAgeSeconds: 60 \* 60 \* 24 \* 30 \}/);
});

test('private API responses and manager product data use NetworkOnly', () => {
  for (const path of [
    '/api/products',
    '/api/orders',
    '/api/driver-orders',
    '/api/stats',
    '/api/staff',
    '/api/inventory',
    '/api/tables',
    '/api/upload',
    '/api/push',
  ]) {
    assert.ok(source.includes(`'${path}'`), `${path} must be in the private API matcher`);
  }
  assert.match(source, /handler: 'NetworkOnly'/);
  assert.match(source, /url\.searchParams\.get\('schema'\) === '1'/);
});

test('variant GET never exposes stock or hidden variants to public callers', () => {
  const start = productsApi.indexOf('async function handleProductVariants');
  const end = productsApi.indexOf('async function handleProductImages', start);
  const handler = productsApi.slice(start, end);
  assert.match(handler, /const isStaffCall = !!req\.headers\.authorization/);
  assert.match(handler, /if \(isStaffCall && !\(await requireManager\(req, res\)\)\) return;/);
  assert.match(handler, /if \(isStaffCall\) return res\.status\(200\)\.json\(data \|\| \[\]\)/);
  assert.match(handler, /\.filter\(\(variant\) => variant\.is_available\)/);
  assert.match(handler, /const \{ stock, \.\.\.publicVariant \} = variant/);
  assert.match(handler, /in_stock: \(stock \?\? 0\) > 0/);
});

test('all product and variant stock changes use atomic inventory RPCs', () => {
  assert.match(productsApi, /supabase\.rpc\('set_inventory_stock'/);
  assert.doesNotMatch(productsApi, /stockDelta|inventory_logs'\)\.insert/);
  const variantStart = productsApi.indexOf('async function handleProductVariants');
  const variantEnd = productsApi.indexOf('async function handleProductImages', variantStart);
  const variantHandler = productsApi.slice(variantStart, variantEnd);
  assert.match(variantHandler, /stock: 0/);
  assert.match(variantHandler, /p_variant_id: data\.id, p_target_stock: stockN/);
  assert.match(variantHandler, /p_variant_id: vid, p_target_stock: targetStock/);
  const productStart = productsApi.indexOf('if (req.method === \'POST\')', productsApi.indexOf('const PRODUCT_UPDATE_ALLOW'));
  const productHandler = productsApi.slice(productStart);
  assert.match(productHandler, /stock: 0, is_available/);
  assert.match(productHandler, /p_variant_id: null, p_target_stock: stockN/);
  assert.match(productHandler, /p_variant_id: null, p_target_stock: targetStock/);
  assert.match(productHandler, /Keep the same lock order as checkout: pack_items first, then products/);
});

test('only explicitly public products are cached by the customer menu', () => {
  assert.ok(menuPage.includes("fetch('/api/products?public=1')"));
  assert.match(source, /url\.searchParams\.get\('public'\) === '1'/);
  assert.match(source, /url\.searchParams\.get\('public'\) !== '1'/);
  assert.match(productsApi, /req\.query\.public !== '1' && !!req\.headers\.authorization/);
  assert.match(productsApi, /if \(isStaffCall && !\(await requireManager\(req, res\)\)\) return;/);
});

test('sensitive APIs are not added to the public stale-while-revalidate rule', () => {
  const menuRule = source.slice(source.indexOf('// Public customer menu data'), source.indexOf('// Restaurant settings'));
  assert.ok(menuRule.includes("url.pathname.startsWith('/api/categories')"));
  assert.ok(menuRule.includes("url.searchParams.get('public') === '1'"));
  assert.ok(!menuRule.includes("url.pathname === '/api/orders'"));
});
