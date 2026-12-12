/** Public customer endpoints. These calls intentionally do not import or attach a Supabase session. */
export async function publicApi<T = unknown>(path: string, init: RequestInit = {}): Promise<T> {
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    ...(init.headers as Record<string, string> | undefined),
  };
  const res = await fetch(path, { ...init, headers });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error((body as { error?: string }).error || `Request failed (${res.status})`);
  return body as T;
}

export const orderTokenKey = (id: number | string) => `restolink:orderToken:${id}`;
export function saveOrderToken(id: number | string, token: unknown) {
  try { if (typeof token === 'string' && token) localStorage.setItem(orderTokenKey(id), token); } catch { /* private mode */ }
}
export function getOrderToken(id: number | string): string | null {
  try { return localStorage.getItem(orderTokenKey(id)); } catch { return null; }
}
export async function fetchCustomerOrder<T = unknown>(id: number | string): Promise<T> {
  const token = getOrderToken(id);
  const res = await fetch(`/api/orders?id=${id}${token ? `&order_token=${encodeURIComponent(token)}` : ''}`);
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error((body as { error?: string }).error || `Request failed (${res.status})`);
  return body as T;
}
export async function cancelCustomerOrder<T = unknown>(id: number | string, reason: string, note?: string): Promise<T> {
  const order_token = getOrderToken(id);
  const res = await fetch('/api/orders', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ action: 'cancel', id, order_token, reason, note }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error((body as { error?: string }).error || `Request failed (${res.status})`);
  return body as T;
}
