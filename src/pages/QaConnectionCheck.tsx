import { useEffect, useState } from 'react';
import supabase from '../lib/supabase';

type CheckState =
  | { status: 'checking' }
  | { status: 'success'; productId: number; updatedAt: string; isQaMatch: boolean }
  | { status: 'error'; message: string };

const QA_EXPECTED_UPDATED_AT = '2026-12-14T01:41:49.620428+00:00';

export default function QaConnectionCheck() {
  const [check, setCheck] = useState<CheckState>({ status: 'checking' });

  useEffect(() => {
    let active = true;

    async function runCheck() {
      const { data, error } = await supabase
        .from('products')
        .select('id, updated_at')
        .eq('id', 76)
        .maybeSingle();

      if (!active) return;

      if (error) {
        setCheck({ status: 'error', message: error.message });
        return;
      }

      if (!data?.updated_at) {
        setCheck({ status: 'error', message: 'Product 76 was not returned by the current browser database connection.' });
        return;
      }

      setCheck({
        status: 'success',
        productId: data.id,
        updatedAt: data.updated_at,
        isQaMatch: new Date(data.updated_at).toISOString() === new Date(QA_EXPECTED_UPDATED_AT).toISOString(),
      });
    }

    void runCheck();
    return () => {
      active = false;
    };
  }, []);

  return (
    <main style={{ maxWidth: 680, margin: '48px auto', padding: 24, fontFamily: 'system-ui, sans-serif' }}>
      <h1 style={{ fontSize: 24, fontWeight: 700 }}>Temporary QA connection check</h1>
      <p>This page performs one read-only query. It does not write or change any data.</p>
      {check.status === 'checking' && <p>Checking browser database connection…</p>}
      {check.status === 'error' && (
        <section role="alert">
          <h2>Could not verify</h2>
          <p>{check.message}</p>
        </section>
      )}
      {check.status === 'success' && (
        <section aria-live="polite">
          <p>Product ID: {check.productId}</p>
          <p>Database record updated_at: <code>{check.updatedAt}</code></p>
          <h2 style={{ color: check.isQaMatch ? 'green' : 'darkorange' }}>
            {check.isQaMatch ? 'QA DATABASE CONFIRMED' : 'NOT THE EXPECTED QA RECORD'}
          </h2>
          <p>
            {check.isQaMatch
              ? 'The browser client returned the QA-specific read-only marker.'
              : 'The returned timestamp does not match the known QA marker. Do not treat this as QA confirmation.'}
          </p>
        </section>
      )}
    </main>
  );
}
