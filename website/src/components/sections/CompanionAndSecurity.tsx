import { useState } from 'react';
import { Wifi, Share2, Server, Lock, ShieldCheck, EyeOff } from 'lucide-react';
import { MascotStage3D } from '../ui/MascotStage3D';
import { QrPairingVisualizer } from '../demo/QrPairingVisualizer';
import { analytics } from '../../lib/analytics';

type WaterfallTier = 'lan' | 'p2p' | 'relay';

const TIERS: {
  id: WaterfallTier;
  badge: string;
  title: string;
  detail: string;
  vpsBytes: string;
  color: string;
  glowA: string;
  icon: typeof Wifi;
}[] = [
  {
    id: 'lan',
    badge: 'Tier 1 • LAN',
    title: 'Direct Wi-Fi Beacon (58409 / 58407)',
    detail: 'When your phone and PC share a network, bytes flow directly over LAN at full Wi-Fi speed.',
    vpsBytes: '0 VPS Bytes',
    color: '#16A34A',
    glowA: 'rgba(34, 197, 94, 0.28)',
    icon: Wifi,
  },
  {
    id: 'p2p',
    badge: 'Tier 2 • P2P Direct',
    title: 'NishDrop Protocol v1 (WebRTC DTLS + SCTP)',
    detail: 'External black-box P2P engine links Desktop ↔ Android across the internet with end-to-end encryption.',
    vpsBytes: '0 VPS Bytes',
    color: '#2563EB',
    glowA: 'rgba(56, 189, 248, 0.30)',
    icon: Share2,
  },
  {
    id: 'relay',
    badge: 'Tier 3 • Relay (Optional)',
    title: 'User-Configured TURN Fallback',
    detail: 'Disabled by default. Only activates if both Tier 1 and Tier 2 fail behind strict symmetric NAT.',
    vpsBytes: 'Optional TURN',
    color: '#D97706',
    glowA: 'rgba(251, 191, 36, 0.28)',
    icon: Server,
  },
];

export function CompanionAndSecurity({ reducedMotion = false }: { gpuAvailable?: boolean; reducedMotion?: boolean }) {
  const [tier, setTier] = useState<WaterfallTier>('p2p');
  const activeTier = TIERS.find((t) => t.id === tier) ?? TIERS[1];

  return (
    <>
      {/* Companion & NishDrop P2P Section */}
      <section id="companion" className="ambient-section-wash py-24 sm:py-32 px-4 sm:px-6 overflow-hidden">
        <div className="mx-auto max-w-6xl space-y-12">
          <div className="max-w-2xl space-y-3">
            <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--info)' }}>
              Android Companion &amp; NishDrop P2P
            </div>
            <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
              Pair in 2 seconds. Toss files straight across.
            </h2>
            <p className="text-sm sm:text-base leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
              Scan a zero-secret X25519 QR code to bridge your PC drives or sync encrypted standalone cloud keys straight to Android Keystore — zero file bytes stored on our server.
            </p>
          </div>

          <div className="grid grid-cols-1 lg:grid-cols-2 gap-10 items-center">
            <MascotStage3D
              src="/media/mascot/otter-p2p.webp"
              alt="3D Cloud Otter happily sending a glowing cloud folder between a laptop and phone"
              glowA={activeTier.glowA}
              glowB="rgba(74, 222, 128, 0.22)"
              floatY={10}
              floatDuration={4.6}
              reducedMotion={reducedMotion}
              className="min-h-[300px] sm:min-h-[360px]"
              imgClassName="w-[86%] max-w-[400px]"
            >
              <div
                style={{
                  transform: 'translateZ(60px)',
                  background: 'var(--card)',
                  borderColor: activeTier.color,
                  boxShadow: '0 10px 24px rgba(15, 23, 42, 0.09)',
                  color: activeTier.color,
                }}
                className="absolute bottom-1 left-1/2 -translate-x-1/2 rounded-lg border px-3.5 py-1 text-[11px] font-mono-code font-bold whitespace-nowrap"
              >
                {activeTier.badge} • {activeTier.vpsBytes}
              </div>
            </MascotStage3D>

            <div className="space-y-3">
              {TIERS.map((t) => {
                const active = t.id === tier;
                const Icon = t.icon;
                return (
                  <button
                    key={t.id}
                    type="button"
                    onClick={() => {
                      setTier(t.id);
                      void analytics.track('demo_waterfall_step', 'demo', t.id);
                    }}
                    className="pressable w-full surface-card p-4 text-left cursor-pointer"
                    style={{
                      borderColor: active ? t.color : 'var(--border)',
                      background: active ? `color-mix(in srgb, ${t.color} 8%, var(--card))` : 'var(--card)',
                    }}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="flex items-center gap-2 text-xs font-semibold font-mono-code" style={{ color: t.color }}>
                        <Icon className="h-4 w-4" />
                        {t.badge}
                      </span>
                      <span
                        className="text-[10px] font-mono-code font-semibold rounded-lg px-2.5 py-0.5"
                        style={{ background: 'var(--muted)', color: 'var(--fg)' }}
                      >
                        {t.vpsBytes}
                      </span>
                    </div>
                    <div className="text-sm font-semibold mt-1.5">{t.title}</div>
                    <p className="text-xs mt-1 leading-relaxed" style={{ color: 'var(--fg-muted)' }}>{t.detail}</p>
                  </button>
                );
              })}
            </div>
          </div>

          <QrPairingVisualizer />
        </div>
      </section>

      {/* Security, Cache Safety & Transparent Telemetry */}
      <section id="security" className="py-24 sm:py-32 px-4 sm:px-6 grid-backdrop">
        <div className="mx-auto max-w-6xl space-y-12">
          <div className="grid grid-cols-1 lg:grid-cols-[1.15fr_0.85fr] gap-8 items-center">
            <div className="space-y-6">
              <div className="space-y-3">
                <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--success)' }}>
                  Security, Cache Safety &amp; Privacy
                </div>
                <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
                  Your credentials stay locked. Unfinished uploads stay safe.
                </h2>
              </div>

              <div className="grid grid-cols-1 gap-4">
                {[
                  {
                    icon: Lock,
                    title: 'DPAPI + Strict NTFS / POSIX ACLs',
                    color: 'var(--primary)',
                    body: 'OAuth tokens, cookies, and rclone RC session keys are encrypted with Windows DPAPI (CurrentUser + SYSTEM ACL) or chmod 600 / 700 on Linux.',
                  },
                  {
                    icon: ShieldCheck,
                    title: 'Detached Dirty Cache Protection',
                    color: 'var(--success)',
                    body: 'Unverified Dirty: true VFS files outside active mount roots are kept review-only — never silently deleted or auto-uploaded without your say.',
                  },
                  {
                    icon: EyeOff,
                    title: 'Opt-Out Telemetry & Zero File Data',
                    color: 'var(--info)',
                    body: 'The desktop & mobile apps send only 3 fields once/24h (install hash, version, OS family). Set NSCD_NO_TELEMETRY=1 or DO_NOT_TRACK=1 to disable completely.',
                  },
                ].map((card) => {
                  const Icon = card.icon;
                  return (
                    <div key={card.title} className="surface-card p-5 flex items-start gap-4">
                      <div
                        className="inline-flex rounded-lg p-2.5 shrink-0"
                        style={{ background: `color-mix(in srgb, ${card.color} 14%, transparent)`, color: card.color }}
                      >
                        <Icon className="h-5 w-5" />
                      </div>
                      <div className="space-y-1">
                        <h3 className="text-sm font-semibold">{card.title}</h3>
                        <p className="text-xs leading-relaxed" style={{ color: 'var(--fg-muted)' }}>{card.body}</p>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>

            <MascotStage3D
              src="/media/mascot/otter-shield.webp"
              alt="3D Cloud Otter happily guarding a sky-blue cloud behind an emerald checkmark shield"
              glowA="rgba(34, 197, 94, 0.25)"
              glowB="rgba(56, 189, 248, 0.22)"
              floatY={10}
              floatDuration={4.8}
              reducedMotion={reducedMotion}
              className="min-h-[300px] sm:min-h-[360px]"
              imgClassName="w-[82%] max-w-[360px]"
            />
          </div>

          <div className="grid grid-cols-1 lg:grid-cols-2 gap-5">
            <div className="surface-card p-5 space-y-3">
              <div className="text-xs font-semibold font-mono-code" style={{ color: 'var(--success)' }}>
                Exact Desktop / Mobile App Heartbeat Payload (≤ 1 KB)
              </div>
              <pre
                className="rounded-xl border p-4 text-xs font-mono-code overflow-x-auto"
                style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}
              >
{`POST https://api.naborajs.me/functions/v1/clouddrive-ping
{
  "hash": "<64-char SHA-256 of random local UUID>",
  "version": "2.2.13",
  "platform": "windows" | "linux" | "android" | "ios"
}`}
              </pre>
            </div>
            <div className="surface-card p-5 space-y-3">
              <div className="text-xs font-semibold font-mono-code" style={{ color: 'var(--info)' }}>
                Website Analytics Privacy Control
              </div>
              <p className="text-xs leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
                This website logs aggregate visit, demo interaction, theme preference, referrer, coarse edge country/region, and download click metrics to our self-hosted Supabase (<span className="font-mono-code">clouddrive</span> schema, RLS enabled) so we can understand which platforms and features matter most. Zero raw IPs, zero file contents, zero arbitrary local filenames, and Do-Not-Track / Global Privacy Control are honored automatically.
              </p>
              <button
                type="button"
                onClick={() => {
                  const key = 'nscd_no_telemetry';
                  const current = localStorage.getItem(key) === '1';
                  localStorage.setItem(key, current ? '0' : '1');
                  alert(current ? 'Website analytics re-enabled.' : 'Website analytics disabled for this browser.');
                }}
                className="pressable rounded-lg border px-3 py-1.5 text-xs font-medium cursor-pointer"
                style={{ borderColor: 'var(--border)', color: 'var(--fg)' }}
              >
                Toggle Website Analytics Opt-Out
              </button>
            </div>
          </div>
        </div>
      </section>
    </>
  );
}
