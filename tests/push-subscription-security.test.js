import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../api/push.js', import.meta.url), 'utf8');

test('push subscription endpoint requires a non-empty order token', () => {
  assert.match(source, /typeof order_token !== 'string'/);
  assert.match(source, /!order_token\.trim\(\)/);
});

test('push subscription endpoint always compares the supplied token to the order token', () => {
  assert.match(source, /if \(order\.access_token !== order_token\)/);
  assert.doesNotMatch(source, /if \(order\.access_token && order_token !== order\.access_token\)/);
});
