import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(path, 'utf8');

test('staff and driver route trees are lazy-loaded behind a staff-only auth provider', () => {
  const app = read('src/App.tsx');
  assert.match(app, /const AdminLayout = lazy\(\(\) => import\('\.\/pages\/admin\/AdminLayout'\)\)/);
  assert.match(app, /const DriverLayout = lazy\(\(\) => import\('\.\/pages\/driver\/DriverLayout'\)\)/);
  assert.match(app, /const StaffAuthLayout = lazy\(\(\) => import\('\.\/components\/StaffAuthLayout'\)\)/);
  assert.match(app, /<Suspense fallback=/);
  assert.doesNotMatch(app, /^import (?:AdminLayout|DriverLayout|AuthProvider) from /m);
  assert.match(app, /<Route element={<StaffAuthLayout \/>}>/);

  const staffLayout = read('src/components/StaffAuthLayout.tsx');
  assert.match(staffLayout, /<AuthProvider><Outlet \/><\/AuthProvider>/);
});

test('customer menu retains explicit public products endpoint and lazy customer overlays', () => {
  const menu = read('src/pages/MenuPage.tsx');
  assert.match(menu, /fetch\('\/api\/products\?public=1'\)/);
  assert.match(menu, /const ProductSheet = lazy\(/);
  assert.match(menu, /const CartSheet = lazy\(/);
  assert.match(menu, /const OrderTracker = lazy\(/);
  assert.match(menu, /\{cartOpen && <CartSheet/);
});

test('public checkout and order tracking do not import or attach a staff session', () => {
  const cart = read('src/components/customer/CartSheet.tsx');
  const tracker = read('src/components/customer/OrderTracker.tsx');
  const cancel = read('src/components/customer/CancelOrderButton.tsx');
  const customerApi = read('src/lib/customerApi.ts');
  const staffApi = read('src/lib/api.ts');

  assert.match(cart, /publicApi<Order>\('\/api\/orders'/);
  assert.match(tracker, /from '\.\.\/\.\.\/lib\/customerApi'/);
  assert.match(cancel, /from '\.\.\/\.\.\/lib\/customerApi'/);
  assert.match(customerApi, /Public customer endpoints/);
  assert.doesNotMatch(customerApi, /from ['\"]@supabase\\/|Authorization\\s*:|access_token\\s*:/i);\n  assert.doesNotMatch(customerApi, /getSession|getUser|auth\\./i);
  assert.doesNotMatch(staffApi, /fetchCustomerOrder|cancelCustomerOrder|orderTokenKey/);
});
