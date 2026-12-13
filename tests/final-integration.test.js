import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';

const apiHandlers = [
  'api/categories.js',
  'api/driver-orders.js',
  'api/inventory.js',
  'api/orders.js',
  'api/products.js',
  'api/push.js',
  'api/sauces.js',
  'api/staff.js',
  'api/stats.js',
  'api/tables.js',
  'api/upload.js',
  'api/settings.js',
];

test('all API handlers enforce the shared protection before route logic', () => {
  for (const path of apiHandlers) {
    const source = readFileSync(path, 'utf8');
    assert.match(source, /\bprotectApi\b/, path + ' imports or calls protectApi');
    assert.match(source, /if \(!protectApi\(req, res\)\) return;/, path + ' protects before CORS and route logic');
  }
});

test('product endpoint preserves atomic inventory and public stock redaction', () => {
  const source = readFileSync('api/products.js', 'utf8');
  assert.match(source, /set_inventory_stock/);
  assert.match(source, /req\.query\.public !== '1' && !!req\.headers\.authorization/);
  assert.match(source, /if \(isStaffCall && !\(await requireManager\(req, res\)\)\) return;/);
  assert.match(source, /const \{ stock, \.\.\.rest \} = p;/);
  assert.match(source, /\.\.\.\(isStaffCall \? p : rest\)/);
});

test('schema endpoint remains admin-only and non-cacheable', () => {
  const source = readFileSync('api/settings.js', 'utf8');
  assert.match(source, /req\.query\?\.schema === '1'/);
  assert.match(source, /requireAdmin\(req, res\)/);
  assert.match(source, /Cache-Control', 'private, no-store'/);
});

test('PWA caches only explicit public menu data and keeps private API routes network-only', () => {
  const source = readFileSync('vite.config.ts', 'utf8');
  assert.match(source, /NetworkOnly/);
  assert.match(source, /\/api\/orders/);
  assert.match(source, /triangle-images/);
  assert.match(source, /public/);
});

test('public SQL assets and deprecated middleware are absent', () => {
  assert.equal(existsSync('middleware.ts'), false);
  const publicFiles = readdirSync('public', { recursive: true }).map(String);
  assert.equal(publicFiles.some((path) => path.toLowerCase().endsWith('.sql')), false);
  assert.equal(existsSync('supabase/schema.sql'), true);
  assert.equal(existsSync('docs/sql-archive/README.md'), true);
});

test('legacy public order reads use a mask that excludes the delivery OTP', () => {
  const source = readFileSync('api/orders.js', 'utf8');
  assert.match(source, /maskLegacyOrderForCustomer/);
  assert.match(source, /safeLegacyOrder/);
});
