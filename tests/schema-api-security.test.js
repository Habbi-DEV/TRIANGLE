import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync } from 'node:fs';
import handler from '../api/settings.js';

function response() {
  return {
    statusCode: 200, headers: {}, body: undefined,
    status(code) { this.statusCode = code; return this; },
    setHeader(name, value) { this.headers[name] = value; },
    json(value) { this.body = value; return this; },
    send(value) { this.body = value; return this; },
    end() { this.ended = true; return this; },
  };
}

async function withSupabaseRole(role, run) {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const url = String(input);
    if (url.includes('/auth/v1/user')) {
      return new Response(JSON.stringify({ id: 'test-user', aud: 'authenticated', role: 'authenticated' }), {
        status: 200, headers: { 'Content-Type': 'application/json' },
      });
    }
    if (url.includes('/rest/v1/profiles')) {
      return new Response(JSON.stringify({ role }), {
        status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': '0-0/1' },
      });
    }
    throw new Error('Unexpected Supabase request');
  };
  try { await run(); } finally { globalThis.fetch = originalFetch; }
}

test('schema SQL is no longer in the public static directory', () => {
  assert.equal(existsSync('public/schema.sql'), false);
  assert.equal(readdirSync('public').some((name) => name.toLowerCase().endsWith('.sql')), false);
  assert.equal(existsSync('supabase/schema.sql'), true);
});

test('schema endpoint rejects unauthenticated reads', async () => {
  const res = response();
  await handler({ method: 'GET', query: { schema: '1' }, headers: {} }, res);
  assert.equal(res.statusCode, 401);
  assert.deepEqual(res.body, { error: 'Unauthorized' });
  assert.equal(res.headers['Cache-Control'], 'private, no-store');
});

test('schema endpoint rejects non-GET methods', async () => {
  const res = response();
  await handler({ method: 'POST', query: { schema: '1' }, headers: {} }, res);
  assert.equal(res.statusCode, 405);
  assert.deepEqual(res.body, { error: 'Method not allowed' });
});

test('schema endpoint handles CORS preflight without reading schema', async () => {
  const res = response();
  await handler({ method: 'OPTIONS', headers: {} }, res);
  assert.equal(res.statusCode, 204);
  assert.equal(res.ended, true);
});

test('schema endpoint rejects authenticated non-admin users', async () => {
  await withSupabaseRole('delivery_driver', async () => {
    const res = response();
    await handler({ method: 'GET', query: { schema: '1' }, headers: { authorization: 'Bearer test-user-token' } }, res);
    assert.equal(res.statusCode, 403);
    assert.deepEqual(res.body, { error: 'Admin access required' });
  });
});

test('schema endpoint serves schema only to administrators without caching', async () => {
  await withSupabaseRole('admin', async () => {
    const res = response();
    await handler({ method: 'GET', query: { schema: '1' }, headers: { authorization: 'Bearer test-admin-token' } }, res);
    assert.equal(res.statusCode, 200);
    assert.equal(res.headers['Content-Type'], 'text/plain; charset=utf-8');
    assert.equal(res.headers['Cache-Control'], 'private, no-store');
    assert.match(res.body, /CREATE TABLE/i);
    assert.ok(res.body.length > 1000);
  });
});
