import type { LoopPose } from '../components/LoopMascot';

export interface SetupChecklistStep {
  id: 'connect' | 'pair' | 'backup';
  title: string;
  done: boolean;
  actionLabel: string;
}

export interface ProtectedSavedSummary {
  completedBackupsCount: number;
  totalProtectedBytes: number;
  duplicatesSkippedCount: number;
  duplicatesSavedBytes: number;
  cacheReclaimedBytes: number;
  protectedDays: number;
  sessionTransferredBytes: number;
}

export interface SetupChecklistSnapshot {
  steps: SetupChecklistStep[];
  doneCount: number;
  totalSteps: 3;
  allComplete: boolean;
  dismissed: boolean;
  loopPose: LoopPose;
  headline: string;
  summary: ProtectedSavedSummary;
}

export interface HabitProgressInput {
  connectedCount: number;
  pairedDevices: { pairedAtUtc?: string }[];
  backupHistory: { status: 'completed' | 'failed'; sizeBytes: number; backedUpAtUtc?: string }[];
  lastBackupAtUtc: string | null;
  bandwidthSentBytes: number;
  dismissedSetupChecklist: boolean;
}

export function formatSavingsBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let val = bytes;
  let idx = 0;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx++;
  }
  return idx === 0 ? `${Math.round(val)} B` : `${val.toFixed(1)} ${units[idx]}`;
}

export function computeProtectedSavedSummary(input: HabitProgressInput): ProtectedSavedSummary {
  const days = new Set<string>();
  let completedBackupsCount = 0;
  let totalProtectedBytes = 0;

  for (const item of input.backupHistory) {
    if (item.status === 'completed') {
      completedBackupsCount++;
      if (Number.isFinite(item.sizeBytes) && item.sizeBytes > 0) {
        totalProtectedBytes += item.sizeBytes;
      }
      if (item.backedUpAtUtc && item.backedUpAtUtc.length >= 10) {
        days.add(item.backedUpAtUtc.slice(0, 10));
      }
    }
  }

  for (const dev of input.pairedDevices) {
    if (dev.pairedAtUtc && dev.pairedAtUtc.length >= 10) {
      days.add(dev.pairedAtUtc.slice(0, 10));
    }
  }

  if (input.lastBackupAtUtc && input.lastBackupAtUtc.length >= 10) {
    days.add(input.lastBackupAtUtc.slice(0, 10));
  }

  return {
    completedBackupsCount,
    totalProtectedBytes,
    duplicatesSkippedCount: 0,
    duplicatesSavedBytes: 0,
    cacheReclaimedBytes: 0,
    protectedDays: days.size,
    sessionTransferredBytes: Math.max(0, Number.isFinite(input.bandwidthSentBytes) ? input.bandwidthSentBytes : 0),
  };
}

export function computeSetupChecklist(input: HabitProgressInput): SetupChecklistSnapshot {
  const summary = computeProtectedSavedSummary(input);
  const step1Done = input.connectedCount > 0;
  const step2Done = input.pairedDevices.length > 0;
  const step3Done = summary.completedBackupsCount > 0 || Boolean(input.lastBackupAtUtc);

  const steps: SetupChecklistStep[] = [
    { id: 'connect', title: 'Connect 1 cloud drive', done: step1Done, actionLabel: 'Add Cloud' },
    { id: 'pair', title: 'Pair your Windows PC', done: step2Done, actionLabel: 'Pair PC' },
    { id: 'backup', title: 'Verify 1 backup', done: step3Done, actionLabel: 'Back Up' },
  ];

  const doneCount = steps.filter((s) => s.done).length;
  const allComplete = doneCount === 3;
  const loopPose: LoopPose = allComplete ? 'thank-you' : doneCount === 0 ? 'welcome' : 'point-right';
  const headline = allComplete
    ? 'All set — Loop has your files protected!'
    : doneCount === 0
      ? 'Quick start with Loop (0/3)'
      : `Almost there! (${doneCount}/3 complete)`;

  return {
    steps,
    doneCount,
    totalSteps: 3,
    allComplete,
    dismissed: input.dismissedSetupChecklist,
    loopPose,
    headline,
    summary,
  };
}
