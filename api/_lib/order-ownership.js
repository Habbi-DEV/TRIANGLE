// A public order action is permitted only with the exact tracking secret
// issued for that order. Legacy rows without a secret fail closed.
export function hasOrderOwnership(order, suppliedToken) {
  return typeof suppliedToken === 'string'
    && suppliedToken.trim().length > 0
    && typeof order?.access_token === 'string'
    && order.access_token.length > 0
    && suppliedToken.trim() === order.access_token;
}

// Older orders without an access token retain a limited public status view.
// Never return customer details, tracking secrets, or the delivery OTP here.
export function maskLegacyOrderForCustomer(order) {
  const {
    customer_phone,
    delivery_address,
    delivery_lat,
    delivery_lng,
    customer_name,
    notes,
    delivery_otp,
    access_token,
    ...safeOrder
  } = order || {};
  return safeOrder;
}
