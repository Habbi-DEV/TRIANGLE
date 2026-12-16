import { useEffect, useState } from 'react';
import supabase from '../lib/supabase';

type CheckState =
  | { status: 'checking' }
  | { status: 'matched'; host: string; updatedAt: string }
  | { status: 'other'; host: string; updatedAt: string | null }
  | { status: 'error'; host: string };

const QA_UPDATED_AT_PREFIX = '2026-12-14T01:41:49.620428';

export default function QABrowserConnectionCheck() {
  const [state, setState] = useState<CheckState>({ status: 'checking' });

  useEffect(() => {
    let active = true;
    const configuredUrl = import.meta.env.VITE_SUPABASE_URL || import.meta.env.NEXT_PUBLIC_SUPABASE_URL;
    let host = 'غير معروف';
    try {
      if (configuredUrl) host = new URL(configuredUrl).host;
    } catch {
      // Keep the non-sensitive fallback label.
    }

    supabase
      .from('products')
      .select('id, updated_at')
      .eq('id', 76)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!active) return;
        if (error || !data?.updated_at) {
          setState({ status: 'error', host });
          return;
        }
        const updatedAt = String(data.updated_at);
        if (updatedAt.startsWith(QA_UPDATED_AT_PREFIX)) {
          setState({ status: 'matched', host, updatedAt });
        } else {
          setState({ status: 'other', host, updatedAt });
        }
      })
      .catch(() => {
        if (active) setState({ status: 'error', host });
      });

    return () => {
      active = false;
    };
  }, []);

  return (
    <main className="min-h-screen bg-zinc-950 px-5 py-12 text-zinc-100">
      <section className="mx-auto max-w-xl rounded-2xl border border-zinc-800 bg-zinc-900 p-6 shadow-xl">
        <p className="text-xs font-semibold uppercase tracking-[0.2em] text-orange-400">TRIANGLE · QA diagnostic</p>
        <h1 className="mt-3 text-2xl font-bold">Browser Supabase connection</h1>
        <p className="mt-2 text-sm text-zinc-400">Read-only check · public product row #76 · no data changes</p>
        <div className="mt-6 space-y-3 text-sm">
          <div className="rounded-xl bg-zinc-800/70 p-4">
            <p className="text-zinc-400">Configured project host</p>
            <p className="mt-1 break-all font-mono">{state.status === 'checking' ? 'Checking…' : state.host}</p>
          </div>
          {state.status === 'checking' && <p className="text-amber-300">جاري تنفيذ القراءة…</p>}
          {state.status === 'matched' && (
            <div className="rounded-xl border border-emerald-700 bg-emerald-950/40 p-4">
              <p className="font-semibold text-emerald-300">QA MATCH CONFIRMED</p>
              <p className="mt-2 text-zinc-300">السجل يطابق قيمة QA المعروفة.</p>
              <p className="mt-2 break-all font-mono text-xs text-zinc-400">updated_at: {state.updatedAt}</p>
            </div>
          )}
          {state.status === 'other' && (
            <div className="rounded-xl border border-amber-700 bg-amber-950/40 p-4">
              <p className="font-semibold text-amber-300">QA MATCH NOT CONFIRMED</p>
              <p className="mt-2 text-zinc-300">تمت القراءة، لكن القيمة لا تطابق علامة QA المتوقعة. لا نستنتج أنها Production دون فحص إضافي.</p>
              <p className="mt-2 break-all font-mono text-xs text-zinc-400">updated_at: {state.updatedAt}</p>
            </div>
          )}
          {state.status === 'error' && (
            <div className="rounded-xl border border-red-800 bg-red-950/40 p-4">
              <p className="font-semibold text-red-300">READ FAILED</p>
              <p className="mt-2 text-zinc-300">تعذر قراءة السجل من المتصفح. قد يكون السبب إعداد الاتصال أو صلاحيات القراءة.</p>
            </div>
          )}
        </div>
      </section>
    </main>
  );
}
