export type TransferDirection = 'upload' | 'download';

export type TransferStatus =
  | 'queued'
  | 'running'
  | 'paused'
  | 'completed'
  | 'failed'
  | 'cancelled';

export interface TransferJob {
  id: string;
  direction: TransferDirection;
  sourceKind: 'pc' | 'standalone';
  fileName: string;
  totalBytes: number;
  bytesTransferred: number;
  speedBps: number;
  status: TransferStatus;
  error?: string;
  createdAtMs: number;
  updatedAtMs: number;
  // Remote PC / Drive parameters
  deviceId?: string;
  deviceName?: string;
  endpoint?: string;
  driveId?: string;
  remotePath?: string;
  // Standalone download parameters
  standaloneAccountId?: string;
  standaloneProviderId?: string;
  downloadUrl?: string;
  // Local paths & resume handles
  localUri?: string;
  destUri?: string;
  partUri?: string;
  uploadId?: string;
  downloadResumeData?: string;
  verifiedSha256?: string;
}

export const UPLOAD_CHUNK_BYTES = 1024 * 1024; // 1 MiB constant RAM buffer (safe for 100 GB+ files)
export const STREAMING_HASH_THRESHOLD_BYTES = 20 * 1024 * 1024; // >20 MiB hashes server-side on complete

export function safeCacheFileName(name: string): string {
  return String(name || 'file.bin').replace(/[^A-Za-z0-9._-]/g, '_') || 'file.bin';
}

export function computeTransferProgressPct(job: Pick<TransferJob, 'bytesTransferred' | 'totalBytes' | 'status'>): number {
  if (job.status === 'completed') return 100;
  if (job.totalBytes <= 0) return 0;
  return Math.max(0, Math.min(100, Math.round((job.bytesTransferred / job.totalBytes) * 100)));
}

export function formatTransferBytes(bytes: number): string {
  const b = Math.max(0, Number(bytes) || 0);
  if (b < 1024) return `${Math.round(b)} B`;
  if (b < 1024 ** 2) return `${(b / 1024).toFixed(1)} KB`;
  if (b < 1024 ** 3) return `${(b / 1024 ** 2).toFixed(1)} MB`;
  if (b < 1024 ** 4) return `${(b / 1024 ** 3).toFixed(2)} GB`;
  return `${(b / 1024 ** 4).toFixed(2)} TB`;
}

export function formatTransferSpeed(bps: number): string {
  if (!Number.isFinite(bps) || bps <= 0) return '';
  return `${formatTransferBytes(bps)}/s`;
}

export function pruneStaleFinishedJobs(jobs: TransferJob[], maxKeepFinished = 6): TransferJob[] {
  const active = jobs.filter((j) => j.status === 'running' || j.status === 'queued' || j.status === 'paused' || j.status === 'failed');
  const done = jobs
    .filter((j) => j.status === 'completed')
    .sort((a, b) => b.updatedAtMs - a.updatedAtMs)
    .slice(0, maxKeepFinished);
  return [...active, ...done].sort((a, b) => b.createdAtMs - a.createdAtMs);
}

export function isJobResumable(job: TransferJob): boolean {
  return job.status === 'paused' || job.status === 'failed';
}

export function summarizeActiveNotification(jobs: TransferJob[]): { title: string; body: string; progress: number } | null {
  const running = jobs.filter((j) => j.status === 'running');
  if (running.length === 0) return null;
  const primary = running[0];
  const pct = computeTransferProgressPct(primary);
  const verb = primary.direction === 'upload' ? 'Uploading' : 'Downloading';
  const spd = formatTransferSpeed(primary.speedBps);
  const sizePart =
    primary.totalBytes > 0
      ? `${formatTransferBytes(primary.bytesTransferred)} / ${formatTransferBytes(primary.totalBytes)}`
      : formatTransferBytes(primary.bytesTransferred);
  const extra = running.length > 1 ? ` (+${running.length - 1} more)` : '';
  return {
    title: `${verb} ${primary.fileName}${extra}`,
    body: [ `${pct}%`, sizePart, spd ].filter(Boolean).join(' · '),
    progress: pct,
  };
}
