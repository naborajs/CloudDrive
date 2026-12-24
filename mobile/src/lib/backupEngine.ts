export type BackupFolderKey = 'camera' | 'screenshots' | 'whatsapp' | 'custom';

export interface BackupFolderRule {
  id: string;
  key: BackupFolderKey;
  label: string;
  localPath: string;
  targetProvider: string;
  enabled: boolean;
}

export interface BackupConstraints {
  wifiOnly: boolean;
  chargingOnly: boolean;
  freeUpAfterVerifiedUpload: boolean;
}

export interface DeviceEnvironment {
  isOnWifi: boolean;
  isCharging: boolean;
}

export interface LocalMediaItem {
  id: string;
  name: string;
  sizeBytes: number;
  sha256: string;
  mimeType: string;
  folderId: string;
}

export interface DedupLedgerEntry {
  sha256: string;
  sizeBytes: number;
  targetProvider: string;
  remotePath: string;
  uploadedAtUtc: string;
  remoteVerified: boolean;
}

export const DEFAULT_BACKUP_RULES: BackupFolderRule[] = [
  { id: 'rule-camera', key: 'camera', label: 'Camera (Photos)', localPath: 'DCIM/Camera', targetProvider: 'gdrive', enabled: true },
  { id: 'rule-videos', key: 'camera', label: 'Camera (4K Videos)', localPath: 'DCIM/Camera/Videos', targetProvider: 'terabox', enabled: true },
  { id: 'rule-shots', key: 'screenshots', label: 'Screenshots', localPath: 'Pictures/Screenshots', targetProvider: 'gdrive', enabled: true },
  { id: 'rule-wa', key: 'whatsapp', label: 'WhatsApp Media', localPath: 'Android/media/com.whatsapp/WhatsApp/Media', targetProvider: 'terabox', enabled: false },
];

export const DEFAULT_BACKUP_CONSTRAINTS: BackupConstraints = {
  wifiOnly: true,
  chargingOnly: false,
  freeUpAfterVerifiedUpload: false,
};

export function canRunBackupNow(constraints: BackupConstraints, env: DeviceEnvironment): { allowed: boolean; reason?: string } {
  if (constraints.wifiOnly && !env.isOnWifi) {
    return { allowed: false, reason: 'Waiting for Wi-Fi connection' };
  }
  if (constraints.chargingOnly && !env.isCharging) {
    return { allowed: false, reason: 'Waiting for device to charge' };
  }
  return { allowed: true };
}

export class DedupLedger {
  private entries = new Map<string, DedupLedgerEntry>();

  private static makeKey(sha256: string, targetProvider: string): string {
    return `${sha256.toLowerCase()}:${targetProvider}`;
  }

  constructor(initial: DedupLedgerEntry[] = []) {
    for (const item of initial) {
      if (!/^[0-9a-f]{64}$/i.test(item.sha256)) {
        throw new Error('Invalid SHA-256 digest in initial ledger');
      }
      this.entries.set(DedupLedger.makeKey(item.sha256, item.targetProvider), {
        ...item,
        sha256: item.sha256.toLowerCase(),
      });
    }
  }

  hasVerified(sha256: string, targetProvider: string): boolean {
    const entry = this.entries.get(DedupLedger.makeKey(sha256, targetProvider));
    return Boolean(entry && entry.remoteVerified);
  }

  recordVerified(entry: DedupLedgerEntry): void {
    if (!/^[0-9a-f]{64}$/i.test(entry.sha256)) {
      throw new Error('Invalid SHA-256 digest');
    }
    if (!entry.remoteVerified) {
      throw new Error('Refusing to record unverified entry in DedupLedger');
    }
    this.entries.set(DedupLedger.makeKey(entry.sha256, entry.targetProvider), {
      ...entry,
      sha256: entry.sha256.toLowerCase(),
    });
  }

  canFreeLocalSpace(item: LocalMediaItem, targetProvider: string, constraints: BackupConstraints): boolean {
    if (!constraints.freeUpAfterVerifiedUpload) return false;
    const entry = this.entries.get(DedupLedger.makeKey(item.sha256, targetProvider));
    if (!entry) return false;
    return entry.remoteVerified && entry.sizeBytes === item.sizeBytes;
  }

  exportAll(): DedupLedgerEntry[] {
    return Array.from(this.entries.values());
  }
}

export function planBackupBatch(
  items: LocalMediaItem[],
  rules: BackupFolderRule[],
  ledger: DedupLedger
): { toUpload: Array<{ item: LocalMediaItem; rule: BackupFolderRule }>; skippedDuplicates: LocalMediaItem[] } {
  const ruleMap = new Map(rules.filter((r) => r.enabled).map((r) => [r.id, r]));
  const toUpload: Array<{ item: LocalMediaItem; rule: BackupFolderRule }> = [];
  const skippedDuplicates: LocalMediaItem[] = [];

  for (const item of items) {
    const rule = ruleMap.get(item.folderId);
    if (!rule) continue;
    if (ledger.hasVerified(item.sha256, rule.targetProvider)) {
      skippedDuplicates.push(item);
    } else {
      toUpload.push({ item, rule });
    }
  }
  return { toUpload, skippedDuplicates };
}
