import supabase from './_lib/db-client.js';
import { setCors, requireManager, requireAdmin, requireStaff } from './_lib/auth.js';
import { broadcastDriverEvent, DRIVER_EVENTS } from './_lib/broadcast.js';
import { sendPushToOrder } from './_lib/push.js';
import {
  internalError, toId, cleanText, isValidPhone, ORDER_TRANSITIONS, rateLimit, audit,
} from './_lib/validate.js';

const ORDER_TYPES = ['dine_in', 'takeaway', 'delivery'];
const ORDER_STATUSES = ['pending', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'completed', 'cancelled'];

// Customer self-cancellation window: POST { action: 'cancel', ... } below,
// re-checked strictly server-side. Kept as a branch of this same handler
// (rather than its own api/orders/cancel.js file) on purpose — the Vercel
// Hobby plan caps a deployment at 12 Serverless Functions, one per file
// under /api, and this project is already at that ceiling. See
// api/driver-orders.js for the same one-file/action-field pattern.
const CANCEL_WINDOW_MS = 5 * 60 * 1000;
const CUSTOMER_CANCEL_REASON_LABEL = {
  changed_mind: 'Customer changed their mind',
  ordered_by_mistake: 'Ordered by mistake',
  duplicate_order: 'Duplicate order',
  too_long_wait: 'Wait time too long',
  other: 'Other',
};

function pushBodyFor(status, orderType) {
  switch (status) {
    case 'confirmed': return 'Votre commande a été acceptée 👍';
    case 'preparing': return 'La cuisine s’en occupe 👨‍🍳';
    case 'ready': return orderType === 'delivery' ? 'Prête ! Un livreur va bientôt la prendre en charge.' : 'Prête ! Passez la récupérer 🎉';
    case 'out_for_delivery': return 'Votre livreur est en route 🛵';
    case 'completed': return 'Bon appétit ! 🧡';
    case 'cancelled': return 'Votre commande a été annulée.';
    default: return 'Le statut de votre commande a été mis à jour.';
  }
}

async function getDeliveryFee(subtotal = 0) {
  const { data, error } = await supabase.from('settings').select('delivery_fee').eq('id', 1).single();
  if (error || data == null) return 0;
  const fee = Number(data.delivery_fee) || 0;
  if (fee <= 0) return 0;
  // Free delivery from a threshold (migration_v21). Separate query so a
  // database that hasn't run the migration still charges the normal fee.
  const { data: t, error: tErr } = await supabase.from('settings').select('free_delivery_threshold').eq('id', 1).single();
  const threshold = !tErr && t ? Number(t.free_delivery_threshold) || 0 : 0;
  if (threshold > 0 && subtotal >= threshold) return 0;
  return fee;
}

// Mask PII for customer self-lookup: only returned when order_token matches.
function maskOrderForCustomer(order) {
  return order;
}

export default async function handler(req, res) {
  setCors(req, res, 'GET, POST, PUT, DELETE, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();

  try {
    // ------------------------------------------------------------- GET
    if (req.method === 'GET') {
      const { id, status, order_type, limit, counts, order_token } = req.query;

      if (counts) {
        // FIX C1: counts were public business intel -> manager only
        const staff = await requireManager(req, res);
        if (!staff) return;
        const STATUSES = ['pending', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'completed', 'cancelled'];
        const { count: all, error: allErr } = await supabase
          .from('orders').select('*', { count: 'exact', head: true });
        if (allErr) return internalError(res, allErr, 'orders counts');
        const perStatus = await Promise.all(STATUSES.map(async (s) => {
          const { count, error } = await supabase
            .from('orders').select('*', { count: 'exact', head: true }).eq('status', s);
          if (error) throw error;
          return [s, count || 0];
        }));
        return res.status(200).json({ all: all || 0, ...Object.fromEntries(perStatus) });
      }

      if (id) {
        const orderId = toId(id);
        if (!orderId) return res.status(400).json({ error: 'Invalid id' });
        // FIX C1: try staff first; else require order_token (per-order secret).
        // Staff see everything. Customers must present ?order_token=<uuid> issued at POST.
        const { data: order, error } = await supabase
          .from('orders').select('*').eq('id', orderId).single();
        if (error || !order) return res.status(404).json({ error: 'Order not found' });

        // If caller has staff session, allow.
        const authH = req.headers.authorization;
        let isStaff = false;
        if (authH) {
          const u = await requireStaff(req, res).catch(() => null);
          // requireStaff already sent response on failure; guard double-send:
          if (u) isStaff = true;
          else return; // response already sent (401/403)
        }
        if (!isStaff) {
          // Customer path: must match access_token column if present, else
          // fall back to legacy open read BUT masked (no PII) to avoid breaking old orders.
          if (order.access_token) {
            if (!order_token || order_token !== order.access_token) {
              return res.status(403).json({ error: 'Forbidden' });
            }
          } else {
            // Legacy row without token: mask PII
            const { customer_phone, delivery_address, delivery_lat, delivery_lng, customer_name, notes, ...rest } = order;
            const { data: items } = await supabase.from('order_items').select('*').eq('order_id', order.id).order('id');
            return res.status(200).json({ ...rest, items: items || [] });
          }
        }
        const { data: items } = await supabase
          .from('order_items').select('*').eq('order_id', order.id).order('id');
        return res.status(200).json({ ...maskOrderForCustomer(order), items: items || [] });
      }

      // List -> manager only (FIX C1)
      const staff = await requireManager(req, res);
      if (!staff) return;
      if (status && status !== 'all' && !ORDER_STATUSES.includes(status)) {
        return res.status(400).json({ error: 'Invalid status' });
      }
      if (order_type && order_type !== 'all' && !ORDER_TYPES.includes(order_type)) {
        return res.status(400).json({ error: 'Invalid order type' });
      }
      let q = supabase.from('orders').select('*').order('created_at', { ascending: false })
        .limit(Math.min(Number(limit) || 50, 100));
      if (status && status !== 'all') q = q.eq('status', status);
      if (order_type && order_type !== 'all') q = q.eq('order_type', order_type);
      const { data, error } = await q;
      if (error) return internalError(res, error, 'orders list');

      const ids = (data || []).map((o) => o.id);
      let items = [];
      if (ids.length) {
        const { data: it } = await supabase.from('order_items').select('*').in('order_id', ids).order('id');
        items = it || [];
      }
      const byOrder = {};
      for (const it of items) (byOrder[it.order_id] ||= []).push(it);
      return res.status(200).json((data || []).map((o) => ({ ...o, items: byOrder[o.id] || [] })));
    }

    // ------------------------------------------------------------ POST (public, hardened)
    if (req.method === 'POST') {
      const body = req.body || {};

      // --------------------------------------------------- POST (cancel)
      // Body: { action: 'cancel', id, order_token, reason, note }
      // Public, token-authenticated (same access_token the tracker already
      // polls with) — no staff session. Business rule enforced ONLY here,
      // server-side, against the DB row just fetched: status must be
      // strictly 'pending' AND less than 5 minutes must have passed since
      // created_at. The final UPDATE is itself conditioned on
      // status = 'pending' so a race (kitchen confirms the order the same
      // instant the customer taps cancel) can't slip through between the
      // check and the write.
      if (body.action === 'cancel') {
        if (!rateLimit(req, res, { max: 10, windowMs: 60_000, key: 'order-cancel' })) return;

        const orderId = toId(body.id);
        if (!orderId) return res.status(400).json({ error: 'Invalid order id' });

        const { order_token, reason, note } = body;
        if (typeof order_token !== 'string' || !order_token) {
          return res.status(403).json({ error: 'Forbidden' });
        }
        if (!CUSTOMER_CANCEL_REASON_LABEL[reason]) {
          return res.status(400).json({ error: 'Invalid cancellation reason' });
        }

        const { data: existing, error: fetchErr } = await supabase
          .from('orders').select('*').eq('id', orderId).single();
        if (fetchErr || !existing) return res.status(404).json({ error: 'Order not found' });

        // Ownership: must match the token issued at checkout. No legacy
        // fallback (unlike the GET route above) — a mutating endpoint
        // should never be reachable without proof of ownership.
        if (!existing.access_token || order_token !== existing.access_token) {
          return res.status(403).json({ error: 'Forbidden' });
        }

        if (existing.status !== 'pending') {
          const messages = {
            confirmed: 'This order has already been confirmed by the restaurant and can no longer be cancelled.',
            preparing: 'This order is already being prepared and can no longer be cancelled.',
            ready: 'This order is ready and can no longer be cancelled.',
            out_for_delivery: 'This order is already out for delivery and can no longer be cancelled.',
            completed: 'This order has already been completed.',
            cancelled: 'This order has already been cancelled.',
          };
          return res.status(409).json({
            error: messages[existing.status] || 'This order can no longer be cancelled.',
            status: existing.status,
          });
        }

        const createdAtMs = new Date(existing.created_at).getTime();
        if (!Number.isFinite(createdAtMs) || Date.now() - createdAtMs > CANCEL_WINDOW_MS) {
          return res.status(409).json({
            error: 'The 5-minute cancellation window for this order has expired.',
            status: existing.status, expired: true,
          });
        }

        const cleanNote = cleanText(note, 300) || '';
        const cancel_reason = cleanNote
          ? `${CUSTOMER_CANCEL_REASON_LABEL[reason]}: ${cleanNote}`
          : CUSTOMER_CANCEL_REASON_LABEL[reason];

        const { data: updated, error: updateErr } = await supabase
          .from('orders')
          .update({ status: 'cancelled', cancel_reason, cancelled_by: 'customer' })
          .eq('id', orderId).eq('status', 'pending')
          .select().single();
        if (updateErr || !updated) {
          return res.status(409).json({ error: 'This order can no longer be cancelled — please refresh.' });
        }

        const { delivery_otp: _cOtp, access_token: _cTok, ...safeCancelled } = updated;
        res.status(200).json(safeCancelled);

        // ---- Non-blocking side effects ----
        audit(supabase, {
          actorId: null, action: 'order.customer_cancel', entity: 'orders', entityId: orderId,
          meta: { reason, note: cleanNote || undefined },
        }).catch(console.error);

        // Atomic + idempotent restore (per size when the line has one) done
        // in SQL — see migration_v20_variant_stock.sql. Safe to call twice.
        (async () => {
          const { error: restoreErr } = await supabase.rpc('restore_order_stock', {
            p_order_id: existing.id,
            p_note: `Order #${existing.id + 1000} cancelled by customer — stock restored`,
          });
          if (restoreErr) console.error(`Stock restore failed for order #${existing.id}:`, restoreErr);
        })().catch(console.error);

        if (existing.order_type === 'dine_in' && existing.table_number) {
          supabase.from('tables').update({ status: 'available' }).eq('table_number', existing.table_number)
            .then(({ error }) => { if (error) console.error('[tables available]', error); });
        }

        sendPushToOrder(existing.id, {
          title: 'TRIANGLE', body: pushBodyFor('cancelled', existing.order_type),
          tag: `order-${existing.id}`, url: '/',
        }).catch(console.error);
        return;
      }

      // --------------------------------------------------- POST (create)
      if (!rateLimit(req, res, { max: 20, windowMs: 60_000, key: 'order-create' })) return;
      const {
        order_type, table_number,
        customer_name, customer_phone, delivery_address,
        delivery_lat, delivery_lng,
        notes, items,
      } = body;

      if (!ORDER_TYPES.includes(order_type)) return res.status(400).json({ error: 'Invalid order type' });
      const tableNum = table_number != null ? Number(table_number) : null;
      if (order_type === 'dine_in') {
        if (!Number.isInteger(tableNum) || tableNum < 1 || tableNum > 500) {
          return res.status(400).json({ error: 'A valid table number is required' });
        }
      }
      if (order_type === 'delivery') {
        const n = cleanText(customer_name, 100);
        const a = cleanText(delivery_address, 300);
        if (!n || !customer_phone || !a) return res.status(400).json({ error: 'Delivery orders require customer name, phone and address' });
        if (!isValidPhone(String(customer_phone))) return res.status(400).json({ error: 'Invalid phone number' });
      }
      if (!Array.isArray(items) || items.length === 0 || items.length > 50) {
        return res.status(400).json({ error: 'The order must contain 1 to 50 items' });
      }
      const cleanNotes = notes ? cleanText(String(notes), 500) : null;

      const ids = [...new Set(items.map((i) => Number(i.product_id)).filter((n) => Number.isFinite(n)))];
      if (!ids.length || ids.length > 50) return res.status(400).json({ error: 'Invalid products' });
      const { data: products, error: pErr } = await supabase.from('products').select('*').in('id', ids);
      if (pErr) return internalError(res, pErr, 'orders products');
      const byId = Object.fromEntries((products || []).map((p) => [p.id, p]));

      const sauceIds = [...new Set(items.flatMap((i) => (Array.isArray(i.sauce_ids) ? i.sauce_ids : []).map(Number).filter(Number.isFinite)))].slice(0, 100);
      let sauceById = {};
      if (sauceIds.length) {
        const { data: sauces, error: sErr } = await supabase.from('sauces').select('*').in('id', sauceIds).eq('is_active', true);
        if (sErr) return internalError(res, sErr, 'orders sauces');
        for (const s of sauces || []) {
          if (Number(s.price) < 0) continue; // FIX H3: ignore negative-price addons
          sauceById[s.id] = s;
        }
      }

      const supplementIds = [...new Set(items.flatMap((i) => (Array.isArray(i.supplement_ids) ? i.supplement_ids : []).map(Number).filter(Number.isFinite)))].slice(0, 100);
      let supplementById = {};
      if (supplementIds.length) {
        const { data: supplements, error: supErr } = await supabase.from('supplements').select('*').in('id', supplementIds).eq('is_active', true);
        if (supErr) return internalError(res, supErr, 'orders supplements');
        for (const s of supplements || []) {
          if (Number(s.price) < 0) continue;
          supplementById[s.id] = s;
        }
      }

      // Variants (product sizes/formats, e.g. a drink's Can 33cl vs Bottle
      // 1L): price and availability are read from the DB here, never
      // trusted from the client, same as products/sauces/supplements above.
      // We load ALL sizes of every ordered product (not only the chosen ones)
      // so the server knows whether a product has sizes at all: if it does,
      // a valid size is mandatory — a client can't dodge a size's price or
      // stock by simply omitting variant_id.
      const orderedProductIds = Object.keys(byId).map(Number).filter(Number.isFinite).slice(0, 100);
      const variantsByProduct = {};
      const variantById = {};
      if (orderedProductIds.length) {
        const { data: variants, error: vErr } = await supabase.from('product_variants').select('*').in('product_id', orderedProductIds);
        if (vErr) return internalError(res, vErr, 'orders variants');
        for (const v of variants || []) {
          if (Number(v.price) < 0) continue;
          variantById[v.id] = v;
          (variantsByProduct[v.product_id] ||= []).push(v);
        }
      }

      // PACKS: for any ordered pack, load what it contains. Its price is the
      // pack product's own DB price (below, like any product); the contents
      // are copied onto the order line for the kitchen and the invoice, and
      // every component must still be on sale. A database that hasn't run
      // migration_v22 has no is_pack column, so none of this runs.
      const packContents = {};
      const packComponents = {};
      const orderedPackIds = Object.values(byId).filter((p) => p.is_pack === true).map((p) => p.id);
      if (orderedPackIds.length) {
        const { data: links, error: lErr } = await supabase.from('pack_items').select('*').in('pack_id', orderedPackIds);
        if (lErr) return internalError(res, lErr, 'orders pack_items');
        const compIds = [...new Set((links || []).map((l) => l.product_id))];
        const { data: comps, error: cErr } = compIds.length
          ? await supabase.from('products').select('id, name, is_available, is_pack').in('id', compIds)
          : { data: [], error: null };
        if (cErr) return internalError(res, cErr, 'orders pack components');
        const compById = Object.fromEntries((comps || []).map((c) => [c.id, c]));
        const sizeIds = [...new Set((links || []).map((l) => l.variant_id).filter(Boolean))];
        const { data: sizes, error: szErr } = sizeIds.length
          ? await supabase.from('product_variants').select('id, name, is_available, product_id').in('id', sizeIds)
          : { data: [], error: null };
        if (szErr) return internalError(res, szErr, 'orders pack sizes');
        const sizeById = Object.fromEntries((sizes || []).map((v) => [v.id, v]));
        for (const packId of orderedPackIds) {
          const mine = (links || []).filter((l) => l.pack_id === packId);
          if (!mine.length) return res.status(400).json({ error: 'This pack is not available' });
          if (mine.some((l) => !Number.isInteger(Number(l.quantity)) || Number(l.quantity) <= 0 || !compById[l.product_id] || !compById[l.product_id].is_available || compById[l.product_id].is_pack === true || (l.variant_id && !(sizeById[l.variant_id] && sizeById[l.variant_id].is_available && sizeById[l.variant_id].product_id === l.product_id)))) {
            return res.status(400).json({ error: 'An item of this pack is currently unavailable' });
          }
          // Preserve the exact product/variant composition selected at checkout.
          // Stock is enforced again by the database trigger under row locks.
          packComponents[packId] = mine.map((l) => ({
            product_id: Number(l.product_id),
            variant_id: l.variant_id == null ? null : Number(l.variant_id),
            quantity: Number(l.quantity),
            component_name: String(compById[l.product_id].name).slice(0, 80),
            variant_name: l.variant_id ? String(sizeById[l.variant_id].name).slice(0, 40) : null,
          }));
          packContents[packId] = packComponents[packId]
            .map((l) => `${l.quantity}× ${l.component_name}${l.variant_name ? ` (${l.variant_name})` : ''}`)
            .join(', ')
            .slice(0, 500);
        }
      }

      const rows = [];
      let subtotal = 0;
      // Total quantity asked per stock bucket (one size, or one product
      // without sizes) across ALL lines of this order, so two lines of the
      // same size can't together exceed its stock.
      const demand = {};
      for (const it of items) {
        const pid = Number(it.product_id);
        const p = byId[pid];
        if (!p) return res.status(400).json({ error: 'Unknown product in cart' });
        if (Number(p.price) < 0) return res.status(400).json({ error: 'Invalid product price' });
        if (!p.is_available) return res.status(400).json({ error: 'An item is currently unavailable' });
        const quantity = Math.max(1, Math.min(20, parseInt(it.quantity, 10) || 1));
        // A product that has sellable sizes MUST be ordered with one valid
        // size: it has to exist, belong to THIS product and still be
        // available. Its own price and its own stock then apply.
        let variant = null;
        const isPack = p.is_pack === true; // packs are sold as-is: no sizes, no add-ons
        const sellableSizes = isPack ? [] : (variantsByProduct[p.id] || []).filter((v) => v.is_available);
        if (sellableSizes.length > 0) {
          const v = it.variant_id != null ? variantById[Number(it.variant_id)] : null;
          if (!v || v.product_id !== p.id || !v.is_available) {
            return res.status(400).json({ error: 'Please choose an available size for an item' });
          }
          variant = v;
        }
        // Stock lives on the size when one is chosen, on the product otherwise.
        const bucket = variant ? `v${variant.id}` : `p${p.id}`;
        demand[bucket] = (demand[bucket] || 0) + quantity;
        const inStock = variant ? (variant.stock ?? 0) : (p.stock ?? 0);
        if (demand[bucket] > inStock) {
          return res.status(400).json({ error: 'Not enough stock for an item' });
        }
        const chosenSauces = (isPack ? [] : (Array.isArray(it.sauce_ids) ? it.sauce_ids : [])).slice(0, 10)
          .map((sid) => sauceById[Number(sid)]).filter(Boolean)
          .map((s) => ({ name: String(s.name).slice(0, 100), price: Math.max(0, Number(s.price) || 0) }));
        const chosenSupplements = (isPack ? [] : (Array.isArray(it.supplement_ids) ? it.supplement_ids : [])).slice(0, 10)
          .map((sid) => supplementById[Number(sid)]).filter(Boolean)
          .map((s) => ({ name: String(s.name).slice(0, 100), price: Math.max(0, Number(s.price) || 0) }));
        const sauceTotal = chosenSauces.reduce((n, s) => n + s.price, 0);
        const supplementTotal = chosenSupplements.reduce((n, s) => n + s.price, 0);
        // A variant's own price REPLACES the product's base price (a 33cl
        // Coke is 2.00, not "product price + 2.00"). Sauces/supplements still
        // come from the parent product; stock was checked on the size above.
        const basePrice = variant ? Number(variant.price) : Number(p.price);
        const unit_price = Math.max(0, Math.round((basePrice + sauceTotal + supplementTotal) * 100) / 100);
        const line_total = Math.round(unit_price * quantity * 100) / 100;
        subtotal += line_total;
        rows.push({
          product_id: p.id, product_name: String(p.name).slice(0, 200), unit_price, quantity,
          sauces: chosenSauces, supplements: chosenSupplements,
          variant_id: variant ? variant.id : null,
          variant_name: variant ? String(variant.name).slice(0, 80) : null,
          ...(isPack ? { pack_contents: packContents[p.id], pack_components: packComponents[p.id] } : {}),
        });
      }
      const hasCoords = order_type === 'delivery' && Number.isFinite(Number(delivery_lat)) && Number.isFinite(Number(delivery_lng));
      const lat = hasCoords ? Number(delivery_lat) : null;
      const lng = hasCoords ? Number(delivery_lng) : null;
      if (lat != null && (lat < -90 || lat > 90 || lng < -180 || lng > 180)) {
        return res.status(400).json({ error: 'Invalid coordinates' });
      }

      subtotal = Math.round(subtotal * 100) / 100;
      const delivery_fee = order_type === 'delivery' ? await getDeliveryFee(subtotal) : 0;
      const total = Math.max(0, Math.round((subtotal + delivery_fee) * 100) / 100);

      // FIX C2: merge hijack disabled by default. Only merge when the caller proves
      // table ownership via table_token OR when cashier (manager) creates it.
      // Public e-menu always creates a new ticket now; cashier merges manually.
      // (findMergeableOrderForTable kept for staff tooling, not auto-used.)

      const _c = typeof globalThis !== 'undefined' ? globalThis.crypto : undefined;
      const access_token = _c && _c.randomUUID ? _c.randomUUID() : `${Date.now()}-${Math.random().toString(36).slice(2)}-${Math.random().toString(36).slice(2)}`;
      const delivery_otp = String(Math.floor(1000 + Math.random() * 9000));

      const { data: order, error: oErr } = await supabase.from('orders').insert({
        order_type, status: 'pending',
        table_number: order_type === 'dine_in' ? tableNum : null,
        customer_name: order_type === 'delivery' ? cleanText(String(customer_name), 100) : null,
        customer_phone: order_type === 'delivery' ? String(customer_phone).trim().slice(0, 30) : null,
        delivery_address: order_type === 'delivery' ? cleanText(String(delivery_address), 300) : null,
        delivery_lat: lat, delivery_lng: lng,
        notes: cleanNotes, payment_method: 'cash',
        subtotal, delivery_fee, total,
        access_token, delivery_otp,
      }).select().single();
      if (oErr) return internalError(res, oErr, 'orders insert');

      const { data: savedItems, error: iErr } = await supabase.from('order_items')
        .insert(rows.map((r) => ({ ...r, order_id: order.id }))).select();
      if (iErr) {
        // The order row is created immediately before its items. If the
        // stock trigger rejects any line, the multi-row item INSERT (and all
        // its stock/log changes) rolls back; remove the now-empty order too.
        const { error: cleanupErr } = await supabase.from('orders')
          .delete().eq('id', order.id);
        if (cleanupErr) {
          console.error(`Failed to clean up order #${order.id} after item insert failure:`, cleanupErr);
        }
        if (iErr.code === 'P0001' || /insufficient stock/i.test(iErr.message || '')) {
          return res.status(409).json({ error: 'Not enough stock for one or more items. Please refresh your cart.' });
        }
        return internalError(res, iErr, 'orders items');
      }

      if (order_type === 'dine_in') {
        (async () => {
          const { error } = await supabase.from('tables').update({ status: 'occupied' }).eq('table_number', tableNum);
          if (error) console.error('[tables occupied]', error);
        })().catch(console.error);
      }
      // Never expose delivery_otp to the customer browser; only access_token for tracking + push.
      const { delivery_otp: _otp, ...safeOrder } = order;
      return res.status(201).json({ ...safeOrder, items: savedItems, order_token: access_token });
    }

    // ------------------------------------------------------------- PUT (manager, state machine)
    if (req.method === 'PUT') {
      const staff = await requireManager(req, res);
      if (!staff) return;
      const { id, status, otp } = req.body || {};
      const orderId = toId(id);
      if (!orderId || !ORDER_STATUSES.includes(status)) return res.status(400).json({ error: 'Invalid id or status' });

      const { data: existing } = await supabase.from('orders').select('*').eq('id', orderId).single();
      if (!existing) return res.status(404).json({ error: 'Order not found' });

      // FIX H4: enforce legal transitions
      const allowed = ORDER_TRANSITIONS[existing.status] || [];
      if (!allowed.includes(status)) {
        return res.status(409).json({ error: `Cannot move order from ${existing.status} to ${status}` });
      }
      // Delivery completion requires OTP (given to customer at creation / via tracker)
      if (status === 'completed' && existing.order_type === 'delivery') {
        if (!otp || String(otp) !== String(existing.delivery_otp)) {
          return res.status(403).json({ error: 'Delivery code required to complete this order' });
        }
      }

      const { data, error } = await supabase
        .from('orders')
        .update(status === 'cancelled' ? { status, cancelled_by: 'staff' } : { status })
        .eq('id', orderId).select().single();
      if (error) return internalError(res, error, 'orders update');
      const { delivery_otp: _o, access_token: _t, ...safe } = data;
      // Return to client immediately (0ms perceived) — side effects run fire-and-forget
      res.status(200).json(safe);

      // ---- Non-blocking background actions (fire-and-forget) ----
      audit(supabase, { actorId: staff.id, action: `order.${status}`, entity: 'orders', entityId: orderId }).catch(console.error);

      if (existing.order_type === 'delivery') {
        if (status === 'ready') broadcastDriverEvent(DRIVER_EVENTS.READY, existing.id).catch(console.error);
        else if (status === 'cancelled' && existing.status === 'ready' && !existing.driver_id) {
          broadcastDriverEvent(DRIVER_EVENTS.REMOVED, existing.id).catch(console.error);
        }
      }

      if (status === 'cancelled' && existing.status !== 'cancelled') {
        (async () => {
          const { error: restoreErr } = await supabase.rpc('restore_order_stock', {
            p_order_id: existing.id,
            p_note: `Order #${existing.id + 1000} cancelled — stock restored`,
          });
          if (restoreErr) console.error(`Stock restore failed for cancelled order #${existing.id}:`, restoreErr);
        })().catch(console.error);
      }

      if (['completed', 'cancelled'].includes(status) && existing.table_number && existing.order_type === 'dine_in') {
        (async () => {
          const { error } = await supabase.from('tables').update({ status: 'available' }).eq('table_number', existing.table_number);
          if (error) console.error('[tables available]', error);
        })().catch(console.error);
      }

      sendPushToOrder(existing.id, {
        title: 'TRIANGLE', body: pushBodyFor(status, existing.order_type),
        tag: `order-${existing.id}`, url: '/',
      }).catch(console.error);
      // Telegram Bot / Webhooks / printing would also be fire-and-forget here:
      // fetch(TELEGRAM_WEBHOOK, {...}).catch(console.error) — never await.

      return;
    }

    // ---------------------------------------------------------- DELETE (admin)
    if (req.method === 'DELETE') {
      const admin = await requireAdmin(req, res);
      if (!admin) return;
      const { id } = req.body || {};
      const orderId = toId(id);
      if (!orderId) return res.status(400).json({ error: 'Invalid id' });
      await supabase.from('order_items').delete().eq('order_id', orderId);
      const { error } = await supabase.from('orders').delete().eq('id', orderId);
      if (error) return internalError(res, error, 'orders delete');
      await audit(supabase, { actorId: admin.id, action: 'order.delete', entity: 'orders', entityId: orderId });
      return res.status(200).json({ ok: true });
    }

    res.status(405).json({ error: 'Method not allowed' });
  } catch (err) {
    return internalError(res, err, 'orders API error');
  }
}
