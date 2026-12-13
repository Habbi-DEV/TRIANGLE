import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

process.env.BLOCKED_IPS = '203.0.113.9';
const { protectApi } = await import('../api/_lib/validate.js');

function makeResponse() {
  return {
    statusCode: null,
    body: null,
    headers: {},
    status(code) { this.statusCode = code; return this; },
    json(body) { this.body = body; return this; },
    setHeader(name, value) { this.headers[name] = value; },
  };
}

test('blocked IPs are rejected before API handling', () => {
  const res = makeResponse();
  const allowed = protectApi({
    method: 'GET',
    headers: { 'x-real-ip': '203.0.113.9' },
  }, res);
  assert.equal(allowed, false);
  assert.equal(res.statusCode, 403);
  assert.deepEqual(res.body, { error: 'Forbidden' });
});

test('blocked IPs are also rejected on preflight, matching former middleware order', () => {
  const res = makeResponse();
  const allowed = protectApi({
    method: 'OPTIONS',
    headers: { 'x-real-ip': '203.0.113.9' },
  }, res);
  assert.equal(allowed, false);
  assert.equal(res.statusCode, 403);
});

test('OPTIONS from an allowed IP bypasses rate limiting', () => {
  const res = makeResponse();
  const allowed = protectApi({
    method: 'OPTIONS',
    headers: { 'x-real-ip': '203.0.113.10' },
  }, res);
  assert.equal(allowed, true);
  assert.equal(res.statusCode, null);
});

test('forwarded IP is normalized and requests are limited at 300 per minute', () => {
  const ip = '203.0.113.22';
  for (let i = 0; i < 300; i++) {
    const res = makeResponse();
    assert.equal(protectApi({
      method: 'GET',
      headers: { 'x-forwarded-for': `${ip}, 10.0.0.1` },
    }, res), true);
  }

  const res = makeResponse();
  const allowed = protectApi({
    method: 'GET',
    headers: { 'x-forwarded-for': `${ip}, 10.0.0.1` },
  }, res);
  assert.equal(allowed, false);
  assert.equal(res.statusCode, 429);
  assert.equal(res.headers['Retry-After'], '60');
});

test('all 12 API handlers apply the shared protection before CORS or business logic', () => {
  const handlers = [
    'categories.js', 'driver-orders.js', 'inventory.js', 'orders.js',
    'products.js', 'push.js', 'sauces.js', 'settings.js', 'staff.js',
    'stats.js', 'tables.js', 'upload.js',
  ];
  for (const file of handlers) {
    const source = readFileSync(new URL(`../api/${file}`, import.meta.url), 'utf8');
    assert.match(source, /protectApi/, `${file} must import protectApi`);
    assert.match(
      source,
      /export default async function handler\(req, res\) \{\s*if \(!protectApi\(req, res\)\) return;/,
      `${file} must enforce protection at handler entry`,
    );
  }
});

test('standalone middleware file is removed so Hobby function count is unchanged', () => {
  assert.equal(existsSync(new URL('../middleware.ts', import.meta.url)), false);
});
