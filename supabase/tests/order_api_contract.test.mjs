import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = (path) => readFile(new URL(path, import.meta.url), 'utf8');

test('customer checkout posts orders through the shared API', async () => {
  const source = await read('../../src/components/customer/CartSheet.tsx');
  assert.match(source, /api\s*<Order>\s*\(\s*['"]\/api\/orders['"]/);
  assert.match(source, /method:\s*['"]POST['"]/);
});

test('cashier checkout posts orders through the shared API', async () => {
  const source = await read('../../src/pages/admin/RegisterPage.tsx');
  assert.match(source, /api\s*<Order>\s*\(\s*['"]\/api\/orders['"]/);
  assert.match(source, /method:\s*['"]POST['"]/);
});

test('orders API uses the server-side database client', async () => {
  const source = await read('../../api/orders.js');
  assert.match(source, /from\s+['"]\.\/\_lib\/db-client\.js['"]/);
  assert.match(source, /\.from\(['"]orders['"]\)\.insert\(/);
  assert.match(source, /\.from\(['"]order_items['"]\)\s*\.insert\(/);
});

test('server-side database client uses the service-role secret', async () => {
  const source = await read('../../api/_lib/db-client.js');
  assert.match(source, /process\.env\.SUPABASE_SERVICE_ROLE_KEY/);
  assert.doesNotMatch(source, /VITE_SUPABASE_SERVICE_ROLE_KEY/);
});

test('order prices are derived from database product and variant records', async () => {
  const source = await read('../../api/orders.js');
  assert.match(source, /supabase\.from\(['"]products['"]\)\.select\(['"]\*['"]\)/);
  assert.match(source, /const basePrice\s*=\s*variant\s*\?\s*Number\(variant\.price\)\s*:\s*Number\(p\.price\)/);
  assert.match(source, /const total\s*=\s*Math\.max\(0,\s*Math\.round\(\(subtotal \+ delivery_fee\)/);
});
