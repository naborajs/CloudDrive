import { useState } from 'react';
import { QrCode, Lock, ShieldCheck } from 'lucide-react';
import { analytics } from '../../lib/analytics';

const SAMPLE_QR_PAYLOAD = {
  v: 1,
  pairingId: 'a7f3c91d-4e82-4b01-9f2a-18c6e0d451b2',
  serverPubKey: 'x25519_base64url_32B_ephemeral_pubKey_only',
  endpoints: ['http://192.168.1.42:54321', 'http://100.84.12.9:54321'],
  expiresAt: '2027-01-01T11:12:00Z',
};

export function QrPairingVisualizer() {
  const [mode, setMode] = useState<'pc-bridge' | 'e2ee-sync'>('pc-bridge');

  return (
    <div className="surface-card p-5 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-xs font-semibold">
          <QrCode className="h-4 w-4" style={{ color: 'var(--primary)' }} />
          Zero-Secret X25519 QR Payload Inspector
        </div>
        <div className="flex rounded-lg border p-0.5 text-[11px]" style={{ borderColor: 'var(--border)' }}>
          {(['pc-bridge', 'e2ee-sync'] as const).map((m) => (
            <button
              key={m}
              type="button"
              onClick={() => {
                setMode(m);
                analytics.track('demo_qr_inspect', 'demo', m);
              }}
              className="rounded-lg px-2.5 py-0.5 font-mono-code transition cursor-pointer"
              style={{
                background: mode === m ? 'var(--primary)' : 'transparent',
                color: mode === m ? 'var(--primary-fg)' : 'var(--fg-muted)',
              }}
            >
              {m}
            </button>
          ))}
        </div>
      </div>

      <pre
        className="rounded-xl border p-3.5 text-[11px] font-mono-code overflow-x-auto leading-relaxed"
        style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg)' }}
      >
        {JSON.stringify(SAMPLE_QR_PAYLOAD, null, 2)}
      </pre>

      <div className="flex flex-wrap items-center gap-x-4 gap-y-2 text-[11px]" style={{ color: 'var(--fg-muted)' }}>
        <span className="flex items-center gap-1.5">
          <Lock className="h-3.5 w-3.5" style={{ color: 'var(--success)' }} /> No OAuth tokens, cookies, or PIN inside QR
        </span>
        <span className="flex items-center gap-1.5">
          <ShieldCheck className="h-3.5 w-3.5" style={{ color: 'var(--primary)' }} />
          {mode === 'pc-bridge'
            ? 'Credentials stay on PC (recommended)'
            : 'One-time AES-256-GCM bundle → Android Keystore'}
        </span>
      </div>
    </div>
  );
}
