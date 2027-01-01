import { useRef, useState } from 'react';
import { motion, useScroll, useTransform } from 'framer-motion';
import { Monitor, Terminal } from 'lucide-react';
import { SCREENSHOT_SLIDES } from '../../data/media';
import { analytics } from '../../lib/analytics';
import { LoopGuide } from '../ui/LoopGuide';

export function ParallaxExplorer() {
  const containerRef = useRef<HTMLDivElement>(null);
  const [osMode, setOsMode] = useState<'windows' | 'linux'>('windows');

  const { scrollYProgress } = useScroll({
    target: containerRef,
    offset: ['start end', 'end start'],
  });

  // Distinct multi-layer parallax offsets (GPU transform only)
  const yHeroImg = useTransform(scrollYProgress, [0, 1], [60, -70]);
  const yLeftCard = useTransform(scrollYProgress, [0, 1], [95, -55]);
  const yRightCard = useTransform(scrollYProgress, [0, 1], [40, -95]);
  const rotateHero = useTransform(scrollYProgress, [0, 0.5, 1], [4, 0, -2.5]);
  const orbY = useTransform(scrollYProgress, [0, 1], [-80, 110]);

  return (
    <section
      id="explorer"
      ref={containerRef}
      className="relative py-24 sm:py-32 px-4 sm:px-6 overflow-hidden"
    >
      {/* Background Parallax Glow */}
      <motion.div
        style={{ y: orbY, background: 'var(--ambient-a)' }}
        className="pointer-events-none absolute right-0 top-1/4 h-[460px] w-[460px] rounded-full blur-[120px] opacity-65"
      />

      <div className="mx-auto max-w-6xl space-y-12 relative z-10">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-6">
          <div className="max-w-2xl space-y-3">
            <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--primary)' }}>
              Multi-Layer OS Showcase
            </div>
            <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
              Looks, feels, and mounts like local hardware.
            </h2>
            <p className="text-sm sm:text-base leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
              Browse multi-terabyte cloud drives directly inside Windows 11 File Explorer with live NTFS capacity meters — or run headless on Linux with <span className="font-mono-code">pwsh</span>, FUSE 3, and <span className="font-mono-code">systemd</span>.
            </p>
          </div>

          <div
            className="inline-flex shrink-0 rounded-lg border p-1 self-start md:self-auto"
            style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
          >
            {(
              [
                { id: 'windows', label: 'Windows Desktop', icon: Monitor },
                { id: 'linux', label: 'Linux CLI + Web UI', icon: Terminal },
              ] as const
            ).map((opt) => {
              const active = osMode === opt.id;
              const Icon = opt.icon;
              return (
                <button
                  key={opt.id}
                  type="button"
                  onClick={() => {
                    setOsMode(opt.id);
                    void analytics.track('os_switch', 'engagement', opt.id);
                  }}
                  className="relative flex items-center gap-2 whitespace-nowrap shrink-0 rounded-lg px-4 py-1.5 text-xs font-semibold cursor-pointer z-10"
                  style={{ color: active ? 'var(--primary-fg)' : 'var(--fg-muted)' }}
                >
                  {active && (
                    <motion.span
                      layoutId="osModeActivePill"
                      transition={{ type: 'spring', bounce: 0, duration: 0.32 }}
                      className="absolute inset-0 rounded-lg -z-10"
                      style={{ background: 'var(--primary)' }}
                    />
                  )}
                  <Icon className="h-3.5 w-3.5 shrink-0" /> {opt.label}
                </button>
              );
            })}
          </div>
        </div>

        {/* Main 3D Parallax Visual Stage */}
        <LoopGuide
          pose={osMode === 'windows' ? 'point-right' : 'coding'}
          title={osMode === 'windows' ? 'Loop • Windows Explorer' : 'Loop • Linux Coder Mode'}
          tip={
            osMode === 'windows'
              ? 'Scroll down to inspect real mounted drives, live capacity meters, and Explorer integration.'
              : 'One command installs pwsh, FUSE 3 mounts, and systemd services — ideal for headless boxes and coders.'
          }
          compact
          className="max-w-xl"
        />

        {osMode === 'windows' ? (
          <div className="space-y-8">
            <motion.div
              style={{ y: yHeroImg, rotateX: rotateHero, transformPerspective: 1200 }}
              className="surface-card overflow-hidden p-2 sm:p-3 shadow-2xl"
            >
              <img
                src={SCREENSHOT_SLIDES[0].src}
                alt={SCREENSHOT_SLIDES[0].title}
                className="w-full rounded-xl object-cover"
                loading="lazy"
              />
              <div className="flex flex-wrap items-center justify-between gap-2 px-3 pt-3 pb-1 text-xs">
                <span className="font-semibold">{SCREENSHOT_SLIDES[0].title}</span>
                <span className="font-mono-code" style={{ color: 'var(--fg-subtle)' }}>
                  G: 4.98 TB free • I: 0.99 TB free • T: 0.99 TB free
                </span>
              </div>
            </motion.div>

            {/* Dual Opposing Parallax Depth Cards */}
            <div className="grid grid-cols-1 md:grid-cols-2 gap-6 items-start">
              <motion.div style={{ y: yLeftCard }} className="surface-card overflow-hidden p-2.5 shadow-xl">
                <img
                  src={SCREENSHOT_SLIDES[1].src}
                  alt={SCREENSHOT_SLIDES[1].title}
                  className="w-full rounded-xl object-cover"
                  loading="lazy"
                />
                <div className="p-3">
                  <div className="text-sm font-semibold">{SCREENSHOT_SLIDES[1].title}</div>
                  <p className="text-xs mt-1" style={{ color: 'var(--fg-muted)' }}>{SCREENSHOT_SLIDES[1].caption}</p>
                </div>
              </motion.div>

              <motion.div style={{ y: yRightCard }} className="surface-card overflow-hidden p-2.5 shadow-xl md:mt-12">
                <img
                  src={SCREENSHOT_SLIDES[2].src}
                  alt={SCREENSHOT_SLIDES[2].title}
                  className="w-full rounded-xl object-cover"
                  loading="lazy"
                />
                <div className="p-3">
                  <div className="text-sm font-semibold">{SCREENSHOT_SLIDES[2].title}</div>
                  <p className="text-xs mt-1" style={{ color: 'var(--fg-muted)' }}>{SCREENSHOT_SLIDES[2].caption}</p>
                </div>
              </motion.div>
            </div>
          </div>
        ) : (
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
            <div className="surface-card p-6 space-y-4">
              <div className="text-xs font-mono-code font-semibold uppercase tracking-wider" style={{ color: 'var(--success)' }}>
                Headless CLI + FUSE 3 + systemd
              </div>
              <pre
                className="rounded-xl border p-4 text-xs font-mono-code overflow-x-auto leading-relaxed"
                style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}
              >
{`# One-command Linux setup (APT / DNF / Pacman / Zypper / APK)
bash ./scripts/install-linux.sh

# Manage every cloud account headlessly
nsclouddrive status
nsclouddrive mount all       # ~/CloudDrives/<account>
nsclouddrive cloud-copy      # Cross-cloud transfer
nsclouddrive ui start        # Local Web UI on 127.0.0.1:8899
nsclouddrive update          # SHA-256 verified updater`}
              </pre>
            </div>
            <div className="surface-card p-6 space-y-3 text-sm" style={{ color: 'var(--fg-muted)' }}>
              <h3 className="text-base font-semibold" style={{ color: 'var(--fg)' }}>Windows &amp; Linux Feature Parity</h3>
              <ul className="space-y-2.5 text-xs leading-relaxed">
                <li>• <strong style={{ color: 'var(--fg)' }}>Shared Core Contract:</strong> Same settings schema, dedup ledger, and durable transfer queue across OSes.</li>
                <li>• <strong style={{ color: 'var(--fg)' }}>FUSE 3 Mounts:</strong> Mounted directly under <span className="font-mono-code">~/CloudDrives/&lt;account&gt;</span> with GTK bookmarks.</li>
                <li>• <strong style={{ color: 'var(--fg)' }}>Direct TeraBox Env:</strong> Bypasses Windows WebDAV bridge using native rclone TeraBox environment.</li>
                <li>• <strong style={{ color: 'var(--fg)' }}>POSIX Security:</strong> XDG roots (<span className="font-mono-code">~/.config/nsclouddrive</span>) locked down with <span className="font-mono-code">chmod 600 / 700</span>.</li>
                <li>• <strong style={{ color: 'var(--fg)' }}>Optional Python Web Dashboard:</strong> Same-origin Liquid-Glass PWA served locally at <span className="font-mono-code">127.0.0.1:8899</span>.</li>
              </ul>
            </div>
          </div>
        )}
      </div>
    </section>
  );
}
