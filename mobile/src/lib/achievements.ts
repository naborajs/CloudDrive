export interface BackupHistoryLike {
  status: 'completed' | 'failed';
  sizeBytes: number;
  backedUpAtUtc?: string;
}

export interface HeatmapCell {
  dateKey: string;
  bytes: number;
  count: number;
  level: 0 | 1 | 2 | 3 | 4;
}

export interface AchievementBadge {
  id: string;
  title: string;
  subtitle: string;
  unlocked: boolean;
}

export interface LocalAchievementsSnapshot {
  heatmap: HeatmapCell[];
  totalVerifiedBytes: number;
  totalFiles: number;
  activeDays: number;
  currentStreak: number;
  badges: AchievementBadge[];
  unlockedCount: number;
  todayBytes: number;
}

function toUtcKey(d: Date): string {
  return d.toISOString().slice(0, 10);
}

export function buildLocalAchievements(
  history: BackupHistoryLike[],
  bandwidthSentBytes = 0,
  now: Date = new Date()
): LocalAchievementsSnapshot {
  const byDay = new Map<string, { bytes: number; count: number }>();
  let totalVerifiedBytes = 0;
  let totalFiles = 0;

  for (const item of history) {
    if (!item || item.status !== 'completed') continue;
    const sz = Number.isFinite(item.sizeBytes) && item.sizeBytes > 0 ? item.sizeBytes : 0;
    totalVerifiedBytes += sz;
    totalFiles += 1;
    if (!item.backedUpAtUtc) continue;
    const dt = new Date(item.backedUpAtUtc);
    if (!Number.isFinite(dt.getTime())) continue;
    const key = toUtcKey(dt);
    const prev = byDay.get(key) ?? { bytes: 0, count: 0 };
    byDay.set(key, { bytes: prev.bytes + sz, count: prev.count + 1 });
  }

  const heatmap: HeatmapCell[] = [];
  let maxBytes = 0;
  const endUtc = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  for (let i = 27; i >= 0; i--) {
    const dt = new Date(endUtc - i * 86_400_000);
    const dateKey = toUtcKey(dt);
    const entry = byDay.get(dateKey) ?? { bytes: 0, count: 0 };
    if (entry.bytes > maxBytes) maxBytes = entry.bytes;
    heatmap.push({ dateKey, bytes: entry.bytes, count: entry.count, level: 0 });
  }

  for (const cell of heatmap) {
    if (cell.count <= 0) {
      cell.level = 0;
    } else if (maxBytes <= 0) {
      cell.level = 1;
    } else {
      const ratio = cell.bytes / maxBytes;
      cell.level = ratio >= 0.75 ? 4 : ratio >= 0.5 ? 3 : ratio >= 0.25 ? 2 : 1;
    }
  }

  const activeDays = byDay.size;
  let currentStreak = 0;
  let idx = heatmap.length - 1;
  if (idx >= 0 && heatmap[idx].count === 0) idx--;
  while (idx >= 0 && heatmap[idx].count > 0) {
    currentStreak++;
    idx--;
  }

  const todayBytes = heatmap.length > 0 ? heatmap[heatmap.length - 1].bytes : 0;
  const effectiveBw = Math.max(totalVerifiedBytes, Math.max(0, bandwidthSentBytes || 0));

  const badges: AchievementBadge[] = [
    { id: 'first_backup', title: 'First Backup', subtitle: 'Verify 1 file', unlocked: totalFiles >= 1 },
    { id: 'five_files', title: 'Momentum', subtitle: '5 files safe', unlocked: totalFiles >= 5 },
    { id: 'storage_100mb', title: '100 MB Vault', subtitle: '100 MB total', unlocked: effectiveBw >= 100 * 1024 * 1024 },
    { id: 'storage_1gb', title: '1 GB Club', subtitle: '1 GB total', unlocked: effectiveBw >= 1024 ** 3 },
    { id: 'streak_3', title: '3-Day Streak', subtitle: '3 active days', unlocked: currentStreak >= 3 },
    { id: 'week_active', title: 'Consistent', subtitle: '7 days total', unlocked: activeDays >= 7 },
  ];

  return {
    heatmap,
    totalVerifiedBytes,
    totalFiles,
    activeDays,
    currentStreak,
    badges,
    unlockedCount: badges.filter((b) => b.unlocked).length,
    todayBytes,
  };
}
