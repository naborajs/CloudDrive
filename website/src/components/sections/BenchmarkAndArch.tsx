import { useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { Monitor, Terminal, Smartphone, ChevronDown } from 'lucide-react';
import { MascotStage3D } from '../ui/MascotStage3D';
import { analytics } from '../../lib/analytics';

type PlatformId = 'windows' | 'linux' | 'mobile';

interface ArchCardSpec {
  id: string;
  title: string;
  metric: string;
  subtitle: string;
  detail: string;
  color: string;
}

interface PlatformConfig {
  id: PlatformId;
  label: string;
  icon: typeof Monitor;
  mascotSrc: string;
  mascotAlt: string;
  glowA: string;
  glowB: string;
  headline: string;
  subcopy: string;
  badgeTopValue: string;
  badgeTopLabel: string;
  badgeBotValue: string;
  badgeBotLabel: string;
  cards: ArchCardSpec[];
}

const PLATFORMS: PlatformConfig[] = [
  {
    id: 'windows',
    label: 'Windows',
    icon: Monitor,
    mascotSrc: '/media/mascot/otter-sleep.webp',
    mascotAlt: '3D Cloud Otter peacefully asleep on a glossy white SSD pillow',
    glowA: 'rgba(56, 189, 248, 0.25)',
    glowB: 'rgba(74, 222, 128, 0.20)',
    headline: 'Sleeps quietly at ~4–6 MB — wakes up in milliseconds.',
    subcopy:
      'When you close the Windows desktop UI to the system tray, only the tiny pure-C# background daemon stays resident. Zero PowerShell runtime bloat, zero full-disk syncing.',
    badgeTopValue: '4–6 MB',
    badgeTopLabel: 'Idle Daemon (UI Closed)',
    badgeBotValue: '0 MB UI',
    badgeBotLabel: 'Unloaded When Closed',
    cards: [
      {
        id: 'win-daemon',
        title: 'NSCloudDrive.exe --daemon',
        metric: '0 PS Modules',
        subtitle: 'Pure C# .NET 4.8 Tray / Watchdog / Webhook',
        detail:
          'Always-on 24/7 coordinator owning single-instance IPC, port 5998 agent alerts, dynamic 1.5s/30–60s mount watchdog, and bounded teardown.',
        color: '#2563EB',
      },
      {
        id: 'win-ui',
        title: 'On-Demand WPF Desktop UI',
        metric: '0 MB Closed',
        subtitle: 'PowerShell 5.1 Dashboard (--ui -DaemonControlled)',
        detail:
          'Unloads completely when closed with no active CloudTransferManager batch job. Re-opens instantly via OpenOrFocusUi.',
        color: '#6366F1',
      },
      {
        id: 'win-rcd',
        title: 'Single Authenticated rclone rcd',
        metric: '96 MiB Cap',
        subtitle: 'In-memory remotes + DPAPI rcd-session.key',
        detail:
          'All mounted drives run inside one engine with GODEBUG=madvdontneed=1, GOGC=35, GOMEMLIMIT=96MiB, and per-remote CacheDir isolation.',
        color: '#0284C7',
      },
      {
        id: 'win-bridge',
        title: 'Multi-Tenant TeraBoxBridge.exe',
        metric: '30s TTL',
        subtitle: 'Built-in WebDAV bridge (no external cpx.exe)',
        detail:
          'Serves multiple TeraBox accounts concurrently with DPAPI control listener, 30s dir/dlink cache pruning, and idle working-set trimming.',
        color: '#16A34A',
      },
      {
        id: 'win-vfs',
        title: 'WinFsp 2.0+ Native NTFS Mounts',
        metric: '0.7–2.5 ms',
        subtitle: 'Real drive letters inside File Explorer',
        detail:
          'Mounts Google Drive (G:), TeraBox (T:/I:), VPS (V:), Proton (P:), MEGA (M:), and S3 (S:) with live storage capacity bars.',
        color: '#059669',
      },
    ],
  },
  {
    id: 'linux',
    label: 'Linux',
    icon: Terminal,
    mascotSrc: '/media/mascot/otter-linux.webp',
    mascotAlt: '3D Cloud Otter coder wearing glasses and typing on a mini terminal laptop',
    glowA: 'rgba(14, 165, 233, 0.28)',
    glowB: 'rgba(16, 185, 129, 0.24)',
    headline: 'Headless, scriptable, built for coders.',
    subcopy:
      'One install script sets up PowerShell Core CLI, kernel FUSE 3 directory mounts, systemd user units, and an optional local Python Liquid-Glass Web UI.',
    badgeTopValue: 'FUSE 3',
    badgeTopLabel: '~/CloudDrives/<account>',
    badgeBotValue: 'chmod 600',
    badgeBotLabel: 'POSIX Credential Isolation',
    cards: [
      {
        id: 'lnx-cli',
        title: 'nsclouddrive CLI (pwsh 7+)',
        metric: '1-line Install',
        subtitle: 'APT / DNF / Pacman / Zypper / APK supported',
        detail:
          'Full command surface: status, accounts, mount, unmount, transfer, cloud-copy, queue, recover, daemon, ui, and SHA-256 verified update.',
        color: '#0284C7',
      },
      {
        id: 'lnx-fuse',
        title: 'Kernel FUSE 3 Directory Mounts',
        metric: 'Native Paths',
        subtitle: 'Mounted at ~/CloudDrives/<account>',
        detail:
          'Integrates cleanly with GTK file managers via bookmarks and exposes direct POSIX paths for scripts, editors, and backups.',
        color: '#16A34A',
      },
      {
        id: 'lnx-systemd',
        title: 'systemd User Daemon',
        metric: 'Auto-Start',
        subtitle: 'Runs without root or X11 overhead',
        detail:
          'Managed cleanly via nsclouddrive daemon so servers, headless boxes, and developer workstations keep mounts alive across SSH sessions.',
        color: '#6366F1',
      },
      {
        id: 'lnx-webui',
        title: 'Optional Local Python Web UI',
        metric: '127.0.0.1:8899',
        subtitle: 'Same-origin Liquid-Glass PWA dashboard',
        detail:
          'Launch only when needed with `nsclouddrive ui start`; includes automated Chromium CDP TeraBox sign-in helper.',
        color: '#059669',
      },
    ],
  },
  {
    id: 'mobile',
    label: 'Android',
    icon: Smartphone,
    mascotSrc: '/media/mascot/otter-mobile.webp',
    mascotAlt: '3D Cloud Otter happily using a glossy white smartphone with cloud icon',
    glowA: 'rgba(59, 130, 246, 0.28)',
    glowB: 'rgba(52, 211, 153, 0.26)',
    headline: 'Every cloud & PC folder right in your pocket.',
    subcopy:
      'Signed arm64-v8a companion app built with Expo + React Native — pair with your PC in 2 seconds via X25519 QR or connect directly to your clouds when your PC is off.',
    badgeTopValue: 'arm64-v8a',
    badgeTopLabel: 'Signed Release APK',
    badgeBotValue: '0 VPS Bytes',
    badgeBotLabel: 'LAN + NishDrop P2P Direct',
    cards: [
      {
        id: 'mob-pair',
        title: 'Zero-Secret X25519 QR Pairing',
        metric: '2-Min TTL',
        subtitle: 'pc-bridge (recommended) or e2ee-sync',
        detail:
          'QR payload carries only ephemeral public key and endpoints — zero passwords, tokens, or PINs. Approve or revoke instantly from Desktop.',
        color: '#2563EB',
      },
      {
        id: 'mob-standalone',
        title: 'PC-Off Standalone Clouds',
        metric: 'Keystore E2EE',
        subtitle: 'Direct mobile access without your PC running',
        detail:
          'Optional one-time AES-256-GCM account sync stores credentials strictly in Android Keystore so you can browse and upload anywhere.',
        color: '#6366F1',
      },
      {
        id: 'mob-transfers',
        title: 'Background 100 GB Transfers',
        metric: 'Keep-Alive',
        subtitle: 'Native foreground service + universal share sheet',
        detail:
          'Share photos, videos, or folders directly from Gallery/Files with auto-reconnect retry and content:// staging cleanup.',
        color: '#16A34A',
      },
      {
        id: 'mob-viewer',
        title: 'Native PDF, CSV, Chart & Video Viewer',
        metric: 'Cache-First',
        subtitle: 'Inline playback & lightweight text/MD editor',
        detail:
          'Open cloud files fast with LRU cache management, native Android video/PDF managers, and zero webview sluggishness.',
        color: '#0284C7',
      },
    ],
  },
];

export function BenchmarkAndArch({ reducedMotion = false }: { gpuAvailable?: boolean; reducedMotion?: boolean }) {
  const [platform, setPlatform] = useState<PlatformId>('windows');
  const [openCardId, setOpenCardId] = useState<string | null>(PLATFORMS[0].cards[0].id);

  const current = PLATFORMS.find((p) => p.id === platform) ?? PLATFORMS[0];

  const switchPlatform = (id: PlatformId) => {
    setPlatform(id);
    const next = PLATFORMS.find((p) => p.id === id);
    setOpenCardId(next?.cards[0]?.id ?? null);
    void analytics.track('platform_arch_tab', 'engagement', id);
  };

  return (
    <section
      id="architecture"
      className="relative ambient-section-wash py-24 sm:py-32 px-4 sm:px-6 overflow-hidden grid-backdrop"
    >
      <div className="mx-auto max-w-6xl space-y-12">
        {/* Header + Spring-Sliding Platform Switcher */}
        <div className="flex flex-col lg:flex-row lg:items-end justify-between gap-6">
          <div className="max-w-2xl space-y-3">
            <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--success)' }}>
              Engineered Per Platform
            </div>
            <AnimatePresence mode="wait">
              <motion.div
                key={current.id}
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                transition={{ duration: 0.28, ease: [0.23, 1, 0.32, 1] }}
                className="space-y-2.5"
              >
                <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
                  {current.headline}
                </h2>
                <p className="text-sm sm:text-base leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
                  {current.subcopy}
                </p>
              </motion.div>
            </AnimatePresence>
          </div>

          <div
            className="inline-flex rounded-lg border p-1 self-start lg:self-auto shadow-sm"
            style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
            role="tablist"
            aria-label="Platform Architecture"
          >
            {PLATFORMS.map((p) => {
              const active = p.id === platform;
              const Icon = p.icon;
              return (
                <button
                  key={p.id}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => switchPlatform(p.id)}
                  className="relative flex items-center gap-2 rounded-xl px-4 py-2 text-xs font-semibold cursor-pointer z-10 whitespace-nowrap"
                  style={{ color: active ? 'var(--primary-fg)' : 'var(--fg-muted)' }}
                >
                  {active && (
                    <motion.span
                      layoutId="archPlatformPill"
                      transition={{ type: 'spring', stiffness: 420, damping: 34 }}
                      className="absolute inset-0 rounded-xl -z-10 shadow-sm"
                      style={{ background: 'var(--primary)' }}
                    />
                  )}
                  <Icon className="h-3.5 w-3.5" />
                  <span>{p.label}</span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Mascot + Smooth macOS/iOS Accordion Stack */}
        <div className="grid grid-cols-1 lg:grid-cols-[0.95fr_1.05fr] gap-10 items-center">
          <AnimatePresence mode="wait">
            <motion.div
              key={current.id}
              initial={{ opacity: 0, scale: 0.94, y: 12 }}
              animate={{ opacity: 1, scale: 1, y: 0 }}
              exit={{ opacity: 0, scale: 0.95, y: -10 }}
              transition={{ type: 'spring', bounce: 0.16, duration: 0.45 }}
            >
              <MascotStage3D
                src={current.mascotSrc}
                alt={current.mascotAlt}
                glowA={current.glowA}
                glowB={current.glowB}
                floatY={9}
                floatDuration={4.8}
                reducedMotion={reducedMotion}
                className="min-h-[300px] sm:min-h-[380px]"
                imgClassName="w-[82%] max-w-[360px]"
              >
                <motion.div
                  animate={reducedMotion ? undefined : { y: [0, -6, 0] }}
                  transition={{ duration: 4.2, repeat: Infinity, ease: 'easeInOut' }}
                  style={{
                    transform: 'translateZ(60px)',
                    background: 'var(--card)',
                    borderColor: 'var(--border)',
                    boxShadow: '0 10px 26px rgba(15, 23, 42, 0.08)',
                  }}
                  className="absolute top-2 right-2 sm:right-6 rounded-lg border px-3.5 py-2 text-center"
                >
                  <div className="text-base font-bold font-mono-code" style={{ color: 'var(--success)' }}>
                    {current.badgeTopValue}
                  </div>
                  <div className="text-[10px] font-medium" style={{ color: 'var(--fg-muted)' }}>
                    {current.badgeTopLabel}
                  </div>
                </motion.div>

                <motion.div
                  animate={reducedMotion ? undefined : { y: [0, 6, 0] }}
                  transition={{ duration: 4.6, repeat: Infinity, delay: 0.6, ease: 'easeInOut' }}
                  style={{
                    transform: 'translateZ(50px)',
                    background: 'var(--card)',
                    borderColor: 'var(--border)',
                    boxShadow: '0 10px 26px rgba(15, 23, 42, 0.08)',
                  }}
                  className="absolute bottom-2 left-2 sm:left-4 rounded-lg border px-3.5 py-2 text-center"
                >
                  <div className="text-sm font-bold font-mono-code" style={{ color: 'var(--primary)' }}>
                    {current.badgeBotValue}
                  </div>
                  <div className="text-[10px] font-medium" style={{ color: 'var(--fg-muted)' }}>
                    {current.badgeBotLabel}
                  </div>
                </motion.div>
              </MascotStage3D>
            </motion.div>
          </AnimatePresence>

          {/* Apple/macOS-style Collapsible Cards (only Title + Metric visible when closed!) */}
          <div className="space-y-2.5">
            <AnimatePresence mode="wait">
              <motion.div
                key={current.id}
                initial={{ opacity: 0, x: 12 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: -12 }}
                transition={{ duration: 0.28, ease: [0.23, 1, 0.32, 1] }}
                className="space-y-2.5"
              >
                {current.cards.map((card) => {
                  const open = openCardId === card.id;
                  return (
                    <motion.div
                      key={card.id}
                      layout
                      transition={{ type: 'spring', bounce: 0, duration: 0.36 }}
                      className="surface-card overflow-hidden"
                      style={{
                        borderColor: open ? card.color : 'var(--border)',
                        background: open
                          ? `color-mix(in srgb, ${card.color} 6%, var(--card))`
                          : 'var(--card)',
                      }}
                    >
                      <button
                        type="button"
                        onClick={() => setOpenCardId(open ? null : card.id)}
                        aria-expanded={open}
                        className="w-full flex items-center justify-between gap-3 px-4 py-3.5 text-left cursor-pointer"
                      >
                        <span
                          className="text-xs sm:text-sm font-semibold font-mono-code truncate"
                          style={{ color: open ? card.color : 'var(--fg)' }}
                        >
                          {card.title}
                        </span>
                        <span className="flex items-center gap-2 shrink-0">
                          <span
                            className="rounded-lg px-2.5 py-0.5 text-[10px] font-mono-code font-semibold"
                            style={{
                              background: `color-mix(in srgb, ${card.color} 14%, transparent)`,
                              color: card.color,
                            }}
                          >
                            {card.metric}
                          </span>
                          <motion.span
                            animate={{ rotate: open ? 180 : 0 }}
                            transition={{ type: 'spring', stiffness: 360, damping: 28 }}
                            className="inline-flex"
                            style={{ color: 'var(--fg-subtle)' }}
                          >
                            <ChevronDown className="h-4 w-4" />
                          </motion.span>
                        </span>
                      </button>

                      <AnimatePresence initial={false}>
                        {open && (
                          <motion.div
                            key="content"
                            initial={{ opacity: 0, height: 0, y: -4 }}
                            animate={{ opacity: 1, height: 'auto', y: 0 }}
                            exit={{ opacity: 0, height: 0, y: -4 }}
                            transition={{ duration: 0.32, ease: [0.23, 1, 0.32, 1] }}
                            className="overflow-hidden"
                          >
                            <div
                              className="px-4 pb-4 pt-1 border-t space-y-1.5"
                              style={{ borderColor: `color-mix(in srgb, ${card.color} 18%, var(--border))` }}
                            >
                              <div className="text-xs font-semibold" style={{ color: 'var(--fg)' }}>
                                {card.subtitle}
                              </div>
                              <p className="text-xs leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
                                {card.detail}
                              </p>
                            </div>
                          </motion.div>
                        )}
                      </AnimatePresence>
                    </motion.div>
                  );
                })}
              </motion.div>
            </AnimatePresence>
          </div>
        </div>
      </div>
    </section>
  );
}
