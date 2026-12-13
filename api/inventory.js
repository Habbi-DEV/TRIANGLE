import supabase from './_lib/db-client.js';
import { setCors, requireManager } from './_lib/auth.js';
import { protectApi, internalError, toId, cleanText, audit } from './_lib/validate.js';

const REASONS = ['initial', 'restock', 'sale', 'waste', 'correction'];

export default async function handler(req, res) {
  if (!protectApi(req, res)) return;
  setCors(req, res, 'GET, POST, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();

  const staff = await requireManager(req, res);
  if (!staff) return;

  try {
    if (req.method === 'GET') {
      const { data, error } = await supabase.from('inventory_logs').select('*')
        .order('created_at', { ascending: false }).limit(100);
      if (error) return internalError(res, error, 'inventory GET');
      return res.status(200).json(data);
    }

    if (req.method === 'POST') {
      const { product_id, variant_id, change, reason, notes } = req.body || {};
      const pid = toId(product_id);
      const vid = variant_id != null && variant_id !== '' ? toId(variant_id) : null;
      if (variant_id != null && variant_id !== '' && !vid) return res.status(400).json({ error: 'Invalid size' });
      const delta = typeof change === 'number' ? change : Number(change);
      if (!pid || !Number.isInteger(delta) || delta === 0 || delta < -100000 || delta > 100000) {
        return res.status(400).json({ error: 'Invalid product or quantity (-100000..100000, non-zero)' });
      }
      if (reason && !REASONS.includes(reason)) return res.status(400).json({ error: 'Invalid movement reason' });
      const cleanNotes = notes ? cleanText(String(notes), 300) : null;

      const { data: adjustment, error: adjustErr } = await supabase.rpc('adjust_inventory_stock', {
        p_product_id: pid,
        p_variant_id: vid,
        p_delta: delta,
        p_reason: reason || 'correction',
        p_notes: cleanNotes,
        p_actor_id: staff.id,
      });
      if (adjustErr) {
        if (adjustErr.code === 'P0002') return res.status(404).json({ error: adjustErr.message });
        if (adjustErr.code === '22023') return res.status(400).json({ error: adjustErr.message });
        return internalError(res, adjustErr, 'inventory atomic adjustment');
      }

      await audit(supabase, {
        actorId: staff.id,
        action: 'inventory.adjust',
        entity: vid ? 'product_variants' : 'products',
        entityId: vid || pid,
        meta: { requestedDelta: delta, actualDelta: adjustment.change },
      });
      return res.status(201).json(adjustment);
    }

    res.status(405).json({ error: 'Method not allowed' });
  } catch (err) {
    return internalError(res, err, 'inventory API error');
  }
}
