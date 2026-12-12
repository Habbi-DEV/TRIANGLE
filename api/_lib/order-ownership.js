// A public order action is permitted only with the exact tracking secret
// issued for that order. Legacy rows without a secret fail closed.
export function hasOrderOwnership(order, suppliedToken) {
  return typeof suppliedToken === 'string'
    && suppliedToken.trim().length > 0
    && typeof order?.access_token === 'string'
    && order.access_token.length > 0
    && suppliedToken.trim() === order.access_token;
}
