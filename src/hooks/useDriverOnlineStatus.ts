import { useCallback, useEffect, useState } from 'react';
import supabase from '../lib/supabase';
import { api } from '../lib/api';
import { useAuth } from '../contexts/AuthContext';

/**
 * Reads the driver's own online flag with the user's profile SELECT policy.
 * Writes go through the authenticated server API so browser roles do not
 * need UPDATE privileges on profiles.
 *
 * api/driver-orders.js's GET ?scope=available checks this same column
 * server-side, so toggling offline here immediately stops new orders from
 * being handed to this driver — not just a client-side filter.
 */
export default function useDriverOnlineStatus() {
  const { user } = useAuth();
  const [isOnline, setIsOnline] = useState(false);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let cancelled = false;
    if (!user) {
      setLoading(false);
      return;
    }
    (async () => {
      const { data } = await supabase.from('profiles').select('is_online').eq('id', user.id).single();
      if (!cancelled) {
        setIsOnline(Boolean(data?.is_online));
        setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [user]);

  const setOnline = useCallback(
    async (next: boolean) => {
      if (!user || busy) return;
      setBusy(true);
      const prev = isOnline;
      setIsOnline(next); // optimistic — the header toggle should feel instant
      try {
        await api('/api/driver-orders', {
          method: 'PUT',
          body: JSON.stringify({ action: 'set_online', is_online: next }),
        });
      } catch {
        setIsOnline(prev); // revert on API failure
      } finally {
        setBusy(false);
      }
    },
    [user, isOnline, busy],
  );

  return { isOnline, loading, busy, setOnline };
}