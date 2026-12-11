import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = await readFile(new URL('../api/driver-orders.js', import.meta.url), 'utf8');

test('driver cancellation uses the shared idempotent SQL stock restore RPC', () => {
  assert.match(source, /rpc\('restore_order_stock'/);
  assert.match(source, /p_order_id:\s*existing\.id/);
  assert.match(source, /p_note:.*cancelled by driver/);
  assert.doesNotMatch(source, /restoreStockForCancelledOrder/);
  assert.doesNotMatch(source, /stockById|currentProducts/);
});

test('driver cancellation is compare-and-set against the observed order state', () => {
  const cancelBlock = source.slice(source.indexOf("if (action === 'cancel')"), source.indexOf('const transition = TRANSITIONS[action]'));
  assert.match(cancelBlock, /\.eq\('status', existing\.status\)/);
  assert.match(cancelBlock, /\.eq\('delivery_status', existing\.delivery_status\)/);
  assert.match(cancelBlock, /\.select\(\)\.maybeSingle\(\)/);
  assert.match(cancelBlock, /if \(!data\)[\s\S]*?409/);
});
