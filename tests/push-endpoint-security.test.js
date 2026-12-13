import test from 'node:test';
import assert from 'node:assert/strict';
import { isAllowedPushEndpoint } from '../api/_lib/push-endpoint.js';

test('accepts currently used Apple and Windows push endpoints', () => {
  assert.equal(isAllowedPushEndpoint('https://web.push.apple.com/Qabc123'), true);
  assert.equal(isAllowedPushEndpoint('https://wns2-par02p.notify.windows.com/w/?token=abc'), true);
});

test('accepts known Chrome and Firefox push service origins', () => {
  assert.equal(isAllowedPushEndpoint('https://fcm.googleapis.com/fcm/send/abc'), true);
  assert.equal(isAllowedPushEndpoint('https://updates.push.services.mozilla.com/wpush/v2/abc'), true);
  assert.equal(isAllowedPushEndpoint('https://updates2.push.services.mozilla.com/wpush/v2/abc'), true);
});

test('rejects arbitrary HTTPS destinations and local/private hosts', () => {
  for (const endpoint of [
    'https://attacker.example/collect',
    'https://localhost/admin',
    'https://127.0.0.1/internal',
    'https://169.254.169.254/latest/meta-data',
    'https://[::1]/',
  ]) {
    assert.equal(isAllowedPushEndpoint(endpoint), false, endpoint);
  }
});

test('requires HTTPS on the standard port with no URL credentials or fragment', () => {
  for (const endpoint of [
    'http://fcm.googleapis.com/fcm/send/abc',
    'https://fcm.googleapis.com:8443/fcm/send/abc',
    'https://user:pass@fcm.googleapis.com/fcm/send/abc',
    'https://fcm.googleapis.com/fcm/send/abc#fragment',
  ]) {
    assert.equal(isAllowedPushEndpoint(endpoint), false, endpoint);
  }
});

test('rejects malformed, empty, and oversized endpoints', () => {
  assert.equal(isAllowedPushEndpoint(''), false);
  assert.equal(isAllowedPushEndpoint(null), false);
  assert.equal(isAllowedPushEndpoint('not a URL'), false);
  assert.equal(isAllowedPushEndpoint(`https://web.push.apple.com/${'a'.repeat(600)}`), false);
});
