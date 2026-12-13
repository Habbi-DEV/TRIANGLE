import test from 'node:test';
import assert from 'node:assert/strict';
import { hasOrderOwnership, maskLegacyOrderForCustomer } from '../api/_lib/order-ownership.js';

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

test('legacy public order view removes customer PII and delivery secrets', () => {
  const safe = maskLegacyOrderForCustomer({
    id: 123,
    status: 'preparing',
    customer_name: 'Customer Name',
    customer_phone: '0555000000',
    delivery_address: 'Private address',
    delivery_lat: 35.1,
    delivery_lng: -0.6,
    notes: 'Private note',
    delivery_otp: '4821',
    access_token: null,
  });

  assert.deepEqual(safe, { id: 123, status: 'preparing' });
  assert.equal('delivery_otp' in safe, false);
  assert.equal('access_token' in safe, false);
});
