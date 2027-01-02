import React, { useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { ArrowDown, Download, ChevronDown, ExternalLink } from 'lucide-react';
import { sound } from '../../lib/sound';
import { MascotStage3D } from '../ui/MascotStage3D';
import { CLOUD_PROVIDERS } from '../../data/providers';
import type { DeviceTierInfo } from '../../hooks/useDeviceTier';
import type { PublicStats } from '../../data/fallbackStats';
import type { ReleaseInfo } from '../../data/fallbackRelease';
import { formatStatCount } from '../../lib/stats';
import { detectUserOs } from '../../lib/github';
import { analytics } from '../../lib/analytics';
import { emitDownloadStarted } from '../ui/PostDownloadBridge';

interface HeroProps {
  version: string;
  latestRelease: ReleaseInfo;
  stats: PublicStats;
  statsLive: boolean;
  device: DeviceTierInfo;
  scrollRef: React.MutableRefObject<number>;
}

// Hand-tuned orbital chip positions framing our 3D Cloud Otter cleanly without overlapping the face!
const ORBIT_BADGES: Record<string, { pos: string; floatOffset: number; delay: number }> = {
  gdrive: { pos: 'top-[4%] left-[0%] sm:left-[2%]', floatOffset: 8, delay: 0 },
  terabox: { pos: 'top-[8%] right-[0%] sm:right-[2%]', floatOffset: 10, delay: 0.6 },
  vps: { pos: 'top-[42%] -left-[2%] sm:-left-[4%]', floatOffset: 7, delay: 1.1 },
  proton: { pos: 'top-[46%] -right-[2%] sm:-right-[4%]', floatOffset: 9, delay: 1.7 },
  mega: { pos: 'bottom-[10%] left-[4%] sm:left-[8%]', floatOffset: 8, delay: 0.9 },
  s3: { pos: 'bottom-[8%] right-[4%] sm:right-[8%]', floatOffset: 7, delay: 1.4 },
};

export function Hero({ version, latestRelease, stats, statsLive, device }: HeroProps) {
  const [selectedProvider, setSelectedProvider] = useState<string | null>(null);
  const [showStatsDetails, setShowStatsDetails] = useState(false);
  const os = detectUserOs();

  const targetAsset =
    os === 'linux'
      ? latestRelease.assets.find((a) => a.kind === 'linux_tar') ?? latestRelease.assets[0]
      : os === 'android'
        ? latestRelease.assets.find((a) => a.kind === 'android_apk') ?? latestRelease.assets[0]
        : latestRelease.assets.find((a) => a.kind === 'win_zip') ??
          latestRelease.assets.find((a) => a.kind === 'win_exe') ??
          latestRelease.assets[0];

  const ctaLabel =
    os === 'linux'
      ? `Download for Linux v${version}`
      : os === 'android'
        ? `Download Android APK v${version}`
        : `Download for Windows v${version}`;

  const handleAutoDownload = (e: React.MouseEvent<HTMLAnchorElement>) => {
    if (!targetAsset) return;
    e.preventDefault();
    void analytics.track('download_click', 'download', targetAsset.name, {
      release_tag: latestRelease.tagName,
      asset_name: targetAsset.name,
      asset_kind: targetAsset.kind,
      source_section: 'hero_auto_download',
    });
    emitDownloadStarted({ fileName: targetAsset.name, platformLabel: ctaLabel });
    const link = document.createElement('a');
    link.href = targetAsset.downloadUrl;
    link.rel = 'noopener noreferrer';
    link.download = targetAsset.name;
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
  };

  const activeProvider = CLOUD_PROVIDERS.find((p) => p.id === selectedProvider) ?? null;

  return (
    <section
      id="top"
      className="relative min-h-[100svh] w-full flex flex-col justify-between pt-20 pb-6 overflow-hidden grid-backdrop"
    >
      {/* Layered Translucent Atmospheric Depth Planes (for rich glass blur refraction!) */}
      <div className="pointer-events-none absolute inset-0 overflow-hidden">
        <div
          className="absolute -top-24 -left-20 h-[520px] w-[520px] rounded-full blur-[100px] opacity-90"
          style={{ background: 'color-mix(in srgb, var(--primary) 24%, transparent)' }}
        />
        <div
          className="absolute top-[18%] right-[-8%] h-[500px] w-[500px] rounded-full blur-[110px] opacity-85"
          style={{ background: 'color-mix(in srgb, var(--success) 22%, transparent)' }}
        />
        <div
          className="absolute bottom-[-12%] left-[28%] h-[420px] w-[420px] rounded-full blur-[110px] opacity-75"
          style={{ background: 'color-mix(in srgb, var(--info) 20%, transparent)' }}
        />
      </div>

      {/* Main Split Hero */}
      <div className="relative z-10 mx-auto w-full max-w-7xl flex-1 grid grid-cols-1 lg:grid-cols-[1.04fr_1fr] items-center gap-8 px-4 sm:px-6 lg:px-8">
        {/* Left Headline & CTA */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.55, ease: [0.23, 1, 0.32, 1] }}
          className="relative z-20 space-y-6 text-center lg:text-left"
        >
          <h1 className="text-4xl sm:text-5xl xl:text-6xl font-bold tracking-[-0.035em] leading-[1.05]">
            Every Cloud, Held Like a{' '}
            <span className="brand-gradient-text">Native Local Drive.</span>
          </h1>

          <p
            className="mx-auto lg:mx-0 max-w-xl text-base sm:text-lg leading-relaxed"
            style={{ color: 'var(--fg-muted)' }}
          >
            Meet the friendliest way to mount Google Drive, TeraBox, Proton Drive, MEGA, S3 / R2, and Linux VPS as real{' '}
            <span className="font-mono-code font-semibold" style={{ color: 'var(--fg)' }}>G: T: V: P: M: S:</span>{' '}
            disks — sipping just <strong style={{ color: 'var(--success)' }}>~4–6 MB idle RAM</strong> on Windows when closed to tray.
          </p>

          <div className="flex items-center justify-center lg:justify-start pt-1">
            <a
              href={targetAsset?.downloadUrl ?? '#downloads'}
              onClick={handleAutoDownload}
              className="pressable liquid-cta inline-flex items-center justify-center gap-2.5 rounded-lg px-7 py-3.5 text-sm font-semibold"
              style={{
                color: 'var(--primary-fg)',
                background: 'linear-gradient(135deg, color-mix(in srgb, var(--primary) 92%, white 8%), color-mix(in srgb, var(--info) 78%, var(--primary) 22%))',
                boxShadow:
                  'inset 0 1px 0 rgba(255,255,255,0.42), 0 12px 28px color-mix(in srgb, var(--primary) 28%, transparent)',
                border: '1px solid color-mix(in srgb, var(--primary) 65%, white 35%)',
              }}
            >
              <Download className="h-4 w-4" />
              <span>{ctaLabel}</span>
            </a>
          </div>
        </motion.div>

        {/* Right 3D Cartoon Cloud Otter Diorama */}
        <motion.div
          initial={{ opacity: 0, scale: 0.92, y: 14 }}
          animate={{ opacity: 1, scale: 1, y: 0 }}
          transition={{ duration: 0.7, ease: [0.23, 1, 0.32, 1] }}
          className="relative flex flex-col items-center justify-center py-4"
        >
          <MascotStage3D
            src="/media/mascot/otter-hero.webp"
            alt="NS Cloud Drive 3D Cloud Otter mascot happily hugging a sky-blue cloud with mint sync-arrow tail"
            reducedMotion={device.reducedMotion}
            priority
            className="w-full max-w-[490px] min-h-[340px] sm:min-h-[430px]"
            imgClassName="w-[74%] sm:w-[78%] max-w-[360px]"
          >
            {/* 6 Interactive 3D Floating Provider Logo Chips */}
            {CLOUD_PROVIDERS.map((p) => {
              const cfg = ORBIT_BADGES[p.id];
              const active = selectedProvider === p.id;
              return (
                <motion.button
                  key={p.id}
                  type="button"
                  onClick={() => setSelectedProvider(active ? null : p.id)}
                  onPointerEnter={() => setSelectedProvider(p.id)}
                  style={{
                    transform: 'translateZ(68px)',
                    background: 'color-mix(in srgb, var(--card) 94%, transparent)',
                    borderColor: active ? p.color : 'var(--border)',
                    boxShadow: active
                      ? `0 12px 26px color-mix(in srgb, ${p.color} 28%, transparent)`
                      : '0 8px 20px rgba(15, 23, 42, 0.08)',
                  }}
                  animate={
                    device.reducedMotion
                      ? undefined
                      : { y: [0, -cfg.floatOffset, 0] }
                  }
                  transition={{
                    duration: 3.6 + cfg.delay * 0.4,
                    repeat: Infinity,
                    delay: cfg.delay,
                    ease: 'easeInOut',
                  }}
                  className={`pressable absolute z-20 ${cfg.pos} flex items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-[11px] font-semibold cursor-pointer backdrop-blur-md`}
                >
                  <img
                    src={p.icon}
                    alt={p.name}
                    className="h-4 w-4 rounded object-contain"
                  />
                  <span className="font-mono-code" style={{ color: p.color }}>
                    {p.defaultDrive}
                  </span>
                  <span className="hidden sm:inline" style={{ color: 'var(--fg)' }}>
                    {p.shortName}
                  </span>
                </motion.button>
              );
            })}
          </MascotStage3D>

          {/* Interactive Selected Provider Overlay Card with smooth open/close */}
          <AnimatePresence mode="wait">
            {activeProvider && (
              <motion.div
                key={activeProvider.id}
                initial={{ opacity: 0, y: 12, scale: 0.94 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0, y: 8, scale: 0.94 }}
                transition={{ type: 'spring', stiffness: 420, damping: 30, mass: 0.8 }}
                className="liquid-glass mt-2 w-full max-w-sm rounded-lg p-3.5 z-30"
              >
                <div className="flex items-start justify-between gap-3">
                  <div className="flex items-center gap-2.5">
                    <img
                      src={activeProvider.icon}
                      alt=""
                      className="h-9 w-9 rounded-xl p-1 object-contain"
                      style={{ background: 'color-mix(in srgb, var(--muted) 80%, transparent)' }}
                    />
                    <div>
                      <div className="flex items-center gap-2 text-xs font-semibold">
                        <span>{activeProvider.name}</span>
                        <span
                          className="rounded-md px-1.5 py-0.5 text-[10px] font-mono-code font-bold text-white"
                          style={{ background: activeProvider.color }}
                        >
                          {activeProvider.defaultDrive}
                        </span>
                      </div>
                      <div className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                        {activeProvider.auth}
                      </div>
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setSelectedProvider(null)}
                    className="pressable text-xs px-1.5 py-0.5 rounded opacity-60 hover:opacity-100 cursor-pointer"
                    aria-label="Close provider card"
                  >
                    ✕
                  </button>
                </div>
                <p className="mt-2 text-[11px] leading-snug" style={{ color: 'var(--fg-muted)' }}>
                  {activeProvider.highlight}
                </p>
              </motion.div>
            )}
          </AnimatePresence>
        </motion.div>
      </div>

      {/* Open Bold Hero Numbers (no background card, no micro-labels) */}
      <motion.div
        initial={{ opacity: 0, y: 18 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.6, delay: 0.14, ease: [0.23, 1, 0.32, 1] }}
        className="relative z-20 mx-auto w-full max-w-6xl px-4 sm:px-6 mt-6 pb-2"
      >
        <div className="grid grid-cols-2 md:grid-cols-4 gap-x-6 gap-y-6 text-center">
          {[
            { label: 'Binary Downloads', value: formatStatCount(stats.binary_downloads_total), color: 'var(--success)' },
            { label: 'Active Installs', value: formatStatCount(stats.total_installs), color: 'var(--primary)' },
            { label: 'Returning Users', value: formatStatCount(stats.returning_installs), color: 'var(--info)' },
            { label: 'Active Users', value: formatStatCount(stats.active_7d), color: 'var(--fg)' },
          ].map((item, idx) => (
            <motion.div
              key={item.label}
              initial={{ opacity: 0, y: 14 }}
              animate={{ opacity: 1, y: 0 }}
              transition={{ duration: 0.5, delay: 0.18 + idx * 0.06, ease: [0.23, 1, 0.32, 1] }}
              className="space-y-1"
            >
              <div
                className="text-4xl sm:text-5xl lg:text-6xl font-bold font-mono-code tracking-[-0.04em] leading-none tabular-nums"
                style={{ color: item.color }}
              >
                {item.value}
              </div>
              <div className="text-xs sm:text-sm font-semibold tracking-tight" style={{ color: 'var(--fg-muted)' }}>
                {item.label}
              </div>
            </motion.div>
          ))}
        </div>
        <div className="mt-5 flex justify-center">
          <button
            type="button"
            data-sfx="silent"
            aria-expanded={showStatsDetails}
            onClick={() => {
              const next = !showStatsDetails;
              setShowStatsDetails(next);
              sound.play(next ? 'modalOpen' : 'modalClose', 0.85);
            }}
            className="pressable inline-flex items-center gap-2 rounded-full border px-3.5 py-1.5 text-[11px] font-semibold cursor-pointer"
            style={{
              borderColor: 'var(--border)',
              background: 'color-mix(in srgb, var(--card) 78%, transparent)',
              color: 'var(--fg-muted)',
              backdropFilter: 'blur(12px)',
            }}
          >
            <span
              aria-hidden="true"
              className={`status-lamp ${statsLive ? 'lamp-live lamp-pulse' : 'lamp-warn'}`}
              style={{ width: 6, height: 6 }}
            />
            <span>{showStatsDetails ? 'Hide verified breakdown' : 'View verified breakdown'}</span>
            <ChevronDown className={`h-3.5 w-3.5 transition-transform duration-200 ${showStatsDetails ? 'rotate-180' : ''}`} />
          </button>
        </div>

        <AnimatePresence initial={false}>
          {showStatsDetails && (
            <motion.div
              initial={{ opacity: 0, y: -8, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: -6, scale: 0.98 }}
              transition={{ duration: 0.22, ease: [0.23, 1, 0.32, 1] }}
              className="surface-card mt-4 mx-auto max-w-4xl p-4 sm:p-5 text-left space-y-4"
            >
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div className="space-y-2">
                  <div className="text-[11px] font-mono-code font-semibold uppercase tracking-wider" style={{ color: 'var(--success)' }}>
                    Downloads by package
                  </div>
                  <div className="space-y-1.5 text-xs">
                    {[
                      { label: 'Windows Portable (.zip)', value: stats.downloads_breakdown.win_zip },
                      { label: 'Windows Launcher (.exe)', value: stats.downloads_breakdown.win_exe },
                      { label: 'Linux CLI & Web (.tar.gz)', value: stats.downloads_breakdown.linux_tar },
                      { label: 'Android Companion (.apk)', value: stats.downloads_breakdown.android_apk },
                      { label: 'Excluded .sha256 checksums', value: stats.checksum_downloads_total, muted: true },
                    ].map((row) => (
                      <div key={row.label} className="flex items-center justify-between gap-2 border-b pb-1" style={{ borderColor: 'var(--border)' }}>
                        <span style={{ color: row.muted ? 'var(--fg-subtle)' : 'var(--fg-muted)' }}>{row.label}</span>
                        <span className="font-mono-code font-semibold tabular-nums" style={{ color: row.muted ? 'var(--fg-subtle)' : 'var(--fg)' }}>
                          {row.value.toLocaleString()}
                        </span>
                      </div>
                    ))}
                    <div className="flex items-center justify-between gap-2 pt-0.5 font-semibold">
                      <span style={{ color: 'var(--fg)' }}>Verified binary total (raw {stats.raw_downloads_total.toLocaleString()})</span>
                      <span className="font-mono-code tabular-nums" style={{ color: 'var(--success)' }}>
                        {stats.binary_downloads_total.toLocaleString()}
                      </span>
                    </div>
                  </div>
                </div>

                <div className="space-y-2">
                  <div className="text-[11px] font-mono-code font-semibold uppercase tracking-wider" style={{ color: 'var(--primary)' }}>
                    Installs &amp; retention (opt-out)
                  </div>
                  <div className="space-y-1.5 text-xs">
                    {[
                      { label: 'Desktop (Windows / Linux)', value: `${(stats.desktop_installs ?? stats.windows_installs + stats.linux_installs).toLocaleString()} (${stats.windows_installs} / ${stats.linux_installs})` },
                      { label: 'Mobile (Android / iOS / Unk)', value: `${(stats.mobile_installs ?? stats.android_installs + stats.ios_installs + stats.unknown_installs).toLocaleString()} (${stats.android_installs} / ${stats.ios_installs} / ${stats.unknown_installs})` },
                      { label: 'Active today (DAU clean)', value: stats.dau_clean.toLocaleString() },
                      { label: 'Active 7d / 30d', value: `${stats.active_7d.toLocaleString()} / ${stats.active_30d.toLocaleString()}` },
                      { label: 'Returning (2+ days) / Loyal', value: `${stats.returning_installs.toLocaleString()} / ${stats.loyal_installs.toLocaleString()}` },
                      { label: 'Quarantined burst / test noise', value: stats.excluded_installs.toLocaleString(), muted: true },
                    ].map((row) => (
                      <div key={row.label} className="flex items-center justify-between gap-2 border-b pb-1" style={{ borderColor: 'var(--border)' }}>
                        <span style={{ color: row.muted ? 'var(--fg-subtle)' : 'var(--fg-muted)' }}>{row.label}</span>
                        <span className="font-mono-code font-semibold tabular-nums" style={{ color: row.muted ? 'var(--fg-subtle)' : 'var(--fg)' }}>
                          {row.value}
                        </span>
                      </div>
                    ))}
                  </div>
                </div>
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t text-[11px]" style={{ borderColor: 'var(--border)', color: 'var(--fg-subtle)' }}>
                <span>
                  {statsLive ? 'Live from aggregate API' : 'Last verified snapshot'}
                  {stats.downloads_updated_at ? ` · ${new Date(stats.downloads_updated_at).toLocaleString('en-US', { month: 'short', day: 'numeric', year: 'numeric', hour: '2-digit', minute: '2-digit' })}` : ''}
                </span>
                <a
                  href="https://api.naborajs.me/functions/v1/clouddrive-stats"
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 font-semibold hover:underline"
                  style={{ color: 'var(--primary)' }}
                >
                  Inspect raw JSON <ExternalLink className="h-3 w-3" />
                </a>
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        <div className="mt-5 flex justify-center">
          <a
            href="#demo"
            className="flex items-center gap-1.5 text-[11px] font-medium opacity-65 hover:opacity-100 transition"
            style={{ color: 'var(--fg-muted)' }}
          >
            <span>Scroll to explore</span>
            <ArrowDown className="h-3 w-3 animate-bounce" />
          </a>
        </div>
      </motion.div>
    </section>
  );
}
