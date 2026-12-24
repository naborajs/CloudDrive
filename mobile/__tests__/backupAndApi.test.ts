import {
  canRunBackupNow,
  DedupLedger,
  DEFAULT_BACKUP_RULES,
  planBackupBatch,
} from '../src/lib/backupEngine';
import { CompanionApiClient } from '../src/lib/companionClient';
import {
  checkForAppUpdate,
  compareSemver,
  isTrustedReleaseUrl,
  parseSha256Sidecar,
  verifyDigestMatch,
} from '../src/lib/updateChecker';

describe('Backup Engine & Deduplication Ledger', () => {
  const sha = 'a'.repeat(64);

  it('enforces Wi-Fi-only and Charging-only rules', () => {
    expect(canRunBackupNow({ wifiOnly: true, chargingOnly: false, freeUpAfterVerifiedUpload: false }, { isOnWifi: false, isCharging: true }).allowed).toBe(false);
    expect(canRunBackupNow({ wifiOnly: true, chargingOnly: true, freeUpAfterVerifiedUpload: false }, { isOnWifi: true, isCharging: false }).allowed).toBe(false);
    expect(canRunBackupNow({ wifiOnly: true, chargingOnly: true, freeUpAfterVerifiedUpload: false }, { isOnWifi: true, isCharging: true }).allowed).toBe(true);
  });

  it('deduplicates verified files and blocks freeing space unless verified', () => {
    const ledger = new DedupLedger();
    const item = { id: 'm1', name: 'IMG_01.jpg', sizeBytes: 1000, sha256: sha, mimeType: 'image/jpeg', folderId: 'rule-camera' };

    expect(ledger.canFreeLocalSpace(item, 'gdrive', { wifiOnly: true, chargingOnly: false, freeUpAfterVerifiedUpload: true })).toBe(false);

    const plan1 = planBackupBatch([item], DEFAULT_BACKUP_RULES, ledger);
    expect(plan1.toUpload).toHaveLength(1);
    expect(plan1.skippedDuplicates).toHaveLength(0);

    ledger.recordVerified({
      sha256: sha,
      sizeBytes: 1000,
      targetProvider: 'gdrive',
      remotePath: 'Camera/IMG_01.jpg',
      uploadedAtUtc: '2026-12-24T12:00:00Z',
      remoteVerified: true,
    });

    const plan2 = planBackupBatch([item], DEFAULT_BACKUP_RULES, ledger);
    expect(plan2.toUpload).toHaveLength(0);
    expect(plan2.skippedDuplicates).toHaveLength(1);
    expect(ledger.canFreeLocalSpace(item, 'gdrive', { wifiOnly: true, chargingOnly: false, freeUpAfterVerifiedUpload: true })).toBe(true);
    expect(ledger.canFreeLocalSpace(item, 'gdrive', { wifiOnly: true, chargingOnly: false, freeUpAfterVerifiedUpload: false })).toBe(false);

    ledger.recordVerified({
      sha256: sha,
      sizeBytes: 1000,
      targetProvider: 'terabox',
      remotePath: 'Videos/IMG_01.jpg',
      uploadedAtUtc: '2026-12-24T12:01:00Z',
      remoteVerified: true,
    });
    expect(ledger.hasVerified(sha, 'gdrive')).toBe(true);
    expect(ledger.hasVerified(sha, 'terabox')).toBe(true);
    expect(() =>
      ledger.recordVerified({
        sha256: sha,
        sizeBytes: 1000,
        targetProvider: 's3',
        remotePath: 'x',
        uploadedAtUtc: '2026-12-24T12:02:00Z',
        remoteVerified: false,
      })
    ).toThrow(/unverified/);
  });
});

describe('CompanionApiClient & UpdateChecker', () => {
  it('sends bearer header and builds encoded download URL', async () => {
    const calls: Array<{ url: string; headers?: Record<string, string> }> = [];
    const mockFetch = (async (url: RequestInfo | URL, init?: RequestInit) => {
      calls.push({ url: String(url), headers: init?.headers as Record<string, string> });
      return { ok: true, status: 200, json: async () => ({ drives: [] }) } as unknown as Response;
    }) as typeof fetch;

    const client = new CompanionApiClient({ endpoint: 'http://127.0.0.1:54321/', bearerToken: 'nscd_dev_test', fetchImpl: mockFetch });
    const res = await client.listDrives();
    expect(res.drives).toEqual([]);
    expect(calls[0].url).toBe('http://127.0.0.1:54321/api/v1/drives');
    expect(calls[0].headers?.Authorization).toBe('Bearer nscd_dev_test');
    expect(client.downloadUrl('pc_1', 'My Photos/a.jpg')).toBe(
      'http://127.0.0.1:54321/api/v1/download?drive=pc_1&path=My%20Photos%2Fa.jpg'
    );
  });

  it('compares semver (including prerelease) and verifies SHA-256 digest constant-time', () => {
    expect(compareSemver('2.2.0', '2.1.3')).toBe(1);
    expect(compareSemver('2.1.3', '2.1.3')).toBe(0);
    expect(compareSemver('2.1.2', '2.1.3')).toBe(-1);
    expect(compareSemver('3.0.0', '3.0.0-alpha.1')).toBe(1);
    expect(compareSemver('3.0.0-alpha.1', '3.0.0')).toBe(-1);
    expect(compareSemver('3.0.0-alpha.2', '3.0.0-alpha.1')).toBe(1);
    expect(verifyDigestMatch('a'.repeat(64), 'A'.repeat(64))).toBe(true);
    expect(verifyDigestMatch('a'.repeat(64), 'b'.repeat(64))).toBe(false);
    expect(verifyDigestMatch(undefined, 'a'.repeat(64))).toBe(false);
  });

  it('matches APK and .sha256 sidecar assets from GitHub Releases and enforces trusted hosts', async () => {
    const shaHex = 'b'.repeat(64);
    expect(parseSha256Sidecar(`${shaHex} *NSCloudDrive-v2.2.0-Android.apk\n`)).toBe(shaHex);
    expect(isTrustedReleaseUrl('https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/app.apk')).toBe(true);
    expect(isTrustedReleaseUrl('http://github.com/naborajs/CloudDrive/releases/download/v2.2.0/app.apk')).toBe(false);
    expect(isTrustedReleaseUrl('https://evil.example/app.apk')).toBe(false);

    const mockFetch = (async () => ({
      ok: true,
      status: 200,
      json: async () => ({
        tag_name: 'v2.2.0',
        html_url: 'https://github.com/naborajs/CloudDrive/releases/tag/v2.2.0',
        assets: [
          {
            name: 'NSCloudDrive-v2.2.0-Android.apk',
            browser_download_url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Android.apk',
            size: 123456,
          },
          {
            name: 'NSCloudDrive-v2.2.0-Android.apk.sha256',
            browser_download_url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.0/NSCloudDrive-v2.2.0-Android.apk.sha256',
          },
        ],
      }),
    })) as unknown as typeof fetch;

    const info = await checkForAppUpdate('2.1.3', mockFetch);
    expect(info.hasUpdate).toBe(true);
    expect(info.apkName).toBe('NSCloudDrive-v2.2.0-Android.apk');
    expect(info.sha256Url).toContain('.apk.sha256');
  });
});
