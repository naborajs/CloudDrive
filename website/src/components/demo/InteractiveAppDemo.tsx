import { useState, useRef, useMemo, useEffect } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Cloud,
  Settings,
  TrendingUp,
  FileText,
  HelpCircle,
  ArrowLeftRight,
  RefreshCw,
  Folder,
  Upload,
  X,
  Plus,
  MoreVertical,
  CheckCircle2,
  SkipForward,
  AlertTriangle,
  Gamepad2,
  ShieldCheck,
} from 'lucide-react';
import { CLOUD_PROVIDERS, VERIFIED_BENCHMARK } from '../../data/providers';
import { useTheme } from '../../hooks/useTheme';
import { sha256HexFile, formatBytes } from '../../lib/sha256';
import { analytics } from '../../lib/analytics';
import { sound } from '../../lib/sound';
import { LoopGuide, type LoopPose } from '../ui/LoopGuide';

type NavTab = 'disks' | 'options' | 'analytics' | 'logs' | 'help';
type CachePolicy = 'KeepCache' | 'RemoveAfterVerifiedUpload' | 'CustomRetention';

interface DemoAccount {
  id: string;
  providerId: 'gdrive' | 'terabox' | 'vps' | 'proton' | 'mega' | 's3';
  providerLabel: string;
  displayName: string;
  subtitle: string;
  driveLetter: string;
  icon: string;
  color: string;
  mounted: boolean;
  storageText: string;
  usedGB: number;
  totalGB: number;
}

interface TransferRecord {
  id: string;
  fileName: string;
  sizeBytes: number;
  drive: string;
  sha256: string;
  status: 'hashing' | 'uploading' | 'verifying' | 'confirmed' | 'skipped' | 'warning';
  progress: number;
  note: string;
  cacheState: string;
}

interface LogEntry {
  ts: string;
  severity: 'Info' | 'Warn' | 'Security';
  scope: string;
  message: string;
}

const DRIVE_LETTERS = ['G:', 'I:', 'T:', 'V:', 'P:', 'M:', 'S:', 'H:', 'N:'];

const INITIAL_ACCOUNTS: DemoAccount[] = [
  {
    id: 'acc-tb-1',
    providerId: 'terabox',
    providerLabel: 'TeraBox',
    displayName: 'TeraBox Demo Account',
    subtitle: 'TeraBox user ...1570',
    driveLetter: 'T:',
    icon: '/media/logos/terabox.png',
    color: '#22C55E',
    mounted: true,
    storageText: 'Storage: open Analytics to check verified quota',
    usedGB: 10,
    totalGB: 1024,
  },
  {
    id: 'acc-tb-2',
    providerId: 'terabox',
    providerLabel: 'TeraBox',
    displayName: 'TeraBox Workspace',
    subtitle: 'TeraBox user ...2286',
    driveLetter: 'I:',
    icon: '/media/logos/terabox.png',
    color: '#22C55E',
    mounted: true,
    storageText: 'Storage: open Analytics to check verified quota',
    usedGB: 14,
    totalGB: 1024,
  },
  {
    id: 'acc-gd-1',
    providerId: 'gdrive',
    providerLabel: 'Google Drive',
    displayName: 'Google Drive (Personal)',
    subtitle: 'demo.account@gmail.com',
    driveLetter: 'G:',
    icon: '/media/logos/googledrive.png',
    color: '#3B82F6',
    mounted: true,
    storageText: 'Storage: open Analytics to check verified quota',
    usedGB: 20,
    totalGB: 5000,
  },
];

const INITIAL_TRANSFERS: TransferRecord[] = [
  {
    id: 'seed-1',
    fileName: 'DSC_4892_Ceremony_RAW.NEF',
    sizeBytes: 29_779_558,
    drive: 'G:',
    sha256: '4b9c21f8...9f3c',
    status: 'confirmed',
    progress: 100,
    note: 'MD5 Cryptographic Verification Confirmed',
    cacheState: 'Confirmed',
  },
  {
    id: 'seed-2',
    fileName: 'IMG_20261028_4K_Video.mp4',
    sizeBytes: 1_524_713_390,
    drive: 'T:',
    sha256: '8d1f77a4...a8e1',
    status: 'confirmed',
    progress: 100,
    note: 'SHA-1 Remote Chunk Hash Confirmed',
    cacheState: 'Confirmed',
  },
];

const INITIAL_LOGS: LogEntry[] = [
  { ts: '11:50:00.214Z', severity: 'Info', scope: 'reconnect', message: 'Reconnect attempt finished: ExistingProcess on I:' },
  { ts: '11:50:00.284Z', severity: 'Info', scope: 'reconnect', message: 'Reconnect attempt finished: ExistingProcess on G:' },
  { ts: '11:50:01.044Z', severity: 'Security', scope: 'dpapi', message: 'OAuth refresh_token=[REDACTED] loaded (CurrentUser ACL)' },
  { ts: '11:50:02.189Z', severity: 'Info', scope: 'daemon', message: 'Windows background daemon idle: ~5.2 MB working set (UI closed)' },
];

export function InteractiveAppDemo() {
  const { themeId, setThemeId, themes } = useTheme();
  const [nav, setNav] = useState<NavTab>('disks');
  const [accounts, setAccounts] = useState<DemoAccount[]>(INITIAL_ACCOUNTS);
  const [dragIndex, setDragIndex] = useState<number | null>(null);
  const [showAddModal, setShowAddModal] = useState(false);
  const [showTransfersModal, setShowTransfersModal] = useState(false);
  const [transferFilter, setTransferFilter] = useState<'all' | 'active' | 'confirmed'>('all');
  const [transfers, setTransfers] = useState<TransferRecord[]>(INITIAL_TRANSFERS);
  const [toast, setToast] = useState<string | null>(null);

  // Analytics state (strictly on-demand!)
  const [analyticsLoaded, setAnalyticsLoaded] = useState(false);
  const [analyticsBusy, setAnalyticsBusy] = useState(false);

  // Options state
  const [startupLogin, setStartupLogin] = useState(true);
  const [minimizeTray, setMinimizeTray] = useState(true);
  const [autoMount, setAutoMount] = useState(true);
  const [gamingMode, setGamingMode] = useState(false);
  const [cachePolicy, setCachePolicy] = useState<CachePolicy>('RemoveAfterVerifiedUpload');

  // Logs
  const [logSeverity, setLogSeverity] = useState<'All' | 'Info' | 'Warn' | 'Security'>('All');
  const [logs, setLogs] = useState<LogEntry[]>(INITIAL_LOGS);

  // Habit Loop 3-step interactive quest
  const [questDiskAdded, setQuestDiskAdded] = useState(false);
  const [questDupTested, setQuestDupTested] = useState(false);
  const [questLogsViewed, setQuestLogsViewed] = useState(false);
  const questCelebratedRef = useRef(false);
  const questDoneCount = Number(questDiskAdded) + Number(questDupTested) + Number(questLogsViewed);
  const questAllDone = questDoneCount === 3;

  useEffect(() => {
    if (questAllDone && !questCelebratedRef.current) {
      questCelebratedRef.current = true;
      sound.play('success');
      void analytics.track('demo_quest_complete', 'demo', '3_steps');
    }
  }, [questAllDone]);

  const fileInputRef = useRef<HTMLInputElement>(null);
  const uploadTargetRef = useRef<string>('T:');
  const ledgerRef = useRef<Record<string, string>>({});
  const intervalsRef = useRef<Set<number>>(new Set());
  const timeoutsRef = useRef<Set<number>>(new Set());

  useEffect(() => {
    const intervals = intervalsRef.current;
    const timeouts = timeoutsRef.current;
    return () => {
      intervals.forEach((id) => window.clearInterval(id));
      timeouts.forEach((id) => window.clearTimeout(id));
      intervals.clear();
      timeouts.clear();
    };
  }, []);

  useEffect(() => {
    const modalOpen = showAddModal || showTransfersModal;
    window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: modalOpen }));
    return () => {
      if (modalOpen) window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: false }));
    };
  }, [showAddModal, showTransfersModal]);

  useEffect(() => {
    if (!showAddModal && !showTransfersModal) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setShowAddModal(false);
        setShowTransfersModal(false);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [showAddModal, showTransfersModal]);

  const flashToast = (msg: string, sfx: 'success' | 'connect' | 'disconnect' | 'warn' | 'skip' = 'success') => {
    setToast(msg);
    if (sfx === 'connect') sound.play('success', 0.85, 1.08);
    else if (sfx === 'skip') sound.play('success', 1.0, 1.15);
    else if (sfx === 'disconnect') sound.play('modalClose', 0.88, 0.84);
    else if (sfx === 'warn') sound.play('modalClose', 0.95, 0.72);
    else sound.play('success', 0.88);
    const t = window.setTimeout(() => {
      timeoutsRef.current.delete(t);
      setToast((prev) => (prev === msg ? null : prev));
    }, 2600);
    timeoutsRef.current.add(t);
  };

  const pushLog = (severity: LogEntry['severity'], scope: string, message: string) => {
    const ts = new Date().toISOString().split('T')[1];
    setLogs((prev) => [{ ts, severity, scope, message }, ...prev].slice(0, 40));
  };

  const toggleMount = (id: string) => {
    setAccounts((prev) =>
      prev.map((a) => {
        if (a.id !== id) return a;
        const next = !a.mounted;
        pushLog('Info', 'mount', `${a.displayName} (${a.driveLetter}) -> MountRequested=${next}`);
        flashToast(
          next ? `Mounted ${a.displayName} at ${a.driveLetter}` : `Disconnected ${a.displayName}`,
          next ? 'connect' : 'disconnect'
        );
        void analytics.track('demo_drive_toggle', 'demo', a.providerId, { mounted: next });
        return { ...a, mounted: next };
      })
    );
  };

  const changeLetter = (id: string, nextLetter: string) => {
    setAccounts((prev) => prev.map((a) => (a.id === id ? { ...a, driveLetter: nextLetter } : a)));
    flashToast(`Assigned drive letter ${nextLetter}`);
  };

  const removeAccount = (id: string) => {
    const found = accounts.find((a) => a.id === id);
    setAccounts((prev) => prev.filter((a) => a.id !== id));
    if (found) {
      pushLog('Info', 'accounts', `Removed demo account ${found.displayName}`);
      flashToast(`Removed ${found.displayName}`);
    }
  };

  const addAccount = (providerId: DemoAccount['providerId']) => {
    const spec = CLOUD_PROVIDERS.find((p) => p.id === providerId)!;
    const usedLetters = new Set(accounts.map((a) => a.driveLetter));
    const letter = DRIVE_LETTERS.find((l) => !usedLetters.has(l)) ?? spec.defaultDrive;
    const newAcc: DemoAccount = {
      id: `acc-${Date.now()}`,
      providerId: spec.id,
      providerLabel: spec.name,
      displayName: `${spec.name} (${letter})`,
      subtitle: spec.auth.split('(')[0].trim(),
      driveLetter: letter,
      icon: spec.icon,
      color: spec.color,
      mounted: true,
      storageText: 'Storage: open Analytics to check verified quota',
      usedGB: spec.defaultUsedGB,
      totalGB: spec.defaultTotalGB,
    };
    setAccounts((prev) => [...prev, newAcc]);
    setQuestDiskAdded(true);
    setShowAddModal(false);
    pushLog('Info', 'accounts', `Added & mounted ${spec.name} at ${letter}`);
    flashToast(`Connected ${spec.name} as ${letter}`);
    void analytics.track('demo_add_disk', 'demo', spec.id);
  };

  const handleReorder = (fromIdx: number, toIdx: number) => {
    if (fromIdx === toIdx) return;
    setAccounts((prev) => {
      const next = [...prev];
      const [moved] = next.splice(fromIdx, 1);
      next.splice(toIdx, 0, moved);
      return next;
    });
    pushLog('Info', 'ui', 'Saved updated CardDisplayOrder');
  };

  const startTransferSim = async (name: string, sizeBytes: number, shaPromise: Promise<string>, drive: string) => {
    const id = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    const dedupKey = `${drive}|${name}|${sizeBytes}`;
    setShowTransfersModal(true);

    setTransfers((prev) => [
      {
        id,
        fileName: name,
        sizeBytes,
        drive,
        sha256: 'hashing...',
        status: 'hashing',
        progress: 12,
        note: 'Computing local SHA-256 via Web Crypto API...',
        cacheState: 'Pending',
      },
      ...prev,
    ]);

    let digest: string;
    try {
      digest = await shaPromise;
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Unable to hash locally';
      setTransfers((prev) =>
        prev.map((t) =>
          t.id === id ? { ...t, status: 'warning', progress: 100, note: msg, cacheState: 'Error' } : t
        )
      );
      return;
    }

    const shortHash = `${digest.slice(0, 8)}...${digest.slice(-4)}`;

    if (drive === 'T:' && sizeBytes > 4 * 1024 ** 3) {
      setTransfers((prev) =>
        prev.map((t) =>
          t.id === id
            ? {
                ...t,
                sha256: shortHash,
                status: 'warning',
                progress: 100,
                note: 'Blocked: TeraBox free tier enforces a 4.0 GB single-file upload limit.',
                cacheState: 'Limit Warning',
              }
            : t
        )
      );
      pushLog('Warn', 'terabox', `${name} (${formatBytes(sizeBytes)}) exceeds 4.0 GB ceiling`);
      flashToast('Blocked: TeraBox 4.0 GB single-file limit', 'warn');
      return;
    }

    if (ledgerRef.current[dedupKey] === digest) {
      setTransfers((prev) =>
        prev.map((t) =>
          t.id === id
            ? {
                ...t,
                sha256: shortHash,
                status: 'skipped',
                progress: 100,
                note: 'Exact match in cloud-dedup-ledger.json — skipped with 0 B transferred!',
                cacheState: 'Dedup Skipped',
              }
            : t
        )
      );
      pushLog('Info', 'dedup', `Skipped duplicate "${name}" on ${drive} (0 B transferred)`);
      flashToast(`Duplicate skipped — 0 B uploaded`, 'skip');
      return;
    }

    let pct = 20;
    const timer = window.setInterval(() => {
      pct = Math.min(96, pct + (gamingMode ? 12 : 26));
      setTransfers((prev) =>
        prev.map((t) =>
          t.id === id
            ? {
                ...t,
                sha256: shortHash,
                status: pct >= 96 ? 'verifying' : 'uploading',
                progress: pct,
                note: pct >= 96 ? 'All bytes transmitted • Awaiting remote verification...' : gamingMode ? 'Gaming Mode throttling active...' : `Uploading to ${drive}...`,
                cacheState: 'Active',
              }
            : t
        )
      );
      if (pct >= 96) {
        window.clearInterval(timer);
        intervalsRef.current.delete(timer);
        const done = window.setTimeout(() => {
          timeoutsRef.current.delete(done);
          ledgerRef.current[dedupKey] = digest;
          setTransfers((prev) =>
            prev.map((t) =>
              t.id === id
                ? {
                    ...t,
                    status: 'confirmed',
                    progress: 100,
                    note:
                      cachePolicy === 'RemoveAfterVerifiedUpload'
                        ? 'SHA-256 Confirmed • Staged payload cleaned'
                        : 'SHA-256 Confirmed • Retained in local cache',
                    cacheState: 'Confirmed',
                  }
                : t
            )
          );
          pushLog('Info', 'transfer', `Verified ${name} on ${drive} [${shortHash}]`);
        }, 550);
        timeoutsRef.current.add(done);
      }
    }, 240);
    intervalsRef.current.add(timer);
  };

  const triggerPreset = (kind: 'normal' | 'duplicate' | 'huge') => {
    const drive = kind === 'huge' ? 'T:' : (accounts[0]?.driveLetter ?? 'G:');
    if (kind === 'huge') {
      void startTransferSim(
        '4K_Archive_Master.mkv',
        4.6 * 1024 ** 3,
        Promise.resolve('deadbeef0123456789abcdef0123456789abcdef0123456789abcdef01234567'),
        'T:'
      );
      return;
    }
    const name = 'Project_Backup_Snapshot.zip';
    const size = 184 * 1024 * 1024;
    const hash = '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08';
    if (kind === 'duplicate') {
      setQuestDupTested(true);
      ledgerRef.current[`${drive}|${name}|${size}`] = hash;
    }
    void startTransferSim(name, size, Promise.resolve(hash), drive);
  };

  const runAnalytics = () => {
    setAnalyticsBusy(true);
    void analytics.track('demo_analytics_run', 'demo', 'sweep');
    const t = window.setTimeout(() => {
      timeoutsRef.current.delete(t);
      setAnalyticsLoaded(true);
      setAnalyticsBusy(false);
    }, 450);
    timeoutsRef.current.add(t);
  };

  const mountedAccounts = accounts.filter((a) => a.mounted);
  const filteredTransfers = useMemo(
    () =>
      transferFilter === 'all'
        ? transfers
        : transferFilter === 'confirmed'
          ? transfers.filter((t) => t.status === 'confirmed' || t.status === 'skipped')
          : transfers.filter((t) => t.status === 'hashing' || t.status === 'uploading' || t.status === 'verifying'),
    [transfers, transferFilter]
  );

  const filteredLogs = useMemo(
    () => (logSeverity === 'All' ? logs : logs.filter((l) => l.severity === logSeverity)),
    [logs, logSeverity]
  );

  const railItems: { id: NavTab; label: string; icon: typeof Cloud }[] = [
    { id: 'disks', label: 'Disks', icon: Cloud },
    { id: 'options', label: 'Options', icon: Settings },
    { id: 'analytics', label: 'Analytics', icon: TrendingUp },
    { id: 'logs', label: 'Logs', icon: FileText },
  ];

  const loopGuideMap: Record<NavTab, { pose: LoopPose; title: string; tip: string }> = {
    disks: {
      pose: accounts.length > 3 ? 'welcome' : 'upload',
      title: 'Loop • Disks Guide',
      tip: 'Click Add Cloud Disk, drag cards to reorder, or drop any file to test local SHA-256 dedup.',
    },
    options: {
      pose: 'nap',
      title: 'Loop • Quiet Tray Mode',
      tip: 'Close the UI to tray anytime — the Windows background daemon naps at ~4–6 MB RAM.',
    },
    analytics: {
      pose: 'backup',
      title: 'Loop • Verified Storage',
      tip: 'Run a quota sweep to inspect verified cloud space and cache cleanup safety.',
    },
    logs: {
      pose: 'bug-hunt',
      title: 'Loop • Local Audit Log',
      tip: 'Filter Info, Warn, or Security events — every token check and mount stays logged locally.',
    },
    help: {
      pose: 'docs',
      title: 'Loop • Quick Help',
      tip: 'Follow these guides to pair Android, mount clouds on Linux, or open a first issue.',
    },
  };
  const activeLoopGuide = loopGuideMap[nav];

  return (
    <div
      className="relative mx-auto max-w-6xl rounded-lg border overflow-hidden shadow-2xl"
      style={{
        borderColor: 'var(--border)',
        background: 'var(--canvas)',
        boxShadow: '0 24px 60px rgba(15, 23, 42, 0.12)',
      }}
    >
      {/* Native Desktop Window Chrome */}
      <div
        className="flex items-center justify-between gap-3 border-b px-4 py-2.5 text-xs"
        style={{ borderColor: 'var(--border)', background: 'var(--sidebar)' }}
      >
        <div className="flex items-center gap-2.5">
          <img src="/media/logos/clouddrive.png" alt="NS Cloud Drive" className="h-5 w-5 object-contain" />
          <span className="font-semibold tracking-tight">NS Cloud Drive</span>
          <span className="hidden sm:inline text-[11px]" style={{ color: 'var(--fg-subtle)' }}>
            Interactive Replica • Try adding, reordering &amp; transferring
          </span>
        </div>
        <div className="flex items-center gap-2 text-[11px] font-mono-code" style={{ color: 'var(--fg-subtle)' }}>
          <span className="hidden md:inline">100% browser simulation</span>
          <span className="h-2.5 w-2.5 rounded-full inline-block" style={{ background: 'var(--success)' }} />
        </div>
      </div>

      {/* Real Desktop App Body: Compact 84px Icon Rail + Main Canvas */}
      <div className="grid grid-cols-1 md:grid-cols-[84px_1fr] min-h-[540px]">
        {/* Left Navigation Rail (Matches 01_disks_dashboard.png 1:1) */}
        <aside
          className="flex md:flex-col items-center justify-between gap-1 overflow-x-auto border-b md:border-b-0 md:border-r p-2"
          style={{ borderColor: 'var(--border)', background: 'var(--sidebar)' }}
        >
          <div className="flex md:flex-col gap-1 w-auto md:w-full">
            {railItems.map((item) => {
              const Icon = item.icon;
              const active = nav === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => {
                    setNav(item.id);
                    if (item.id === 'logs') setQuestLogsViewed(true);
                    void analytics.track('demo_tab', 'demo', item.id);
                  }}
                  className="pressable flex flex-col items-center justify-center gap-1 rounded-xl px-3 py-2.5 text-[11px] font-medium cursor-pointer whitespace-nowrap"
                  style={{
                    background: active ? 'var(--accent-surface)' : 'transparent',
                    color: active ? 'var(--fg)' : 'var(--fg-muted)',
                  }}
                >
                  <Icon className="h-4 w-4" />
                  <span>{item.label}</span>
                </button>
              );
            })}
          </div>

          <button
            type="button"
            onClick={() => setNav('help')}
            className="hidden md:flex flex-col items-center justify-center gap-1 rounded-xl px-3 py-2.5 text-[11px] font-medium w-full cursor-pointer"
            style={{
              background: nav === 'help' ? 'var(--accent-surface)' : 'transparent',
              color: nav === 'help' ? 'var(--fg)' : 'var(--fg-muted)',
            }}
          >
            <HelpCircle className="h-4 w-4" />
            <span>Help</span>
          </button>
        </aside>

        {/* Main Workspace Panel */}
        <div className="relative p-4 sm:p-6 overflow-x-hidden space-y-4" style={{ background: 'var(--canvas)' }}>
          <LoopGuide
            pose={questAllDone ? 'thank-you' : activeLoopGuide.pose}
            title={
              questAllDone
                ? 'Loop • Demo complete (3/3)!'
                : activeLoopGuide.title
            }
            tip={
              questAllDone
                ? 'You tried mounting, 0 B SHA-256 dedup, and local audit logs — ready to download the real app?'
                : activeLoopGuide.tip
            }
            href={questAllDone ? '#downloads' : undefined}
            hrefLabel={questAllDone ? 'Download now →' : undefined}
            compact
            className="w-full"
          />

          {/* 3-Step Interactive Habit Loop Quest */}
          <div className="flex flex-wrap items-center gap-2 text-[11px]">
            {[
              { done: questDiskAdded, label: '1. Add a disk', onClick: () => { setNav('disks'); setShowAddModal(true); } },
              { done: questDupTested, label: '2. Test duplicate skip (0 B)', onClick: () => { setNav('disks'); triggerPreset('duplicate'); } },
              { done: questLogsViewed, label: '3. Inspect Logs', onClick: () => { setNav('logs'); setQuestLogsViewed(true); } },
            ].map((q) => (
              <button
                key={q.label}
                type="button"
                onClick={q.onClick}
                className="pressable inline-flex items-center gap-1.5 rounded-lg border px-2.5 py-1 font-medium cursor-pointer"
                style={{
                  borderColor: q.done ? 'var(--success)' : 'var(--border)',
                  background: q.done ? 'color-mix(in srgb, var(--success) 12%, var(--card))' : 'var(--card)',
                  color: q.done ? 'var(--success)' : 'var(--fg-muted)',
                }}
              >
                <CheckCircle2 className="h-3 w-3 shrink-0" />
                <span>{q.label}</span>
              </button>
            ))}
            <span className="ml-auto font-mono-code text-[10.5px]" style={{ color: 'var(--fg-subtle)' }}>
              {questDoneCount}/3
            </span>
          </div>
          <input
            ref={fileInputRef}
            type="file"
            className="hidden"
            onChange={(e) => {
              const f = e.target.files?.[0];
              if (f) void startTransferSim(f.name, f.size, sha256HexFile(f), uploadTargetRef.current);
              e.target.value = '';
            }}
          />

          <AnimatePresence mode="wait">
            {/* DISKS VIEW — 1:1 with 01_disks_dashboard.png */}
            {nav === 'disks' && (
              <motion.div
                key="disks"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                transition={{ duration: 0.22 }}
                className="space-y-4"
              >
                {/* Top Action Bar */}
                <div className="flex flex-wrap items-center justify-between gap-2.5">
                  <div className="flex flex-wrap items-center gap-2">
                    <button
                      type="button"
                      onClick={() => setShowAddModal(true)}
                      className="pressable inline-flex items-center gap-1.5 rounded-xl px-4 py-2 text-xs font-semibold shadow-sm cursor-pointer"
                      style={{ background: '#16A34A', color: '#FFFFFF' }}
                    >
                      <Plus className="h-3.5 w-3.5" /> Add Cloud Disk
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        uploadTargetRef.current = accounts[0]?.driveLetter ?? 'G:';
                        fileInputRef.current?.click();
                      }}
                      className="pressable inline-flex items-center gap-1.5 rounded-xl border px-4 py-2 text-xs font-semibold cursor-pointer"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
                    >
                      <ArrowLeftRight className="h-3.5 w-3.5" /> Transfer Files
                    </button>
                  </div>

                  <div className="flex items-center gap-2">
                    <button
                      type="button"
                      onClick={() => setShowTransfersModal(true)}
                      className="pressable inline-flex items-center gap-1.5 rounded-xl border px-3.5 py-2 text-xs font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
                    >
                      <ArrowLeftRight className="h-3.5 w-3.5" /> Transfers
                    </button>
                    <button
                      type="button"
                      onClick={() => flashToast('Refreshed mounted virtual drives')}
                      className="pressable inline-flex items-center gap-1.5 rounded-xl border px-3.5 py-2 text-xs font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
                    >
                      Refresh
                    </button>
                  </div>
                </div>

                {/* Connected Status Banner */}
                <div
                  className="flex flex-wrap items-center justify-between gap-3 rounded-xl border px-4 py-3"
                  style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
                >
                  <div className="flex items-center gap-3">
                    <span
                      aria-hidden="true"
                      className={`status-lamp ${mountedAccounts.length > 0 ? 'lamp-live lamp-pulse' : 'lamp-warn'}`}
                      style={{ width: 9, height: 9 }}
                    />
                    <div>
                      <div className="text-xs font-semibold">
                        {mountedAccounts.length === accounts.length && accounts.length > 0
                          ? `All ${mountedAccounts.length} drives connected`
                          : `${mountedAccounts.length} of ${accounts.length} drives connected`}
                      </div>
                      <div className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                        All virtual cloud drives are active in Windows File Explorer.
                      </div>
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {mountedAccounts.map((a) => (
                      <span
                        key={a.id}
                        className="rounded-md border px-2 py-0.5 text-[11px] font-mono-code font-semibold"
                        style={{
                          borderColor: 'color-mix(in srgb, var(--success) 45%, transparent)',
                          color: 'var(--success)',
                        }}
                      >
                        {a.driveLetter}
                      </span>
                    ))}
                  </div>
                </div>

                {/* Section Label + Interactive Quick Demo Presets */}
                <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                  <span className="text-[11px] font-semibold uppercase tracking-wider" style={{ color: 'var(--fg-subtle)' }}>
                    Cloud Drives ({accounts.length})
                  </span>
                  <div className="flex flex-wrap gap-1.5 text-[10px]">
                    <button
                      type="button"
                      onClick={() => triggerPreset('normal')}
                      className="pressable rounded-lg border px-2.5 py-0.5 font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', color: 'var(--fg-muted)' }}
                    >
                      Try 184 MB Upload
                    </button>
                    <button
                      type="button"
                      onClick={() => triggerPreset('duplicate')}
                      className="pressable rounded-lg border px-2.5 py-0.5 font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', color: 'var(--success)' }}
                    >
                      Test Dedup Skip
                    </button>
                    <button
                      type="button"
                      onClick={() => triggerPreset('huge')}
                      className="pressable rounded-lg border px-2.5 py-0.5 font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', color: 'var(--warning)' }}
                    >
                      Test 4 GB Limit
                    </button>
                  </div>
                </div>

                {/* Stacked Horizontal Drive Cards (Exact Real Desktop Layout) */}
                <div className="space-y-2.5">
                  {accounts.map((acc, idx) => (
                    <motion.div
                      key={acc.id}
                      layout
                      draggable
                      onDragStart={() => setDragIndex(idx)}
                      onDragOver={(e) => e.preventDefault()}
                      onDrop={() => {
                        if (dragIndex !== null) handleReorder(dragIndex, idx);
                        setDragIndex(null);
                      }}
                      transition={{ type: 'spring', bounce: 0, duration: 0.35 }}
                      className="rounded-xl border p-3.5 sm:p-4 flex flex-col sm:flex-row sm:items-center gap-3.5 transition"
                      style={{
                        borderColor: dragIndex === idx ? 'var(--primary)' : 'var(--border)',
                        background: 'var(--card)',
                      }}
                    >
                      {/* Drag Handle + Disk Icon with Provider Badge */}
                      <div className="flex items-center gap-2.5 shrink-0">
                        <span className="cursor-grab opacity-45 hover:opacity-90" title="Drag to reorder">
                          <MoreVertical className="h-4 w-4" />
                        </span>
                        <div className="relative h-12 w-12 shrink-0 flex items-center justify-center">
                          <img src="/media/logos/harddrive.png" alt="Drive" className="h-10 w-10 object-contain" />
                          <img
                            src={acc.icon}
                            alt={acc.providerLabel}
                            className="absolute -bottom-0.5 -right-0.5 h-5 w-5 rounded-full border object-contain p-0.5"
                            style={{ background: '#FFFFFF', borderColor: 'var(--border)' }}
                          />
                        </div>
                      </div>

                      {/* Account Metadata + Inline Controls Row */}
                      <div className="flex-1 min-w-0 space-y-2">
                        <div>
                          <div className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                            {acc.providerLabel}
                          </div>
                          <div className="text-sm font-bold leading-snug truncate">{acc.displayName}</div>
                          <div className="text-[11px] truncate" style={{ color: 'var(--fg-subtle)' }}>
                            {acc.subtitle}
                          </div>
                          <div className="text-[11px] mt-0.5" style={{ color: 'var(--fg-muted)' }}>
                            {acc.storageText}
                          </div>
                        </div>

                        <div className="flex flex-wrap items-center gap-1.5">
                          <button
                            type="button"
                            data-sfx="silent"
                            onClick={() => toggleMount(acc.id)}
                            className="pressable rounded-lg px-3.5 py-1.5 text-xs font-semibold cursor-pointer"
                            style={{
                              background: acc.mounted ? '#DC2626' : '#16A34A',
                              color: '#FFFFFF',
                            }}
                          >
                            {acc.mounted ? 'Disconnect' : 'Connect'}
                          </button>
                          <span className="text-[11px] px-1" style={{ color: 'var(--fg-muted)' }}>in</span>
                          <select
                            value={acc.driveLetter}
                            onChange={(e) => changeLetter(acc.id, e.target.value)}
                            className="rounded-lg border px-2 py-1 text-xs font-mono-code"
                            style={{ borderColor: 'var(--border)', background: 'var(--input)', color: 'var(--fg)' }}
                            aria-label={`Drive letter for ${acc.displayName}`}
                          >
                            {DRIVE_LETTERS.map((l) => (
                              <option key={l} value={l}>{l}</option>
                            ))}
                          </select>
                          <button
                            type="button"
                            onClick={() => flashToast(`Opened ${acc.driveLetter}\\ in File Explorer`)}
                            className="pressable rounded-lg border p-1.5 cursor-pointer"
                            style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg)' }}
                            title="Open in Explorer"
                          >
                            <Folder className="h-3.5 w-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => setNav('options')}
                            className="pressable rounded-lg border p-1.5 cursor-pointer"
                            style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg)' }}
                            title="Drive options"
                          >
                            <Settings className="h-3.5 w-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              uploadTargetRef.current = acc.driveLetter;
                              fileInputRef.current?.click();
                            }}
                            className="pressable rounded-lg border p-1.5 cursor-pointer"
                            style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg)' }}
                            title="Upload file to this drive"
                          >
                            <Upload className="h-3.5 w-3.5" />
                          </button>
                          <button
                            type="button"
                            onClick={() => removeAccount(acc.id)}
                            className="pressable rounded-lg border p-1.5 cursor-pointer"
                            style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)', color: 'var(--fg-muted)' }}
                            title="Remove account"
                          >
                            <X className="h-3.5 w-3.5" />
                          </button>
                        </div>
                      </div>

                      {/* Right Status Indicator */}
                      <div className="sm:text-right shrink-0 text-xs font-semibold flex items-center gap-2">
                        <span
                          aria-hidden="true"
                          className={`status-lamp ${acc.mounted ? 'lamp-live lamp-pulse' : 'lamp-off'}`}
                        />
                        <span style={{ color: acc.mounted ? 'var(--success)' : 'var(--fg-subtle)' }}>
                          {acc.mounted ? `Mounted (${acc.driveLetter})` : 'Disconnected'}
                        </span>
                      </div>
                    </motion.div>
                  ))}
                </div>
              </motion.div>
            )}

            {/* OPTIONS VIEW — 1:1 with 02_options_themes.png */}
            {nav === 'options' && (
              <motion.div
                key="options"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                transition={{ duration: 0.22 }}
                className="space-y-4"
              >
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="text-lg font-bold">Options</h3>
                    <p className="text-xs" style={{ color: 'var(--fg-muted)' }}>
                      Configure application preferences, themes, and cache behavior
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setNav('disks')}
                    className="pressable rounded-xl border px-3 py-1.5 text-xs font-medium cursor-pointer"
                    style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
                  >
                    &lt; Back to Disks
                  </button>
                </div>

                <div className="rounded-xl border p-4 space-y-2.5 text-xs" style={{ borderColor: 'var(--border)', background: 'var(--card)' }}>
                  <div className="font-semibold text-sm">General</div>
                  {[
                    { label: 'Run NS Cloud Drive at Windows login', checked: startupLogin, toggle: () => setStartupLogin((v) => !v) },
                    { label: 'Minimize to system tray on close (~4–6 MB idle)', checked: minimizeTray, toggle: () => setMinimizeTray((v) => !v) },
                    { label: 'Automatically mount cloud drives on startup', checked: autoMount, toggle: () => setAutoMount((v) => !v) },
                    { label: 'Gaming Mode adaptive upload throttle', checked: gamingMode, toggle: () => setGamingMode((v) => !v) },
                  ].map((item) => (
                    <label key={item.label} className="flex items-center gap-2.5 cursor-pointer">
                      <input type="checkbox" checked={item.checked} onChange={item.toggle} className="accent-blue-600" />
                      <span>{item.label}</span>
                    </label>
                  ))}
                </div>

                <div className="rounded-xl border p-4 space-y-3" style={{ borderColor: 'var(--border)', background: 'var(--card)' }}>
                  <div>
                    <div className="font-semibold text-sm">Appearance &amp; Themes</div>
                    <p className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                      Switching a theme here updates the entire website in real time.
                    </p>
                  </div>
                  <div className="grid grid-cols-2 sm:grid-cols-3 gap-2">
                    {themes.map((t) => {
                      const active = t.id === themeId;
                      return (
                        <button
                          key={t.id}
                          type="button"
                          onClick={() => setThemeId(t.id)}
                          className="pressable flex items-center gap-2 rounded-xl border px-3 py-2 text-xs cursor-pointer text-left"
                          style={{
                            borderColor: active ? 'var(--primary)' : 'var(--border)',
                            background: active ? 'var(--accent-surface)' : 'var(--canvas-alt)',
                          }}
                        >
                          <span
                            className="h-3.5 w-3.5 rounded-full border shrink-0"
                            style={{ background: t.colors.primary, borderColor: t.colors.border }}
                          />
                          <span className="truncate font-medium">{t.displayName}</span>
                        </button>
                      );
                    })}
                  </div>
                </div>

                <div className="rounded-xl border p-4 space-y-2 text-xs" style={{ borderColor: 'var(--border)', background: 'var(--card)' }}>
                  <div className="font-semibold text-sm">Cache Management</div>
                  <div className="font-mono-code text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                    Cache Folder: D:\CloudCache • Quota: 10 GB
                  </div>
                  {(
                    [
                      { id: 'KeepCache', label: 'Keep in cache (5m <1GB, 20m 1–3GB, 45m >3GB)' },
                      { id: 'RemoveAfterVerifiedUpload', label: 'Remove immediately after verified SHA-256 upload' },
                      { id: 'CustomRetention', label: 'Custom retention window (60 min)' },
                    ] as const
                  ).map((p) => (
                    <label key={p.id} className="flex items-center gap-2.5 cursor-pointer">
                      <input type="radio" name="policy" checked={cachePolicy === p.id} onChange={() => setCachePolicy(p.id)} className="accent-blue-600" />
                      <span>{p.label}</span>
                    </label>
                  ))}
                </div>
              </motion.div>
            )}

            {/* ANALYTICS VIEW — 1:1 with 03_analytics_dashboard.png */}
            {nav === 'analytics' && (
              <motion.div
                key="analytics"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                transition={{ duration: 0.22 }}
                className="space-y-4"
              >
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="text-lg font-bold">Analytics</h3>
                    <p className="text-xs" style={{ color: 'var(--fg-muted)' }}>
                      On-demand diagnostic dashboard. Zero background polling when idle.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setNav('disks')}
                    className="pressable rounded-xl border px-3 py-1.5 text-xs font-medium cursor-pointer"
                    style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
                  >
                    &lt; Back to Disks
                  </button>
                </div>

                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={runAnalytics}
                    disabled={analyticsBusy}
                    className="pressable inline-flex items-center gap-1.5 rounded-xl px-4 py-2 text-xs font-semibold cursor-pointer"
                    style={{ background: '#16A34A', color: '#FFFFFF' }}
                  >
                    <RefreshCw className={`h-3.5 w-3.5 ${analyticsBusy ? 'animate-spin' : ''}`} />
                    Get Analytics
                  </button>
                  <button
                    type="button"
                    onClick={runAnalytics}
                    className="pressable rounded-xl border px-3.5 py-2 text-xs font-medium cursor-pointer"
                    style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
                  >
                    Refresh Analytics
                  </button>
                </div>

                {!analyticsLoaded ? (
                  <div
                    className="rounded-xl border border-dashed p-10 text-center text-xs"
                    style={{ borderColor: 'var(--border)', color: 'var(--fg-muted)' }}
                  >
                    Status: <strong>Ready (idle — 0.0% polling)</strong>. Click <strong>Get Analytics</strong> to gather live metrics.
                  </div>
                ) : (
                  <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
                    {[
                      { label: 'Drive Mounts', value: `${mountedAccounts.length} / ${accounts.length}`, badge: 'Healthy', color: 'var(--success)' },
                      { label: 'Windows Idle RAM', value: '~4–6 MB', badge: 'UI Closed', color: 'var(--primary)' },
                      { label: 'SSD Local Cache', value: '0 GB / 10 GB', badge: 'Normal', color: 'var(--info)' },
                      { label: 'Network Latency', value: gamingMode ? '112 ms' : '24 ms', badge: gamingMode ? 'Throttled' : 'Optimal', color: gamingMode ? 'var(--warning)' : 'var(--success)' },
                    ].map((k) => (
                      <div key={k.label} className="rounded-xl border p-4 space-y-1" style={{ borderColor: 'var(--border)', background: 'var(--card)' }}>
                        <div className="flex items-center justify-between text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                          <span>{k.label}</span>
                          <span style={{ color: k.color }} className="font-semibold">{k.badge}</span>
                        </div>
                        <div className="text-xl font-bold font-mono-code">{k.value}</div>
                      </div>
                    ))}
                  </div>
                )}

                <div className="rounded-xl border p-4 space-y-2" style={{ borderColor: 'var(--border)', background: 'var(--card)' }}>
                  <div className="text-xs font-bold">Cloud accounts and mounts</div>
                  {accounts.map((a, i) => (
                    <div key={a.id} className="flex flex-wrap items-center justify-between gap-2 text-xs font-mono-code py-1 border-b last:border-b-0" style={{ borderColor: 'var(--border)' }}>
                      <span>
                        <strong style={{ color: 'var(--primary)' }}>{a.driveLetter}</strong> {a.displayName} • WinFsp NTFS
                      </span>
                      <span style={{ color: a.mounted ? 'var(--success)' : 'var(--fg-subtle)' }}>
                        {a.mounted ? `Healthy (${(VERIFIED_BENCHMARK.latenciesMs[i]?.ms ?? 1.8).toFixed(1)} ms)` : 'Disconnected'}
                      </span>
                    </div>
                  ))}
                </div>
              </motion.div>
            )}

            {/* LOGS VIEW — 1:1 with 04_logs_diagnostics.png */}
            {nav === 'logs' && (
              <motion.div
                key="logs"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                transition={{ duration: 0.22 }}
                className="space-y-4"
              >
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <h3 className="text-lg font-bold">Logs</h3>
                    <p className="text-xs" style={{ color: 'var(--fg-muted)' }}>
                      Bounded record of mount, restore, and reconnect events stored locally.
                    </p>
                  </div>
                  <div className="flex items-center gap-2">
                    <select
                      value={logSeverity}
                      onChange={(e) => setLogSeverity(e.target.value as typeof logSeverity)}
                      className="rounded-lg border px-2.5 py-1.5 text-xs"
                      style={{ borderColor: 'var(--border)', background: 'var(--input)', color: 'var(--fg)' }}
                    >
                      <option value="All">All severities</option>
                      <option value="Info">Info</option>
                      <option value="Warn">Warn</option>
                      <option value="Security">Security</option>
                    </select>
                    <button
                      type="button"
                      onClick={() => pushLog('Security', 'redactor', 'Blocked leak: Bearer [REDACTED] | cookie=[REDACTED]')}
                      className="pressable rounded-lg border px-3 py-1.5 text-xs font-medium cursor-pointer"
                      style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--success)' }}
                    >
                      + Test Redaction
                    </button>
                  </div>
                </div>

                <div
                  className="rounded-xl border p-3.5 font-mono-code text-[11px] leading-relaxed space-y-1.5 max-h-72 overflow-y-auto"
                  style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}
                >
                  {filteredLogs.map((l, i) => (
                    <div key={i} className="flex flex-wrap gap-x-2">
                      <span style={{ color: 'var(--fg-subtle)' }}>{l.ts}</span>
                      <span style={{ color: l.severity === 'Warn' ? 'var(--warning)' : l.severity === 'Security' ? 'var(--success)' : 'var(--info)' }} className="font-semibold">
                        {l.severity}
                      </span>
                      <span style={{ color: 'var(--primary)' }}>{l.scope}</span>
                      <span>{l.message}</span>
                    </div>
                  ))}
                </div>
              </motion.div>
            )}

            {/* HELP VIEW */}
            {nav === 'help' && (
              <motion.div
                key="help"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -6 }}
                className="space-y-3 text-xs"
              >
                <h3 className="text-lg font-bold">Help &amp; Shortcuts</h3>
                <div className="rounded-xl border p-4 space-y-2" style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg-muted)' }}>
                  <p>• Click <strong>+ Add Cloud Disk</strong> on the Disks tab to add Google Drive, TeraBox, VPS, Proton, MEGA, or S3.</p>
                  <p>• Drag the <strong>⋮</strong> handle on any drive card to reorder — just like the real app.</p>
                  <p>• Click <strong>Upload / Transfer Files</strong> to drop any real file and watch local Web Crypto SHA-256 hashing &amp; deduplication.</p>
                  <p>• Switch themes inside <strong>Options</strong> to preview all 9 synced themes live across the entire website.</p>
                </div>
              </motion.div>
            )}
          </AnimatePresence>

          {/* Subtle Toast */}
          <AnimatePresence>
            {toast && (
              <motion.div
                initial={{ opacity: 0, y: 12 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: 12 }}
                className="fixed bottom-5 right-5 sm:absolute sm:bottom-4 sm:right-4 z-40 rounded-xl border px-3.5 py-2 text-xs font-medium shadow-lg flex items-center gap-2"
                style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
              >
                <ShieldCheck className="h-3.5 w-3.5" style={{ color: 'var(--success)' }} />
                {toast}
              </motion.div>
            )}
          </AnimatePresence>
        </div>
      </div>

      {/* Add Cloud Disk Modal */}
      <AnimatePresence>
        {showAddModal && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onClick={() => setShowAddModal(false)}
            className="fixed inset-0 z-[90] flex items-center justify-center bg-black/45 backdrop-blur-sm p-4"
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-label="Add Cloud Disk"
              initial={{ scale: 0.94, opacity: 0, y: 12 }}
              animate={{ scale: 1, opacity: 1, y: 0 }}
              exit={{ scale: 0.96, opacity: 0, y: 8 }}
              transition={{ type: 'spring', bounce: 0.15, duration: 0.35 }}
              onClick={(e) => e.stopPropagation()}
              className="w-full max-w-lg rounded-lg border p-5 shadow-2xl space-y-4"
              style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
            >
              <div className="flex items-center justify-between">
                <div>
                  <h4 className="text-base font-bold">Add Cloud Disk</h4>
                  <p className="text-xs" style={{ color: 'var(--fg-muted)' }}>Choose a provider to mount as a local drive letter.</p>
                </div>
                <button
                  type="button"
                  onClick={() => setShowAddModal(false)}
                  aria-label="Close Add Cloud Disk modal"
                  className="rounded-lg p-1.5 cursor-pointer hover:opacity-80"
                >
                  <X className="h-4 w-4" />
                </button>
              </div>
              <div className="grid grid-cols-2 gap-2.5">
                {CLOUD_PROVIDERS.map((p) => (
                  <button
                    key={p.id}
                    type="button"
                    onClick={() => addAccount(p.id)}
                    className="pressable flex items-center gap-3 rounded-xl border p-3 text-left cursor-pointer"
                    style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}
                  >
                    <img src={p.icon} alt={p.name} className="h-8 w-8 rounded-lg object-contain shrink-0" />
                    <div className="min-w-0">
                      <div className="text-xs font-semibold truncate">{p.name}</div>
                      <div className="text-[10px] font-mono-code" style={{ color: 'var(--fg-subtle)' }}>
                        Default {p.defaultDrive}
                      </div>
                    </div>
                  </button>
                ))}
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>

      {/* Transfer Center Modal — 1:1 with 05_transfer_center.png */}
      <AnimatePresence>
        {showTransfersModal && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onClick={() => setShowTransfersModal(false)}
            className="fixed inset-0 z-[90] flex items-center justify-center bg-black/45 backdrop-blur-sm p-4"
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-label="Transfer Center and History"
              initial={{ scale: 0.94, opacity: 0, y: 12 }}
              animate={{ scale: 1, opacity: 1, y: 0 }}
              exit={{ scale: 0.96, opacity: 0, y: 8 }}
              transition={{ type: 'spring', bounce: 0.15, duration: 0.35 }}
              onClick={(e) => e.stopPropagation()}
              data-lenis-prevent
              className="w-full max-w-2xl rounded-lg border p-5 shadow-2xl space-y-4 max-h-[85vh] overflow-y-auto overscroll-contain"
              style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
            >
              <div className="flex items-start justify-between gap-3">
                <div>
                  <h4 className="text-base font-bold">Transfer Center &amp; History</h4>
                  <p className="text-xs" style={{ color: 'var(--fg-muted)' }}>
                    Durable transfer queue, live upload stream, and cryptographic confirmation.
                  </p>
                </div>
                <button
                  type="button"
                  onClick={() => setShowTransfersModal(false)}
                  aria-label="Close Transfer Center modal"
                  className="rounded-lg p-1.5 cursor-pointer"
                >
                  <X className="h-4 w-4" />
                </button>
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex gap-1.5">
                  {(['all', 'active', 'confirmed'] as const).map((f) => (
                    <button
                      key={f}
                      type="button"
                      onClick={() => setTransferFilter(f)}
                      className="pressable rounded-lg border px-3 py-1 text-xs font-semibold capitalize cursor-pointer"
                      style={{
                        borderColor: transferFilter === f ? '#16A34A' : 'var(--border)',
                        background: transferFilter === f ? '#16A34A' : 'var(--canvas-alt)',
                        color: transferFilter === f ? '#FFFFFF' : 'var(--fg)',
                      }}
                    >
                      {f === 'all' ? 'All Transfers' : f}
                    </button>
                  ))}
                </div>
                {gamingMode && (
                  <span className="inline-flex items-center gap-1 text-[11px] font-mono-code" style={{ color: 'var(--warning)' }}>
                    <Gamepad2 className="h-3.5 w-3.5" /> Gaming throttle on
                  </span>
                )}
              </div>

              <div className="space-y-2.5">
                {filteredTransfers.map((t) => (
                  <div key={t.id} className="rounded-xl border p-3.5 space-y-1.5" style={{ borderColor: 'var(--border)', background: 'var(--canvas-alt)' }}>
                    <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
                      <span className="font-semibold truncate flex items-center gap-1.5">
                        {t.status === 'confirmed' && <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600" />}
                        {t.status === 'skipped' && <SkipForward className="h-3.5 w-3.5 text-blue-600" />}
                        {t.status === 'warning' && <AlertTriangle className="h-3.5 w-3.5 text-amber-500" />}
                        {t.fileName}
                      </span>
                      <span className="font-mono-code text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                        {formatBytes(t.sizeBytes)} • <strong>{t.cacheState}</strong>
                      </span>
                    </div>
                    <div className="text-[11px]" style={{ color: 'var(--fg-muted)' }}>
                      {t.note} ({t.drive}) • <span className="font-mono-code">sha256: {t.sha256}</span>
                    </div>
                    <div className="h-1.5 rounded-lg overflow-hidden" style={{ background: 'var(--border)' }}>
                      <div
                        className="h-full transition-all duration-300"
                        style={{
                          width: `${t.progress}%`,
                          background: t.status === 'warning' ? 'var(--warning)' : t.status === 'skipped' ? 'var(--info)' : 'var(--success)',
                        }}
                      />
                    </div>
                  </div>
                ))}
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
