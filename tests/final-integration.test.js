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

test('driver online status uses the authenticated server route after profile UPDATE is revoked', () => {
  const driverApi = readFileSync('api/driver-orders.js', 'utf8');
  const hook = readFileSync('src/hooks/useDriverOnlineStatus.ts', 'utf8');
  const profileMigration = readFileSync('supabase/migrations/20261211190000_restrict_profile_updates.sql', 'utf8');

  assert.match(driverApi, /action === 'set_online'/);
  assert.match(driverApi, /typeof req\.body\?\.is_online !== 'boolean'/);
  assert.match(driverApi, /\.eq\('id', user\.id\)/);
  assert.match(hook, /api\('\/api\/driver-orders'/);
  assert.doesNotMatch(hook, /supabase\.from\('profiles'\)\.update/);
  assert.match(profileMigration, /revoke update on table public\.profiles from public, anon, authenticated/i);
  assert.match(profileMigration, /grant update on table public\.profiles to service_role/i);
});

test('driver feeds do not subscribe to raw order rows or expose secret columns via RLS', () => {
  const migration = readFileSync('supabase/migrations/20261211180000_restrict_order_driver_rls.sql', 'utf8');
  const driverHook = readFileSync('src/hooks/useDriverOrders.ts', 'utf8');
  assert.doesNotMatch(migration, /create policy orders_driver_scope_read/i);
  assert.match(migration, /delivery_otp\/access_token/);
  assert.doesNotMatch(driverHook, /\.on\(\s*['"]postgres_changes['"]/);
  assert.match(driverHook, /order_ready/);
  assert.ok(driverHook.includes('/api/driver-orders?scope='));
});

test('customer entry point stays separate from staff auth and heavy overlays', () => {
  const app = readFileSync('src/App.tsx', 'utf8');
  const menu = readFileSync('src/pages/MenuPage.tsx', 'utf8');
  const cart = readFileSync('src/components/customer/CartSheet.tsx', 'utf8');
  const staffAuth = readFileSync('src/components/StaffAuthLayout.tsx', 'utf8');
  const customerApi = readFileSync('src/lib/customerApi.ts', 'utf8');

  assert.match(app, /const AdminLayout = lazy\(/);
  assert.match(app, /const DriverLayout = lazy\(/);
  assert.doesNotMatch(app, /import \{ AuthProvider \}/);
  assert.match(app, /StaffAuthLayout/);
  assert.match(staffAuth, /AuthProvider/);
  assert.match(menu, /lazy\(\(\) => import\('\.\.\/components\/customer\/CartSheet'\)\)/);
  assert.match(menu, /lazy\(\(\) => import\('\.\.\/components\/customer\/OrderTracker'\)\)/);
  assert.ok(menu.includes("fetch('/api/products?public=1')"));
  assert.match(menu, /from '\.\.\/lib\/customerApi'/);
  assert.match(cart, /publicApi/);
  assert.doesNotMatch(customerApi, /supabase\.auth|getSession|Authorization/);
});
