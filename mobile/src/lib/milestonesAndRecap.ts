import type { LoopPose } from '../components/LoopMascot';
import { formatSavingsBytes } from './habitProgress';

export interface MilestoneDef {
  id: string;
  title: string;
  body: string;
  pose: LoopPose;
}

export interface MobileRecapSummary {
  period: 'month' | 'year';
  label: string;
  pose: 'monthly-recap' | 'yearly-recap';
  filesProtected: number;
  bytesProtected: number;
  topDrive: string;
  activeDays: number;
}

export const MOBILE_MILESTONES: MilestoneDef[] = [
  {
    id: 'first_backup',
    title: 'First verified backup!',
    body: 'Loop confirmed your first file is safely backed up.',
    pose: 'thank-you',
  },
  {
    id: 'protected_100mb',
    title: '100 MB protected!',
    body: 'Over 100 MB verified safely off your phone.',
    pose: 'monthly-recap',
  },
  {
    id: 'protected_1gb',
    title: '1 GB protected!',
    body: 'Loop has over 1 GB of your memories safely backed up.',
    pose: 'yearly-recap',
  },
  {
    id: 'protected_10gb',
    title: '10 GB protected!',
    body: 'A full 10 GB safely verified with zero stress.',
    pose: 'yearly-recap',
  },
];

export function formatReliefBackupCopy(params: {
  fileCount: number;
  bytes: number;
  destination: string;
}): string {
  const countWord = params.fileCount === 1 ? 'file' : 'files';
  const sz = params.bytes > 0 ? ` (${formatSavingsBytes(params.bytes)})` : '';
  return `${params.fileCount} ${countWord}${sz} safely backed up to ${params.destination} — view or share anytime.`;
}

export function detectNewMilestones(
  summary: { completedBackupsCount: number; totalProtectedBytes: number },
  seenIds: string[]
): MilestoneDef[] {
  const seen = new Set(seenIds);
  const reached = new Set<string>();
  if (summary.completedBackupsCount >= 1 || summary.totalProtectedBytes > 0) reached.add('first_backup');
  if (summary.totalProtectedBytes >= 100 * 1024 * 1024) reached.add('protected_100mb');
  if (summary.totalProtectedBytes >= 1024 * 1024 * 1024) reached.add('protected_1gb');
  if (summary.totalProtectedBytes >= 10 * 1024 * 1024 * 1024) reached.add('protected_10gb');
  return MOBILE_MILESTONES.filter((m) => reached.has(m.id) && !seen.has(m.id));
}

export function computeMobileRecap(
  history: { status: 'completed' | 'failed'; sizeBytes: number; driveName?: string; provider?: string; backedUpAtUtc?: string }[],
  period: 'month' | 'year',
  referenceIso?: string
): MobileRecapSummary {
  const ref = referenceIso ? new Date(referenceIso) : new Date();
  const yr = ref.getUTCFullYear();
  const mo = String(ref.getUTCMonth() + 1).padStart(2, '0');
  const prefix = period === 'month' ? `${yr}-${mo}` : `${yr}`;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const label = period === 'month' ? `${months[ref.getUTCMonth()]} ${yr}` : `${yr}`;

  let filesProtected = 0;
  let bytesProtected = 0;
  const activeDays = new Set<string>();
  const driveCounts = new Map<string, number>();

  for (const h of history) {
    if (h.status !== 'completed') continue;
    const ts = h.backedUpAtUtc ?? '';
    if (!ts.startsWith(prefix)) continue;
    filesProtected++;
    if (Number.isFinite(h.sizeBytes) && h.sizeBytes > 0) bytesProtected += h.sizeBytes;
    if (ts.length >= 10) activeDays.add(ts.slice(0, 10));
    const dn = h.driveName || h.provider || '';
    if (dn) driveCounts.set(dn, (driveCounts.get(dn) ?? 0) + 1);
  }

  let topDrive = 'None yet';
  let best = 0;
  for (const [k, v] of driveCounts.entries()) {
    if (v > best) {
      best = v;
      topDrive = k;
    }
  }

  return {
    period,
    label,
    pose: period === 'month' ? 'monthly-recap' : 'yearly-recap',
    filesProtected,
    bytesProtected,
    topDrive,
    activeDays: activeDays.size,
  };
}
