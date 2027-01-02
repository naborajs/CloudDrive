import { useState, useEffect } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Github,
  MessageSquare,
  Bug,
  Mail,
  Shield,
  X,
  ExternalLink,
  Globe,
  BookOpen,
  RefreshCw,
  FileText,
  Scale,
  BadgeCheck,
  Lock,
  CheckCircle2,
  ChevronDown,
} from 'lucide-react';
import { PolicyMarkdown } from '../ui/PolicyMarkdown';
import { LoopGuide } from '../ui/LoopGuide';
import type { PublicStats } from '../../data/fallbackStats';
import { sound } from '../../lib/sound';

interface LegalDocSpec {
  id: 'privacy' | 'security' | 'trademark' | 'license';
  label: string;
  file: string;
  accent: string;
  icon: typeof Shield;
  githubUrl: string;
}

const LEGAL_DOCS: LegalDocSpec[] = [
  {
    id: 'privacy',
    label: 'Privacy Policy',
    file: 'PRIVACY.md',
    accent: '#16A34A',
    icon: Lock,
    githubUrl: 'https://github.com/naborajs/CloudDrive/blob/main/PRIVACY.md',
  },
  {
    id: 'security',
    label: 'Security Policy',
    file: 'SECURITY.md',
    accent: '#2563EB',
    icon: Shield,
    githubUrl: 'https://github.com/naborajs/CloudDrive/blob/main/SECURITY.md',
  },
  {
    id: 'trademark',
    label: 'Trademark Policy',
    file: 'TRADEMARK.md',
    accent: '#0284C7',
    icon: BadgeCheck,
    githubUrl: 'https://github.com/naborajs/CloudDrive/blob/main/TRADEMARK.md',
  },
  {
    id: 'license',
    label: 'GPL-3.0 License',
    file: 'LICENSE',
    accent: '#6366F1',
    icon: Scale,
    githubUrl: 'https://github.com/naborajs/CloudDrive/blob/main/LICENSE',
  },
];

const PRIVACY_DIRECT_SUMMARY = [
  {
    title: 'Your files & logins stay yours',
    desc: 'We never collect filenames, folder structures, file contents, emails, passwords, cookies, or OAuth tokens.',
  },
  {
    title: 'Minimal, opt-out counting only',
    desc: 'The app may send a random install hash, app version, and OS family once every 24 hours. Disable anytime in Options or with DO_NOT_TRACK=1.',
  },
  {
    title: 'No ads, trackers, or data sales',
    desc: 'Zero third-party ad networks, zero behavioral profiling, and zero selling or renting of user data.',
  },
  {
    title: 'Your rights & deletion',
    desc: 'Stop all data locally at any time by disabling telemetry or uninstalling. Questions? Email nishant.ns.business@gmail.com.',
  },
];

export function Footer({ stats, statsLive = false }: { stats?: PublicStats; statsLive?: boolean }) {
  const [activeDoc, setActiveDoc] = useState<LegalDocSpec | null>(null);
  const [docContent, setDocContent] = useState<string>('');
  const [docLoading, setDocLoading] = useState(false);
  const [showBreakdown, setShowBreakdown] = useState(false);

  // Properly pause Lenis & lock background scroll whenever modal is open
  useEffect(() => {
    const isOpen = Boolean(activeDoc);
    window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: isOpen }));
    return () => {
      if (isOpen) {
        window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: false }));
      }
    };
  }, [activeDoc]);

  useEffect(() => {
    if (!activeDoc) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setActiveDoc(null);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [activeDoc]);

  const openLegalDoc = async (doc: LegalDocSpec) => {
    setActiveDoc(doc);
    setDocContent('');
    setDocLoading(true);
    try {
      const res = await fetch(`https://raw.githubusercontent.com/naborajs/CloudDrive/main/${doc.file}`);
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const txt = await res.text();
      setDocContent(txt);
    } catch {
      setDocContent(
        `Unable to load live **${doc.file}** right now. View the latest official document directly on [GitHub](${doc.githubUrl}).`
      );
    } finally {
      setDocLoading(false);
    }
  };

  const ActiveIcon = activeDoc?.icon ?? FileText;

  return (
    <footer className="border-t py-14 px-4 sm:px-6" style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}>
      <div className="mx-auto max-w-6xl space-y-10">
        <div className="grid grid-cols-1 md:grid-cols-[1.5fr_1fr_1fr] gap-10">
          {/* Brand & Creator Branding */}
          <div className="space-y-3.5">
            <div className="flex items-center gap-2.5">
              <img src="/media/logos/clouddrive.png" alt="NS Cloud Drive" className="h-9 w-9 object-contain" />
              <div>
                <div className="text-base font-bold tracking-tight leading-tight">NS Cloud Drive</div>
                <div className="text-[11px] font-mono-code" style={{ color: 'var(--fg-subtle)' }}>
                  by Naboraj Sarkar (NS)
                </div>
              </div>
            </div>
            <p className="text-xs leading-relaxed max-w-sm" style={{ color: 'var(--fg-muted)' }}>
              Free, open-source virtual filesystem for Windows, Linux, and Android. Source code licensed under <strong>GPL-3.0</strong>. Official name, Cloud Otter mascot, and icons protected under Trademark Policy.
            </p>
            <div className="flex flex-wrap gap-2 pt-1">
              <a
                href="https://naborajs.me"
                target="_blank"
                rel="noreferrer"
                className="pressable inline-flex items-center gap-1.5 rounded-lg border px-3 py-1 text-[11px] font-medium"
                style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
              >
                <Globe className="h-3 w-3" style={{ color: 'var(--primary)' }} /> naborajs.me
              </a>
              <a
                href="https://blog.naborajs.me"
                target="_blank"
                rel="noreferrer"
                className="pressable inline-flex items-center gap-1.5 rounded-lg border px-3 py-1 text-[11px] font-medium"
                style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
              >
                <BookOpen className="h-3 w-3" style={{ color: 'var(--success)' }} /> blog.naborajs.me
              </a>
            </div>
            <LoopGuide
              pose="star-repo"
              tip="Enjoying NS Cloud Drive? Help others discover it."
              href="https://github.com/naborajs/CloudDrive"
              hrefLabel="Star the repo →"
              compact
              className="mt-2 max-w-sm"
            />
          </div>

          <div className="space-y-2.5 text-xs">
            <div className="font-semibold uppercase tracking-wider text-[10px]" style={{ color: 'var(--fg-subtle)' }}>
              Project
            </div>
            <ul className="space-y-2" style={{ color: 'var(--fg-muted)' }}>
              <li><a href="https://github.com/naborajs/CloudDrive" target="_blank" rel="noreferrer" className="inline-flex items-center gap-2 hover:underline"><Github className="h-3.5 w-3.5" /> Source Code</a></li>
              <li><a href="https://github.com/naborajs/CloudDrive/discussions/1" target="_blank" rel="noreferrer" className="inline-flex items-center gap-2 hover:underline"><MessageSquare className="h-3.5 w-3.5" /> Discussions</a></li>
              <li><a href="https://github.com/naborajs/CloudDrive/issues" target="_blank" rel="noreferrer" className="inline-flex items-center gap-2 hover:underline"><Bug className="h-3.5 w-3.5" /> Issue Tracker</a></li>
              <li><a href="mailto:nishant.ns.business@gmail.com" className="inline-flex items-center gap-2 hover:underline"><Mail className="h-3.5 w-3.5" /> nishant.ns.business@gmail.com</a></li>
            </ul>
          </div>

          <div className="space-y-2.5 text-xs">
            <div className="font-semibold uppercase tracking-wider text-[10px]" style={{ color: 'var(--fg-subtle)' }}>
              Policies
            </div>
            <ul className="space-y-2" style={{ color: 'var(--fg-muted)' }}>
              {LEGAL_DOCS.map((doc) => {
                const Icon = doc.icon;
                return (
                  <li key={doc.id}>
                    <button
                      type="button"
                      onClick={() => void openLegalDoc(doc)}
                      className="inline-flex items-center gap-2 hover:underline cursor-pointer"
                    >
                      <Icon className="h-3.5 w-3.5" style={{ color: doc.accent }} />
                      {doc.label}
                    </button>
                  </li>
                );
              })}
            </ul>
          </div>
        </div>

        <div
          className="border-t pt-6 space-y-4 text-[11px]"
          style={{ borderColor: 'var(--border)', color: 'var(--fg-subtle)' }}
        >
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div>
              Copyright © 2026–2027 <strong style={{ color: 'var(--fg)' }}>NABORAJ SARKAR</strong> · NS Cloud Drive
            </div>
            <div className="flex flex-wrap items-center gap-4">
              {stats && (
                <button
                  type="button"
                  data-sfx="silent"
                  aria-expanded={showBreakdown}
                  onClick={() => {
                    const next = !showBreakdown;
                    setShowBreakdown(next);
                    sound.play(next ? 'modalOpen' : 'modalClose', 0.85);
                  }}
                  className="inline-flex items-center gap-1 font-medium hover:underline cursor-pointer bg-transparent border-0 p-0"
                  style={{ color: 'var(--fg-muted)' }}
                >
                  <span>{showBreakdown ? 'Hide verified breakdown' : 'View verified breakdown'}</span>
                  <ChevronDown className={`h-3.5 w-3.5 transition-transform duration-200 ${showBreakdown ? 'rotate-180' : ''}`} />
                </button>
              )}
              <span className="font-mono-code">
                Releases, contributors &amp; policies stay synced with GitHub
              </span>
            </div>
          </div>

          <AnimatePresence initial={false}>
            {stats && showBreakdown && (
              <motion.div
                initial={{ opacity: 0, y: -6 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.2, ease: [0.23, 1, 0.32, 1] }}
                className="pt-4 border-t grid grid-cols-1 md:grid-cols-2 gap-x-10 gap-y-5 text-xs"
                style={{ borderColor: 'var(--border)' }}
              >
                <div className="space-y-1.5">
                  <div className="text-[10.5px] font-mono-code font-semibold uppercase tracking-wider pb-1" style={{ color: 'var(--success)' }}>
                    Downloads by package
                  </div>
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

                <div className="space-y-1.5">
                  <div className="text-[10.5px] font-mono-code font-semibold uppercase tracking-wider pb-1" style={{ color: 'var(--primary)' }}>
                    Installs &amp; retention (opt-out)
                  </div>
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
                  <div className="flex flex-wrap items-center justify-between gap-2 pt-1 text-[11px]" style={{ color: 'var(--fg-subtle)' }}>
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
                </div>
              </motion.div>
            )}
          </AnimatePresence>
        </div>
      </div>

      {/* Clean, Scrollable Legal Policy Modal */}
      <AnimatePresence>
        {activeDoc && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onClick={() => setActiveDoc(null)}
            className="fixed inset-0 z-[100] flex items-center justify-center bg-black/50 backdrop-blur-sm p-3 sm:p-6 overscroll-contain"
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-labelledby="legal-modal-title"
              initial={{ scale: 0.95, opacity: 0, y: 12 }}
              animate={{ scale: 1, opacity: 1, y: 0 }}
              exit={{ scale: 0.96, opacity: 0, y: 8 }}
              transition={{ type: 'spring', bounce: 0.12, duration: 0.3 }}
              onClick={(e) => e.stopPropagation()}
              className="w-full max-w-4xl h-[86vh] max-h-[820px] flex flex-col rounded-xl border shadow-2xl overflow-hidden"
              style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
            >
              {/* Clean Header — Direct Plain-English Answer First */}
              <div
                className="shrink-0 border-b px-5 sm:px-6 pt-5 pb-4 space-y-4"
                style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}
              >
                <div className="flex items-center justify-between gap-4">
                  <div className="flex items-center gap-3 min-w-0">
                    <div
                      className="flex h-11 w-11 shrink-0 items-center justify-center rounded-lg"
                      style={{
                        background: `color-mix(in srgb, ${activeDoc.accent} 14%, transparent)`,
                        color: activeDoc.accent,
                      }}
                    >
                      <ActiveIcon className="h-5 w-5" />
                    </div>
                    <h4 id="legal-modal-title" className="text-2xl sm:text-3xl font-bold tracking-tight leading-none truncate">
                      {activeDoc.label}
                    </h4>
                  </div>
                  <div className="flex items-center gap-1.5 shrink-0">
                    <a
                      href={activeDoc.githubUrl}
                      target="_blank"
                      rel="noreferrer"
                      className="pressable hidden sm:inline-flex items-center gap-1.5 rounded-xl border px-3 py-1.5 text-xs font-medium"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
                    >
                      GitHub <ExternalLink className="h-3.5 w-3.5" />
                    </a>
                    <button
                      type="button"
                      onClick={() => setActiveDoc(null)}
                      className="pressable rounded-xl border p-2 cursor-pointer"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
                      aria-label="Close policy dialog"
                    >
                      <X className="h-4 w-4" />
                    </button>
                  </div>
                </div>

                {/* 4-Tab Policy Switcher */}
                <div className="flex gap-1.5 overflow-x-auto pb-0.5">
                  {LEGAL_DOCS.map((d) => {
                    const selected = d.id === activeDoc.id;
                    const DIcon = d.icon;
                    return (
                      <button
                        key={d.id}
                        type="button"
                        onClick={() => void openLegalDoc(d)}
                        className="pressable inline-flex items-center gap-1.5 rounded-lg border px-3.5 py-1.5 text-xs font-medium whitespace-nowrap cursor-pointer"
                        style={{
                          borderColor: selected ? d.accent : 'var(--border)',
                          background: selected ? `color-mix(in srgb, ${d.accent} 12%, var(--card))` : 'var(--card)',
                          color: selected ? d.accent : 'var(--fg-muted)',
                        }}
                      >
                        <DIcon className="h-3.5 w-3.5" />
                        {d.label}
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Scrollable Body (data-lenis-prevent ensures smooth independent scrolling!) */}
              <div
                data-lenis-prevent
                className="flex-1 min-h-0 overflow-y-auto overscroll-contain p-5 sm:p-7 space-y-6"
              >
                {/* Plain-English Direct Answer First (Privacy Policy) */}
                {activeDoc.id === 'privacy' && (
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                    {PRIVACY_DIRECT_SUMMARY.map((item) => (
                      <div
                        key={item.title}
                        className="rounded-lg border p-4 space-y-1"
                        style={{
                          borderColor: 'color-mix(in srgb, var(--success) 26%, var(--border))',
                          background: 'color-mix(in srgb, var(--success) 5%, var(--canvas-alt))',
                        }}
                      >
                        <div className="flex items-center gap-2 text-xs font-bold" style={{ color: 'var(--fg)' }}>
                          <CheckCircle2 className="h-4 w-4 shrink-0" style={{ color: 'var(--success)' }} />
                          <span>{item.title}</span>
                        </div>
                        <p className="text-xs leading-relaxed pl-6" style={{ color: 'var(--fg-muted)' }}>
                          {item.desc}
                        </p>
                      </div>
                    ))}
                  </div>
                )}

                {docLoading ? (
                  <div className="flex flex-col items-center justify-center gap-3 py-16 text-xs" style={{ color: 'var(--fg-muted)' }}>
                    <RefreshCw className="h-5 w-5 animate-spin" style={{ color: activeDoc.accent }} />
                    <span>Loading full document from GitHub...</span>
                  </div>
                ) : activeDoc.id === 'license' ? (
                  <pre
                    className="whitespace-pre-wrap font-mono-code text-[11px] leading-relaxed rounded-lg border p-5"
                    style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg-muted)' }}
                  >
                    {docContent}
                  </pre>
                ) : (
                  <PolicyMarkdown content={docContent} />
                )}
              </div>

              <div
                className="shrink-0 border-t px-5 sm:px-6 py-3 flex flex-wrap items-center justify-between gap-2 text-[11px]"
                style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg-subtle)' }}
              >
                <span>
                  NS Cloud Drive · Maintained by <strong style={{ color: 'var(--fg)' }}>Naboraj Sarkar</strong>
                </span>
                <a href={activeDoc.githubUrl} target="_blank" rel="noreferrer" className="hover:underline">
                  View source on GitHub →
                </a>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </footer>
  );
}
