import { Linking, Platform } from 'react-native';
import * as FileSystem from 'expo-file-system/legacy';
import { File as ExpoFile } from 'expo-file-system';
import * as IntentLauncher from 'expo-intent-launcher';
import * as Crypto from 'expo-crypto';
import {
  isTrustedReleaseUrl,
  parseSha256Sidecar,
  UpdateCheckResult,
  verifyDigestMatch,
} from './updateChecker';

export interface ApkInstallProgress {
  stage: 'downloading' | 'verifying' | 'installing' | 'error';
  percent: number;
  message: string;
}

const FLAG_GRANT_READ_URI_PERMISSION = 1;
const FLAG_ACTIVITY_NEW_TASK = 268435456;

export async function downloadAndInstallApkUpdate(
  update: UpdateCheckResult,
  onProgress?: (p: ApkInstallProgress) => void
): Promise<{ ok: boolean; reason: string }> {
  if (Platform.OS !== 'android') {
    await Linking.openURL(update.releaseUrl);
    return { ok: true, reason: 'opened_browser' };
  }
  if (!update.apkUrl || !isTrustedReleaseUrl(update.apkUrl)) {
    await Linking.openURL(update.releaseUrl);
    return { ok: false, reason: 'no_trusted_apk_url' };
  }
  const cacheDir = FileSystem.cacheDirectory;
  if (!cacheDir) {
    await Linking.openURL(update.releaseUrl);
    return { ok: false, reason: 'no_cache_dir' };
  }

  const safeName = (update.apkName || `NSCloudDrive-v${update.latestVersion}.apk`).replace(/[^A-Za-z0-9._-]/g, '_');
  const destUri = `${cacheDir}${safeName}`;

  try {
    let expectedSha: string | undefined;
    if (update.sha256Url && isTrustedReleaseUrl(update.sha256Url)) {
      onProgress?.({ stage: 'downloading', percent: 0, message: 'Fetching checksum...' });
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 8000);
      try {
        const shaResp = await fetch(update.sha256Url, { signal: controller.signal });
        if (shaResp.ok) {
          expectedSha = parseSha256Sidecar(await shaResp.text());
        }
      } finally {
        clearTimeout(timer);
      }
    }
    if (!expectedSha && update.expectedSha256 && /^[0-9a-f]{64}$/i.test(update.expectedSha256)) {
      expectedSha = update.expectedSha256.toLowerCase();
    }
    if (!expectedSha) {
      onProgress?.({
        stage: 'error',
        percent: 0,
        message: 'Verified SHA-256 checksum unavailable. Opening GitHub release instead.',
      });
      await Linking.openURL(update.releaseUrl).catch(() => {});
      return { ok: false, reason: 'missing_sha256' };
    }

    onProgress?.({ stage: 'downloading', percent: 5, message: 'Downloading APK...' });
    const resumable = FileSystem.createDownloadResumable(
      update.apkUrl,
      destUri,
      {},
      (prog) => {
        if (prog.totalBytesExpectedToWrite > 0) {
          const pct = Math.min(99, Math.round((prog.totalBytesWritten / prog.totalBytesExpectedToWrite) * 100));
          onProgress?.({ stage: 'downloading', percent: pct, message: `Downloading APK (${pct}%)...` });
        }
      }
    );
    const dl = await resumable.downloadAsync();
    if (!dl || dl.status < 200 || dl.status >= 300) {
      throw new Error(`download_failed_${dl?.status ?? 0}`);
    }

    onProgress?.({ stage: 'verifying', percent: 99, message: 'Verifying SHA-256...' });
    const rawBytes = await new ExpoFile(destUri).bytes();
    const digestBuf = await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, rawBytes);
    const actualSha = Array.from(new Uint8Array(digestBuf))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');
    if (!verifyDigestMatch(expectedSha, actualSha)) {
      await FileSystem.deleteAsync(destUri, { idempotent: true });
      onProgress?.({ stage: 'error', percent: 0, message: 'SHA-256 checksum mismatch. Update aborted.' });
      return { ok: false, reason: 'sha256_mismatch' };
    }

    onProgress?.({ stage: 'installing', percent: 100, message: 'Opening Android installer...' });
    const contentUri = await FileSystem.getContentUriAsync(destUri);
    await IntentLauncher.startActivityAsync('android.intent.action.VIEW', {
      data: contentUri,
      type: 'application/vnd.android.package-archive',
      flags: FLAG_GRANT_READ_URI_PERMISSION | FLAG_ACTIVITY_NEW_TASK,
    });
    return { ok: true, reason: 'installer_launched' };
  } catch (err) {
    await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
    const msg = err instanceof Error ? err.message : 'install_failed';
    onProgress?.({ stage: 'error', percent: 0, message: `Could not launch installer (${msg}). Opening GitHub release...` });
    await Linking.openURL(update.releaseUrl).catch(() => {});
    return { ok: false, reason: msg };
  }
}
