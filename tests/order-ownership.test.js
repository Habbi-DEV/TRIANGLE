import test from 'node:test';
import assert from 'node:assert/strict';
import { hasOrderOwnership } from '../api/_lib/order-ownership.js';

test('accepts the exact token issued for an order', () => {
  assert.equal(hasOrderOwnership({ access_token: 'order-secret-123' }, 'order-secret-123'), true);
});

test('rejects missing, empty, and whitespace-only tokens', () => {
  assert.equal(hasOrderOwnership({ access_token: 'order-secret-123' }, undefined), false);
  assert.equal(hasOrderOwnership({ access_token: 'order-secret-123' }, ''), false);
  assert.equal(hasOrderOwnership({ access_token: 'order-secret-123' }, '   '), false);
});

test('fails closed for legacy orders without an access token', () => {
  assert.equal(hasOrderOwnership({ access_token: null }, 'anything'), false);
  assert.equal(hasOrderOwnership({}, 'anything'), false);
});

test('rejects mismatched tokens', () => {
  assert.equal(hasOrderOwnership({ access_token: 'order-secret-123' }, 'other-secret'), false);
});
