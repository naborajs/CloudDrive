import { useEffect, useMemo, useRef, useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Download,
  Copy,
  Check,
  ExternalLink,
  ShieldAlert,
  Terminal,
  Monitor,
  Smartphone,
  FolderArchive,
  FileCode2,
  ChevronDown,
  Mail,
  MessageSquare,
  Bug,
  Star,
  Layers,
  CheckSquare,
  Square,
} from 'lucide-react';
import type { ReleaseInfo } from '../../data/fallbackRelease';
import type { PublicStats } from '../../data/fallbackStats';
import { formatBytes } from '../../lib/sha256';
import { detectUserOs } from '../../lib/github';
import { MascotStage3D } from '../ui/MascotStage3D';
import { emitDownloadStarted } from '../ui/PostDownloadBridge';
import { analytics } from '../../lib/analytics';
import { sound } from '../../lib/sound';

interface DownloadsHubProps {
  latest: ReleaseInfo;
  history: ReleaseInfo[];
  live: boolean;
  stats: PublicStats;
}

type PlatformFilter = 'all' | 'windows' | 'linux' | 'android' | 'source';

interface DownloadRow {
  id: string;
  name: string;
  label: string;
  description: string;
  platformGroup: Exclude<PlatformFilter, 'all'>;
  platformLabel: string;
  kind: string;
  sizeBytes: number;
  downloadCount: number;
  downloadUrl: string;
  isChecksum?: boolean;
  isSource?: boolean;
}

const PLATFORM_META: Record<
  PlatformFilter,
  {
    label: string;
    mascot: string;
    alt: string;
    glowA: string;
    glowB: string;
    caption: string;
  }
> = {
  all: {
    label: 'All Platforms & Files',
    mascot: '/media/mascot/otter-downloads.webp',
    alt: '3D Cloud Otter waving beside an open blue release box',
    glowA: 'rgba(56, 189, 248, 0.24)',
    glowB: 'rgba(74, 222, 128, 0.20)',
    caption: 'Every desktop binary, mobile APK, checksum & source archive',
  },
  windows: {
    label: 'Windows x64',
    mascot: '/media/mascot/otter-windows.webp',
    alt: '3D Cloud Otter holding a glowing 4-pane blue Windows desktop panel',
    glowA: 'rgba(37, 99, 235, 0.24)',
    glowB: 'rgba(56, 189, 248, 0.20)',
    caption: 'Portable ZIP bundle & standalone native launcher EXE',
  },
  linux: {
    label: 'Linux x64',
    mascot: '/media/mascot/otter-linux.webp',
    alt: '3D Cloud Otter with glasses coding on a laptop for Linux',
    glowA: 'rgba(16, 185, 129, 0.22)',
    glowB: 'rgba(56, 189, 248, 0.18)',
    caption: 'Headless PowerShell CLI, FUSE 3 mounts & local Python Web UI',
  },
  android: {
    label: 'Android',
    mascot: '/media/mascot/otter-mobile.webp',
    alt: '3D Cloud Otter smiling and holding an Android smartphone',
    glowA: 'rgba(34, 197, 94, 0.22)',
    glowB: 'rgba(14, 165, 233, 0.20)',
    caption: 'Signed arm64-v8a companion app with QR pairing & P2P',
  },
  source: {
    label: 'Source Code (Folders)',
    mascot: '/media/mascot/otter-demo.webp',
    alt: '3D Cloud Otter presenting the full open-source repository',
    glowA: 'rgba(99, 102, 241, 0.22)',
    glowB: 'rgba(56, 189, 248, 0.18)',
    caption: 'Full repository snapshot with all scripts, UI & docs',
  },
};

const QUICKSTART = [
  {
    id: 'windows',
    label: 'Windows PowerShell',
    cmd: `# Optional: verify file hash after downloading\nGet-FileHash -Path .\\NSCloudDrive.exe -Algorithm SHA256\n\n# Or run directly from the cloned repository\n.\\NSCloudDrive.cmd`,
  },
  {
    id: 'linux',
    label: 'Linux CLI',
    cmd: `bash ./scripts/install-linux.sh\nnsclouddrive status\nnsclouddrive mount all\nnsclouddrive ui start`,
  },
  {
    id: 'android',
    label: 'Android APK',
    cmd: `# Optional: verify APK checksum locally\nsha256sum NSCloudDrive-vX.Y.Z-Android.apk\n# Open on Android & allow Install unknown apps once`,
  },
];

interface DropdownOption<T extends string> {
  value: T;
  label: string;
  sublabel?: string;
}

function CustomDropdown<T extends string>({
  label,
  ariaLabel,
  value,
  options,
  onChange,
  mono = false,
}: {
  label: string;
  ariaLabel: string;
  value: T;
  options: DropdownOption<T>[];
  onChange: (next: T) => void;
  mono?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (e: PointerEvent) => {
      if (rootRef.current && !rootRef.current.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    window.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('keydown', onKey);
    return () => {
      window.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('keydown', onKey);
    };
  }, [open]);

  const active = options.find((o) => o.value === value) ?? options[0];

  return (
    <div ref={rootRef} className="relative space-y-1">
      <span
        className="block text-[10px] font-mono-code font-semibold uppercase tracking-wider"
        style={{ color: 'var(--fg-subtle)' }}
      >
        {label}
      </span>
      <button
        type="button"
        data-sfx="silent"
        aria-label={ariaLabel}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={() => {
          setOpen((v) => {
            const next = !v;
            sound.play(next ? 'modalOpen' : 'modalClose');
            return next;
          });
        }}
        className={`w-full flex items-center justify-between gap-2 rounded-lg border px-3.5 py-2.5 text-left text-xs font-semibold cursor-pointer transition-colors ${mono ? 'font-mono-code' : ''}`}
        style={{
          borderColor: open ? 'var(--primary)' : 'var(--border)',
          background: 'var(--card)',
          color: 'var(--fg)',
        }}
      >
        <span className="truncate">{active?.label ?? value}</span>
        <ChevronDown
          className="h-4 w-4 shrink-0 transition-transform duration-200"
          style={{
            color: 'var(--fg-muted)',
            transform: open ? 'rotate(180deg)' : 'rotate(0deg)',
          }}
        />
      </button>

      <AnimatePresence>
        {open && (
          <motion.ul
            role="listbox"
            aria-label={ariaLabel}
            data-lenis-prevent
            initial={{ opacity: 0, y: -4, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -4, scale: 0.98 }}
            transition={{ duration: 0.16, ease: [0.23, 1, 0.32, 1] }}
            className="absolute left-0 right-0 top-full mt-1.5 z-40 max-h-64 overflow-y-auto overscroll-contain rounded-lg border p-1 shadow-xl backdrop-blur-xl"
            style={{
              borderColor: 'var(--border)',
              background: 'color-mix(in srgb, var(--popover) 94%, transparent)',
            }}
          >
            {options.map((opt) => {
              const selected = opt.value === value;
              return (
                <li key={opt.value} role="option" aria-selected={selected}>
                  <button
                    type="button"
                    onClick={() => {
                      onChange(opt.value);
                      setOpen(false);
                    }}
                    className={`w-full flex items-center justify-between gap-2 rounded-md px-3 py-2 text-left text-xs cursor-pointer transition-colors ${mono ? 'font-mono-code' : ''}`}
                    style={{
                      background: selected
                        ? 'color-mix(in srgb, var(--primary) 13%, transparent)'
                        : 'transparent',
                      color: selected ? 'var(--primary)' : 'var(--fg)',
                      fontWeight: selected ? 600 : 500,
                    }}
                  >
                    <span className="truncate">{opt.label}</span>
                    {selected && <Check className="h-3.5 w-3.5 shrink-0" />}
                  </button>
                </li>
              );
            })}
          </motion.ul>
        )}
      </AnimatePresence>
    </div>
  );
}

const CONTACT_EMAIL = 'nishant.ns.business@gmail.com';

function initialPlatform(): PlatformFilter {
  const os = detectUserOs();
  if (os === 'windows' || os === 'linux' || os === 'android') return os;
  return 'all';
}

export function DownloadsHub({ latest, history, live, stats }: DownloadsHubProps) {
  const releases = history.length > 0 ? history : [latest];
  const [selectedTag, setSelectedTag] = useState<string>(latest.tagName);
  const [platform, setPlatform] = useState<PlatformFilter>(() => initialPlatform());
  const [includeChecksums, setIncludeChecksums] = useState(false);
  const [includeSource, setIncludeSource] = useState(true);
  const [selectedIds, setSelectedIds] = useState<Set<string>>(() => new Set());
  const [batchStatus, setBatchStatus] = useState<string | null>(null);
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [installTab, setInstallTab] = useState(() => {
    const os = detectUserOs();
    return os === 'linux' || os === 'android' ? os : 'windows';
  });

  // Preload the 3 OS mascot renders so switching Windows/Linux/Android feels instant on mobile & desktop
  useEffect(() => {
    (['windows', 'linux', 'android'] as const).forEach((key) => {
      const img = new Image();
      img.src = PLATFORM_META[key].mascot;
    });
  }, []);

  const activeRelease = useMemo(
    () => releases.find((r) => r.tagName === selectedTag) ?? latest,
    [releases, selectedTag, latest]
  );

  const getBreakdownCount = (kind: string, fallback: number, isLatest: boolean) => {
    if (!isLatest) return fallback;
    if (kind === 'win_zip') return Math.max(fallback, stats.downloads_breakdown.win_zip);
    if (kind === 'win_exe') return Math.max(fallback, stats.downloads_breakdown.win_exe);
    if (kind === 'linux_tar') return Math.max(fallback, stats.downloads_breakdown.linux_tar);
    if (kind === 'android_apk') return Math.max(fallback, stats.downloads_breakdown.android_apk);
    return fallback;
  };

  // Build unified downloadable row list for the selected release (binaries, checksums, and source folders)
  const allRows = useMemo<DownloadRow[]>(() => {
    const isLatest = activeRelease.tagName === latest.tagName;
    const rows: DownloadRow[] = [];

    for (const asset of activeRelease.assets) {
      let group: Exclude<PlatformFilter, 'all'> = 'source';
      if (asset.kind === 'win_zip' || asset.kind === 'win_exe') group = 'windows';
      else if (asset.kind === 'linux_tar') group = 'linux';
      else if (asset.kind === 'android_apk') group = 'android';

      rows.push({
        id: `asset:${asset.name}`,
        name: asset.name,
        label: asset.label,
        description: asset.description,
        platformGroup: group,
        platformLabel: asset.platform,
        kind: asset.kind,
        sizeBytes: asset.sizeBytes,
        downloadCount: getBreakdownCount(asset.kind, asset.downloadCount, isLatest),
        downloadUrl: asset.downloadUrl,
      });

      if (asset.sha256Url) {
        rows.push({
          id: `sha:${asset.name}`,
          name: `${asset.name}.sha256`,
          label: `${asset.label} Checksum`,
          description: 'SHA-256 text file for manual command-line verification.',
          platformGroup: group,
          platformLabel: 'SHA-256',
          kind: 'checksum',
          sizeBytes: 0,
          downloadCount: 0,
          downloadUrl: asset.sha256Url,
          isChecksum: true,
        });
      }
    }

    const zipUrl =
      activeRelease.zipballUrl ||
      `https://github.com/naborajs/CloudDrive/archive/refs/tags/${encodeURIComponent(activeRelease.tagName)}.zip`;
    const tarUrl =
      activeRelease.tarballUrl ||
      `https://github.com/naborajs/CloudDrive/archive/refs/tags/${encodeURIComponent(activeRelease.tagName)}.tar.gz`;

    rows.push(
      {
        id: `src:${activeRelease.tagName}:zip`,
        name: `CloudDrive-${activeRelease.tagName}-source.zip`,
        label: 'Full Source Folder (ZIP)',
        description: 'Complete repository tree: src/, scripts/, mobile/, website/, docs/ & tests/.',
        platformGroup: 'source',
        platformLabel: 'Source',
        kind: 'source_zip',
        sizeBytes: 0,
        downloadCount: 0,
        downloadUrl: zipUrl,
        isSource: true,
      },
      {
        id: `src:${activeRelease.tagName}:tar`,
        name: `CloudDrive-${activeRelease.tagName}-source.tar.gz`,
        label: 'Full Source Folder (TAR.GZ)',
        description: 'Compressed tarball snapshot for Linux/macOS packaging & code review.',
        platformGroup: 'source',
        platformLabel: 'Source',
        kind: 'source_tar',
        sizeBytes: 0,
        downloadCount: 0,
        downloadUrl: tarUrl,
        isSource: true,
      }
    );

    return rows;
  }, [activeRelease, latest.tagName, stats.downloads_breakdown]);

  const visibleRows = useMemo(() => {
    return allRows.filter((row) => {
      if (row.isChecksum && !includeChecksums) return false;
      if (platform === 'all') {
        if (row.isSource && !includeSource) return false;
        return true;
      }
      return row.platformGroup === platform;
    });
  }, [allRows, platform, includeChecksums, includeSource]);

  const selectedVisibleRows = useMemo(
    () => visibleRows.filter((r) => selectedIds.has(r.id)),
    [visibleRows, selectedIds]
  );

  const selectedTotalBytes = useMemo(
    () => selectedVisibleRows.reduce((sum, r) => sum + (r.sizeBytes || 0), 0),
    [selectedVisibleRows]
  );

  const allVisibleSelected = visibleRows.length > 0 && selectedVisibleRows.length === visibleRows.length;

  const toggleRow = (id: string) => {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const toggleSelectAll = () => {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (allVisibleSelected) {
        for (const r of visibleRows) next.delete(r.id);
      } else {
        for (const r of visibleRows) next.add(r.id);
      }
      return next;
    });
  };

  const triggerSingleDownload = (row: DownloadRow, source: string) => {
    void analytics.track('download_click', 'download', row.name, {
      release_tag: activeRelease.tagName,
      asset_name: row.name,
      asset_kind: row.kind,
      source_section: source,
    });
    if (source !== 'downloads_batch' || !row.isChecksum) {
      emitDownloadStarted({ fileName: row.name, platformLabel: row.platformLabel });
    }
    const link = document.createElement('a');
    link.href = row.downloadUrl;
    link.target = '_blank';
    link.rel = 'noreferrer';
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
  };

  const handleDownloadSelected = () => {
    if (selectedVisibleRows.length === 0) return;
    selectedVisibleRows.forEach((row, idx) => {
      window.setTimeout(() => {
        triggerSingleDownload(row, 'downloads_batch');
      }, idx * 350);
    });
    setBatchStatus(
      `Started ${selectedVisibleRows.length} download${selectedVisibleRows.length === 1 ? '' : 's'} (allow multiple downloads if prompted).`
    );
    window.setTimeout(() => setBatchStatus(null), 5000);
  };

  const copyText = async (id: string, text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopiedId(id);
      sound.play('success');
      analytics.track('command_copy', 'engagement', id);
      window.setTimeout(() => setCopiedId(null), 1600);
    } catch {
      // ignore clipboard errors
    }
  };

  const primaryOs: 'windows' | 'linux' | 'android' =
    platform === 'linux' || platform === 'android' ? platform : 'windows';
  const meta = PLATFORM_META[primaryOs];
  const primaryRow = useMemo(() => {
    const pick = (fn: (r: DownloadRow) => boolean) => allRows.find(fn);
    if (primaryOs === 'linux') return pick((r) => r.kind === 'linux_tar');
    if (primaryOs === 'android') return pick((r) => r.kind === 'android_apk');
    return pick((r) => r.kind === 'win_zip') ?? pick((r) => r.kind === 'win_exe');
  }, [allRows, primaryOs]);
  const primaryLabel =
    primaryOs === 'linux'
      ? 'Download for Linux'
      : primaryOs === 'android'
        ? 'Download Android APK'
        : 'Download for Windows';

  const renderIcon = (row: DownloadRow) => {
    if (row.isSource) return FolderArchive;
    if (row.isChecksum) return FileCode2;
    if (row.kind === 'linux_tar') return Terminal;
    if (row.kind === 'android_apk') return Smartphone;
    return Monitor;
  };

  const formatPublishedDate = (iso: string) => {
    const d = new Date(iso);
    if (!Number.isFinite(d.getTime())) return '';
    return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
  };

  return (
    <section id="downloads" className="scroll-mt-24 ambient-section-wash py-20 sm:py-28 px-4 sm:px-6 grid-backdrop">
      <div className="mx-auto max-w-5xl space-y-5">
        {/* Clean, Single-Focus Primary Download Card (Hick's Law + Fitts's Law) */}
        <div className="surface-card p-6 sm:p-10">
          <div className="grid grid-cols-1 md:grid-cols-[1.25fr_0.75fr] items-center gap-8">
            <div className="space-y-6 text-center md:text-left">
              <div className="space-y-2">
                <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
                  Download{' '}
                  <span className="font-mono-code" style={{ color: 'var(--primary)' }}>
                    {activeRelease.tagName}
                  </span>
                </h2>
                <p className="text-sm sm:text-base" style={{ color: 'var(--fg-muted)' }}>
                  Free, open source, no sign-up. Pick your device and start in seconds.
                </p>
              </div>

              {/* 3 Compact OS Switchers */}
              <div className="inline-flex flex-nowrap items-center justify-center md:justify-start gap-1 rounded-xl border p-1 max-w-full" style={{ borderColor: 'var(--border)', background: 'color-mix(in srgb, var(--canvas-alt) 80%, transparent)' }}>
                {(
                  [
                    { id: 'windows', label: 'Windows', icon: Monitor, rate: 0.96 },
                    { id: 'linux', label: 'Linux', icon: Terminal, rate: 1.04 },
                    { id: 'android', label: 'Android', icon: Smartphone, rate: 1.12 },
                  ] as const
                ).map((tab) => {
                  const Icon = tab.icon;
                  const active = primaryOs === tab.id;
                  return (
                    <button
                      key={tab.id}
                      type="button"
                      data-sfx="silent"
                      onClick={() => {
                        setPlatform(tab.id);
                        setInstallTab(tab.id);
                        sound.play('click', 0.95, tab.rate);
                      }}
                      className="pressable inline-flex items-center gap-1.5 rounded-lg px-2.5 sm:px-4 py-2 text-xs font-semibold whitespace-nowrap cursor-pointer transition-colors"
                      style={{
                        background: active ? 'var(--card)' : 'transparent',
                        color: active ? 'var(--fg)' : 'var(--fg-muted)',
                        boxShadow: active ? '0 1px 4px rgba(15,23,42,0.08)' : 'none',
                      }}
                    >
                      {active && (
                        <span
                          aria-hidden="true"
                          className={`status-lamp ${tab.id === 'windows' ? 'lamp-primary' : 'lamp-live'}`}
                          style={{ width: 5.5, height: 5.5 }}
                        />
                      )}
                      <Icon className="h-3.5 w-3.5" style={{ color: active ? 'var(--primary)' : 'currentColor' }} />
                      {tab.label}
                    </button>
                  );
                })}
              </div>

              {/* One Large Primary CTA */}
              <div className="flex flex-col items-center md:items-start gap-2.5">
                {primaryRow ? (
                  <a
                    href={primaryRow.downloadUrl}
                    target="_blank"
                    rel="noreferrer"
                    onClick={() => {
                      void analytics.track('download_click', 'download', primaryRow.name, {
                        release_tag: activeRelease.tagName,
                        asset_name: primaryRow.name,
                        asset_kind: primaryRow.kind,
                        source_section: 'downloads_primary_cta',
                      });
                      emitDownloadStarted({ fileName: primaryRow.name, platformLabel: primaryRow.platformLabel });
                    }}
                    className="pressable liquid-cta inline-flex items-center justify-center gap-2 rounded-xl px-5 sm:px-8 py-4 text-sm sm:text-base font-semibold w-full sm:w-auto sm:min-w-[260px] whitespace-nowrap"
                  >
                    <Download className="h-4 w-4 shrink-0" />
                    <span>{primaryLabel}</span>
                    {primaryRow.sizeBytes > 0 && (
                      <span className="font-mono-code text-xs opacity-85 shrink-0">
                        · {formatBytes(primaryRow.sizeBytes)}
                      </span>
                    )}
                  </a>
                ) : (
                  <a
                    href={activeRelease.htmlUrl}
                    target="_blank"
                    rel="noreferrer"
                    className="pressable liquid-cta inline-flex items-center justify-center gap-2 rounded-xl px-6 sm:px-8 py-4 text-sm font-semibold whitespace-nowrap"
                  >
                    <Download className="h-4 w-4" /> Open GitHub Releases
                  </a>
                )}

                {/* One-Command Direct Install Box directly below Download CTA */}
                {primaryOs !== 'android' ? (
                  <div
                    className="w-full max-w-xl rounded-xl border px-3 py-2 flex items-center gap-2 text-left"
                    style={{
                      borderColor: 'var(--border)',
                      background: 'color-mix(in srgb, var(--canvas-alt) 85%, transparent)',
                    }}
                  >
                    <Terminal className="h-3.5 w-3.5 shrink-0" style={{ color: 'var(--primary)' }} />
                    <code
                      className="text-[11px] font-mono-code truncate flex-1 select-all"
                      style={{ color: 'var(--fg)' }}
                      title={
                        primaryOs === 'linux'
                          ? 'curl -fsSL https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-linux.sh | bash'
                          : 'irm https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-windows.ps1 | iex'
                      }
                    >
                      {primaryOs === 'linux'
                        ? 'curl -fsSL https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-linux.sh | bash'
                        : 'irm https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-windows.ps1 | iex'}
                    </code>
                    <button
                      type="button"
                      data-sfx="silent"
                      onClick={() => {
                        const cmd =
                          primaryOs === 'linux'
                            ? 'curl -fsSL https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-linux.sh | bash'
                            : 'irm https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-windows.ps1 | iex';
                        void copyText(`hero_cmd_${primaryOs}`, cmd);
                      }}
                      className="pressable inline-flex items-center gap-1 rounded-md border px-2 py-1 text-[10.5px] font-semibold shrink-0 cursor-pointer"
                      style={{
                        borderColor: 'var(--border)',
                        background: 'var(--card)',
                        color: copiedId === `hero_cmd_${primaryOs}` ? 'var(--success)' : 'var(--fg)',
                      }}
                      aria-label={`Copy ${primaryOs} install command`}
                    >
                      {copiedId === `hero_cmd_${primaryOs}` ? (
                        <Check className="h-3 w-3" />
                      ) : (
                        <Copy className="h-3 w-3" />
                      )}
                      {copiedId === `hero_cmd_${primaryOs}` ? 'Copied' : 'Copy'}
                    </button>
                  </div>
                ) : (
                  <p className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                    Tap the downloaded APK on Android to install.
                  </p>
                )}

                <div className="flex flex-wrap items-center justify-center md:justify-start gap-x-3 gap-y-1 text-[11px]" style={{ color: 'var(--fg-subtle)' }}>
                  <span className="inline-flex items-center gap-1.5" style={{ color: live ? 'var(--success)' : 'var(--warning)' }}>
                    <span
                      aria-hidden="true"
                      className={`status-lamp ${live ? 'lamp-live lamp-pulse' : 'lamp-warn'}`}
                      style={{ width: 6, height: 6 }}
                    />
                    {live ? 'Synced' : 'Cached'}
                  </span>
                  {activeRelease.publishedAt && <span>{formatPublishedDate(activeRelease.publishedAt)}</span>}
                  <a
                    href={activeRelease.htmlUrl}
                    target="_blank"
                    rel="noreferrer"
                    onClick={() => void analytics.track('external_link', 'download', 'github_release_notes')}
                    className="hover:underline inline-flex items-center gap-1"
                    style={{ color: 'var(--primary)' }}
                  >
                    Release notes <ExternalLink className="h-3 w-3" />
                  </a>
                </div>
              </div>
            </div>

            {/* Dynamic Loop Character Stage matched to Selected OS */}
            <div className="relative z-0 flex flex-col items-center overflow-hidden">
              <AnimatePresence mode="wait">
                <motion.div
                  key={primaryOs}
                  initial={{ opacity: 0, y: 8, scale: 0.96 }}
                  animate={{ opacity: 1, y: 0, scale: 1 }}
                  exit={{ opacity: 0, y: -6, scale: 0.96, transition: { duration: 0.1 } }}
                  transition={{ type: 'spring', stiffness: 360, damping: 28 }}
                  className="w-full"
                >
                  <MascotStage3D
                    src={meta.mascot}
                    alt={meta.alt}
                    glowA={meta.glowA}
                    glowB={meta.glowB}
                    floatY={7}
                    floatDuration={4.2}
                    priority
                    className="min-h-[190px]"
                    imgClassName="w-[66%] max-w-[220px]"
                  />
                </motion.div>
              </AnimatePresence>
            </div>
          </div>

          {/* Progressive Disclosure Toggle for Power Users */}
          <div className="relative z-10 mt-7 pt-5 border-t flex items-center justify-center" style={{ borderColor: 'var(--border)' }}>
            <button
              type="button"
              data-sfx="silent"
              aria-expanded={showAdvanced}
              onClick={() => {
                const next = !showAdvanced;
                setShowAdvanced(next);
                sound.play(next ? 'modalOpen' : 'modalClose', 0.9);
              }}
              className="pressable inline-flex items-center gap-2 rounded-lg px-4 py-2 text-xs font-semibold cursor-pointer"
              style={{
                background: showAdvanced ? 'color-mix(in srgb, var(--primary) 12%, transparent)' : 'transparent',
                color: showAdvanced ? 'var(--primary)' : 'var(--fg-muted)',
              }}
            >
              <span>{showAdvanced ? 'Hide' : 'All'} versions, files &amp; commands</span>
              <span className="font-mono-code text-[10px] opacity-75">({releases.length})</span>
              <ChevronDown className={`h-3.5 w-3.5 transition-transform duration-200 ${showAdvanced ? 'rotate-180' : ''}`} />
            </button>
          </div>
        </div>

        {/* Collapsible Power-User Drawer: Versions, Checksums, Source, Batch Download & CLI */}
        <AnimatePresence initial={false}>
          {showAdvanced && (
            <motion.div
              initial={{ opacity: 0, y: -8 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -6 }}
              transition={{ duration: 0.24, ease: [0.23, 1, 0.32, 1] }}
              className="space-y-5"
            >
              <div className="surface-card relative z-20">
                <div
                  className="rounded-t-[var(--radius-card)] border-b p-4 sm:p-5 flex flex-col lg:flex-row lg:items-center justify-between gap-4 relative z-20"
                  style={{
                    borderColor: 'var(--border)',
                    background: 'color-mix(in srgb, var(--canvas-alt) 72%, transparent)',
                  }}
                >
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 flex-1 max-w-2xl">
                    <CustomDropdown<PlatformFilter>
                      label="Filter"
                      ariaLabel="Select platform or package type"
                      value={platform}
                      onChange={(next) => setPlatform(next)}
                      options={[
                        { value: 'all', label: 'All Platforms & Files' },
                        { value: 'windows', label: 'Windows x64 (.zip / .exe)' },
                        { value: 'linux', label: 'Linux x64 (.tar.gz)' },
                        { value: 'android', label: 'Android (.apk)' },
                        { value: 'source', label: 'Source Code (.zip / .tar.gz)' },
                      ]}
                    />

                    <CustomDropdown<string>
                      label={`Version (${releases.length})`}
                      ariaLabel="Select release version"
                      value={activeRelease.tagName}
                      mono
                      onChange={(next) => {
                        setSelectedTag(next);
                        setSelectedIds(new Set());
                      }}
                      options={releases.map((rel, idx) => ({
                        value: rel.tagName,
                        label: `${rel.tagName}${idx === 0 ? ' (Latest)' : ''}${rel.publishedAt ? ` — ${formatPublishedDate(rel.publishedAt)}` : ''}`,
                      }))}
                    />
                  </div>

                  <div className="flex flex-wrap items-center gap-3 text-xs">
                    {platform === 'all' && (
                      <label className="inline-flex items-center gap-2 cursor-pointer select-none" style={{ color: 'var(--fg-muted)' }}>
                        <input
                          type="checkbox"
                          checked={includeSource}
                          onChange={(e) => setIncludeSource(e.target.checked)}
                          className="h-3.5 w-3.5 rounded accent-[var(--primary)] cursor-pointer"
                        />
                        <span>Source</span>
                      </label>
                    )}
                    <label className="inline-flex items-center gap-2 cursor-pointer select-none" style={{ color: 'var(--fg-muted)' }}>
                      <input
                        type="checkbox"
                        checked={includeChecksums}
                        onChange={(e) => setIncludeChecksums(e.target.checked)}
                        className="h-3.5 w-3.5 rounded accent-[var(--primary)] cursor-pointer"
                      />
                      <span className="font-mono-code">.sha256</span>
                    </label>
                  </div>
                </div>

                {/* Quick Platform Tabs Bar */}
                <div
                  className="border-b px-4 sm:px-5 py-2 flex items-center gap-1.5 overflow-x-auto"
                  style={{ borderColor: 'var(--border)' }}
                >
                  {(
                    [
                      { id: 'all', label: 'All', icon: Layers },
                      { id: 'windows', label: 'Windows', icon: Monitor },
                      { id: 'linux', label: 'Linux', icon: Terminal },
                      { id: 'android', label: 'Android', icon: Smartphone },
                      { id: 'source', label: 'Source', icon: FolderArchive },
                    ] as const
                  ).map((tab) => {
                    const Icon = tab.icon;
                    const active = platform === tab.id;
                    return (
                      <button
                        key={tab.id}
                        type="button"
                        onClick={() => setPlatform(tab.id)}
                        className="pressable inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-medium whitespace-nowrap cursor-pointer border"
                        style={{
                          borderColor: active ? 'var(--primary)' : 'transparent',
                          background: active ? 'color-mix(in srgb, var(--primary) 13%, transparent)' : 'transparent',
                          color: active ? 'var(--primary)' : 'var(--fg-muted)',
                        }}
                      >
                        <Icon className="h-3.5 w-3.5" />
                        {tab.label}
                      </button>
                    );
                  })}
                </div>

                {/* Selectable File List */}
                <div>
                  <div
                    className="hidden sm:grid grid-cols-[auto_1.5fr_0.55fr_0.45fr_auto] items-center gap-4 px-5 py-2 text-[10px] font-mono-code font-semibold uppercase tracking-wider border-b"
                    style={{ borderColor: 'var(--border)', color: 'var(--fg-subtle)' }}
                  >
                    <button
                      type="button"
                      onClick={toggleSelectAll}
                      className="flex items-center justify-center cursor-pointer"
                      aria-label={allVisibleSelected ? 'Deselect all visible files' : 'Select all visible files'}
                    >
                      {allVisibleSelected ? (
                        <CheckSquare className="h-4 w-4" style={{ color: 'var(--primary)' }} />
                      ) : (
                        <Square className="h-4 w-4" />
                      )}
                    </button>
                    <span>File</span>
                    <span>Type</span>
                    <span>Size</span>
                    <span className="text-right">Action</span>
                  </div>

                  {visibleRows.length === 0 ? (
                    <div className="px-5 py-8 text-center text-xs" style={{ color: 'var(--fg-muted)' }}>
                      No matching files in {activeRelease.tagName}.
                    </div>
                  ) : (
                    <div className="divide-y" style={{ borderColor: 'var(--border)' }}>
                      {visibleRows.map((row) => {
                        const Icon = renderIcon(row);
                        const checked = selectedIds.has(row.id);
                        return (
                          <div
                            key={row.id}
                            onClick={() => toggleRow(row.id)}
                            className="grid grid-cols-1 sm:grid-cols-[auto_1.5fr_0.55fr_0.45fr_auto] items-start sm:items-center gap-3 sm:gap-4 px-4 sm:px-5 py-3 cursor-pointer transition-colors"
                            style={{
                              background: checked ? 'color-mix(in srgb, var(--primary) 8%, transparent)' : 'transparent',
                              borderColor: 'var(--border)',
                            }}
                          >
                            <div className="flex items-center gap-3 sm:gap-0">
                              <input
                                type="checkbox"
                                checked={checked}
                                onChange={() => toggleRow(row.id)}
                                onClick={(e) => e.stopPropagation()}
                                aria-label={`Select ${row.name}`}
                                className="h-4 w-4 rounded accent-[var(--primary)] cursor-pointer shrink-0"
                              />
                              <div className="flex sm:hidden items-center gap-2 min-w-0">
                                <Icon className="h-4 w-4 shrink-0" style={{ color: row.isSource ? 'var(--info)' : row.isChecksum ? 'var(--fg-muted)' : 'var(--primary)' }} />
                                <span className="text-xs font-semibold truncate">{row.label}</span>
                              </div>
                            </div>

                            <div className="flex items-center gap-3 min-w-0">
                              <div
                                className="hidden sm:flex h-8 w-8 shrink-0 items-center justify-center rounded-lg border"
                                style={{
                                  borderColor: 'var(--border)',
                                  background: 'color-mix(in srgb, var(--primary) 10%, var(--card))',
                                  color: row.isSource ? 'var(--info)' : row.isChecksum ? 'var(--fg-muted)' : 'var(--primary)',
                                }}
                              >
                                <Icon className="h-4 w-4" />
                              </div>
                              <div className="min-w-0">
                                <div className="hidden sm:flex items-center gap-2 flex-wrap">
                                  <span className="text-sm font-semibold">{row.label}</span>
                                  {row.downloadCount > 0 && (
                                    <span className="rounded px-1.5 py-0.5 text-[10px] font-mono-code" style={{ background: 'var(--muted)', color: 'var(--fg-muted)' }}>
                                      {row.downloadCount} dl
                                    </span>
                                  )}
                                </div>
                                <div className="text-[11px] font-mono-code truncate" style={{ color: 'var(--fg-subtle)' }}>
                                  {row.name}
                                </div>
                              </div>
                            </div>

                            <div className="hidden sm:block text-[11px] font-mono-code" style={{ color: 'var(--fg-muted)' }}>
                              {row.platformLabel}
                            </div>

                            <div className="hidden sm:block text-[11px] font-mono-code tabular-nums" style={{ color: 'var(--fg-muted)' }}>
                              {row.sizeBytes > 0 ? formatBytes(row.sizeBytes) : row.isChecksum ? 'Text' : 'Archive'}
                            </div>

                            <div className="flex items-center justify-end gap-2 w-full sm:w-auto">
                              <a
                                href={row.downloadUrl}
                                target="_blank"
                                rel="noreferrer"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  void analytics.track('download_click', 'download', row.name, {
                                    release_tag: activeRelease.tagName,
                                    asset_name: row.name,
                                    asset_kind: row.kind,
                                    source_section: 'downloads_picker',
                                  });
                                  emitDownloadStarted({ fileName: row.name, platformLabel: row.platformLabel });
                                }}
                                className="pressable inline-flex items-center gap-1.5 rounded-lg px-3.5 py-1.5 text-xs font-semibold whitespace-nowrap"
                                style={{
                                  background: row.isChecksum || row.isSource ? 'var(--card)' : 'var(--primary)',
                                  color: row.isChecksum || row.isSource ? 'var(--fg)' : 'var(--primary-fg)',
                                  border: row.isChecksum || row.isSource ? '1px solid var(--border)' : '1px solid transparent',
                                }}
                              >
                                <Download className="h-3.5 w-3.5" />
                                Download
                              </a>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>

                {/* Bottom Selection Bar */}
                <div
                  className="rounded-b-[var(--radius-card)] border-t px-4 sm:px-5 py-3 flex flex-wrap items-center justify-between gap-3"
                  style={{
                    borderColor: 'var(--border)',
                    background: 'color-mix(in srgb, var(--canvas-alt) 78%, transparent)',
                  }}
                >
                  <div className="flex flex-wrap items-center gap-3 text-xs" style={{ color: 'var(--fg-muted)' }}>
                    <button type="button" onClick={toggleSelectAll} className="font-semibold hover:underline cursor-pointer" style={{ color: 'var(--fg)' }}>
                      {allVisibleSelected ? 'Clear' : `Select all (${visibleRows.length})`}
                    </button>
                    <span className="font-mono-code text-[11px]">
                      {selectedVisibleRows.length} selected{selectedTotalBytes > 0 ? ` · ${formatBytes(selectedTotalBytes)}` : ''}
                    </span>
                    {batchStatus && <span className="text-[11px] font-medium" style={{ color: 'var(--success)' }}>{batchStatus}</span>}
                  </div>
                  <button
                    type="button"
                    disabled={selectedVisibleRows.length === 0}
                    onClick={handleDownloadSelected}
                    className="pressable inline-flex items-center gap-1.5 rounded-lg px-4 py-1.5 text-xs font-semibold cursor-pointer disabled:opacity-45 disabled:cursor-not-allowed"
                    style={{ background: 'var(--primary)', color: 'var(--primary-fg)' }}
                  >
                    <Download className="h-3.5 w-3.5" />
                    Download Selected{selectedVisibleRows.length > 0 ? ` (${selectedVisibleRows.length})` : ''}
                  </button>
                </div>
              </div>

              {/* Compact CLI + SmartScreen Note */}
              <div className="grid grid-cols-1 lg:grid-cols-[1.2fr_0.8fr] gap-4">
                <div className="surface-card p-4 space-y-2.5">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="flex gap-1">
                      {QUICKSTART.map((q) => (
                        <button
                          key={q.id}
                          type="button"
                          onClick={() => setInstallTab(q.id)}
                          className="pressable rounded-lg px-3 py-1 text-xs font-medium cursor-pointer"
                          style={{
                            background: installTab === q.id ? 'color-mix(in srgb, var(--primary) 16%, transparent)' : 'transparent',
                            color: installTab === q.id ? 'var(--fg)' : 'var(--fg-muted)',
                          }}
                        >
                          {q.label}
                        </button>
                      ))}
                    </div>
                    <button
                      type="button"
                      onClick={() => {
                        const found = QUICKSTART.find((q) => q.id === installTab);
                        if (found) void copyText(found.id, found.cmd);
                      }}
                      className="pressable flex items-center gap-1.5 rounded-lg border px-2.5 py-1 text-[11px] cursor-pointer"
                      style={{ borderColor: 'var(--border)', color: 'var(--fg)' }}
                    >
                      {copiedId === installTab ? <Check className="h-3 w-3" style={{ color: 'var(--success)' }} /> : <Copy className="h-3 w-3" />}
                      {copiedId === installTab ? 'Copied' : 'Copy'}
                    </button>
                  </div>
                  <pre className="rounded-lg border p-3.5 text-xs font-mono-code overflow-x-auto leading-relaxed" style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}>
                    {QUICKSTART.find((q) => q.id === installTab)?.cmd}
                  </pre>
                </div>

                <div className="surface-card p-4 space-y-2 flex flex-col justify-center">
                  <div className="flex items-center gap-2 text-xs font-semibold" style={{ color: 'var(--warning)' }}>
                    <ShieldAlert className="h-4 w-4 shrink-0" /> Windows SmartScreen
                  </div>
                  <p className="text-xs leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
                    Open source &amp; unsigned. On first run click <strong>More info → Run anyway</strong>, or verify with <span className="font-mono-code">.sha256</span> above.
                  </p>
                  <div className="text-[11px]" style={{ color: 'var(--fg-subtle)' }}>
                    Needs <a href="https://rclone.org/" target="_blank" rel="noreferrer" className="underline">rclone</a> + <a href="https://winfsp.dev/" target="_blank" rel="noreferrer" className="underline">WinFsp</a> (Windows) or <span className="font-mono-code">pwsh + fuse3</span> (Linux).
                  </div>
                </div>
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        {/* Minimal Single-Row Contact & Feedback Bar */}
        <div className="surface-card px-5 py-3.5 flex flex-wrap items-center justify-between gap-3 text-xs">
          <div className="flex flex-wrap items-center gap-2">
            <a
              href={`mailto:${CONTACT_EMAIL}?subject=${encodeURIComponent('NS Cloud Drive Feedback')}`}
              onClick={() => void analytics.track('external_link', 'engagement', 'contact_email')}
              className="inline-flex items-center gap-1.5 font-semibold hover:underline"
              style={{ color: 'var(--fg)' }}
            >
              <Mail className="h-3.5 w-3.5" style={{ color: 'var(--primary)' }} /> {CONTACT_EMAIL}
            </a>
            <button
              type="button"
              onClick={() => void copyText('email', CONTACT_EMAIL)}
              className="pressable inline-flex items-center gap-1 rounded-md border px-2 py-1 text-[11px] cursor-pointer"
              style={{ borderColor: 'var(--border)', color: 'var(--fg-muted)' }}
              aria-label="Copy email address"
            >
              {copiedId === 'email' ? <Check className="h-3 w-3" style={{ color: 'var(--success)' }} /> : <Copy className="h-3 w-3" />}
            </button>
          </div>
          <div className="flex flex-wrap items-center gap-4" style={{ color: 'var(--fg-muted)' }}>
            <a href="https://github.com/naborajs/CloudDrive/discussions/1" target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 hover:underline">
              <MessageSquare className="h-3.5 w-3.5" style={{ color: 'var(--primary)' }} /> Discussions
            </a>
            <a href="https://github.com/naborajs/CloudDrive/issues/new/choose" target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 hover:underline">
              <Bug className="h-3.5 w-3.5" style={{ color: 'var(--warning)' }} /> Issues
            </a>
            <a href="https://github.com/naborajs/CloudDrive" target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 hover:underline">
              <Star className="h-3.5 w-3.5" style={{ color: 'var(--success)' }} /> Star
            </a>
          </div>
        </div>
      </div>
    </section>
  );
}
