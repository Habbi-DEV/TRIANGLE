import supabase from './_lib/db-client.js';
import { setCors, requireAdmin } from './_lib/auth.js';
import { protectApi, internalError, audit } from './_lib/validate.js';

const ASSIGNABLE_ROLES = new Set(['admin', 'cashier', 'kitchen', 'delivery_driver', 'pending']);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default async function handler(req, res) {
  if (!protectApi(req, res)) return;
  setCors(req, res, 'GET, PUT, OPTIONS');
  if (req.method === 'OPTIONS') return res.status(204).end();

  try {
    const admin = await requireAdmin(req, res);
    if (!admin) return;

    if (req.method === 'GET') {
      const { data, error } = await supabase.from('profiles')
        .select('id, email, full_name, role, created_at').order('created_at', { ascending: false });
      if (error) return internalError(res, error, 'staff GET');
      return res.status(200).json(data);
    }

    if (req.method === 'PUT') {
      const { id, role } = req.body || {};
      if (typeof id !== 'string' || !UUID_RE.test(id) || !ASSIGNABLE_ROLES.has(role)) {
        return res.status(400).json({ error: 'id and a valid role are required' });
      }
      if (id === admin.id) return res.status(400).json({ error: 'You cannot change your own role here' });

      // The RPC serializes role changes and rechecks the actor's admin role
      // after acquiring a transaction-scoped lock. This closes the race where
      // two administrators could otherwise demote each other simultaneously.
      const { data, error } = await supabase.rpc('set_staff_role', {
        p_actor_id: admin.id,
        p_target_id: id,
        p_new_role: role,
      });
      if (error) {
        if (error.code === 'P0001') return res.status(409).json({ error: 'Cannot demote the last admin' });
        if (error.code === 'P0002') return res.status(404).json({ error: 'Staff profile not found' });
        if (error.code === '42501') return res.status(403).json({ error: 'Admin access required' });
        if (error.code === '22023') return res.status(400).json({ error: error.message });
        return internalError(res, error, 'staff atomic role update');
      }
      // Verify trigger didn't silently revert
      if (data?.role !== role) return res.status(409).json({ error: 'Role change was blocked by database policy' });
      await audit(supabase, { actorId: admin.id, action: `staff.role.${role}`, entity: 'profiles', entityId: id });
      return res.status(200).json(data);
    }

    res.status(405).json({ error: 'Method not allowed' });
  } catch (err) {
    return internalError(res, err, 'staff API error');
  }
}
