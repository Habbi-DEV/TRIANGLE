import { readFileSync } from 'node:fs';
import { setCors, requireAdmin } from './_lib/auth.js';

export default async function handler(req, res) {
  setCors(req, res, 'GET, OPTIONS');
  res.setHeader('Cache-Control', 'private, no-store');

  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'GET') return res.status(405).json({ error: 'Method not allowed' });

  const admin = await requireAdmin(req, res);
  if (!admin) return;

  try {
    const sql = readFileSync(new URL('../supabase/schema.sql', import.meta.url), 'utf8');
    res.setHeader('Content-Type', 'text/plain; charset=utf-8');
    return res.status(200).send(sql);
  } catch {
    return res.status(500).json({ error: 'Schema unavailable' });
  }
}
