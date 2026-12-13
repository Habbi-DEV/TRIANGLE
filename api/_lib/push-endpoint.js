// Restrict server-side Web Push requests to known push-service origins.
// A customer can only register a subscription for an order they own, but the
// endpoint is still used by our server for outbound HTTPS requests.
const EXACT_PUSH_HOSTS = new Set([
  'fcm.googleapis.com',
  'updates.push.services.mozilla.com',
  'web.push.apple.com',
]);
const ALLOWED_HOST_SUFFIXES = [
  '.notify.windows.com',
  '.push.services.mozilla.com',
];

export function isAllowedPushEndpoint(value) {
  if (typeof value !== 'string' || value.length < 12 || value.length > 500) return false;
  try {
    const url = new URL(value);
    if (url.protocol !== 'https:' || url.username || url.password || url.hash) return false;
    if (url.port && url.port !== '443') return false;
    const host = url.hostname.toLowerCase().replace(/\.$/, '');
    return EXACT_PUSH_HOSTS.has(host)
      || ALLOWED_HOST_SUFFIXES.some((suffix) => host.endsWith(suffix));
  } catch {
    return false;
  }
}
