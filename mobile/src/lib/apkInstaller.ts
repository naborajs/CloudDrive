import { Linking, Platform } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import * as FileSystem from 'expo-file-system/legacy';
import { File as ExpoFile } from 'expo-file-system';
import * as IntentLauncher from 'expo-intent-launcher';
import { sha256 } from '@noble/hashes/sha2.js';
import {
  isTrustedReleaseUrl,
  parseSha256Sidecar,
  UpdateCheckResult,
  verifyDigestMatch,
} from './updateChecker';
import {
  notifyTransferComplete,
  startKeepAliveService,
  stopKeepAliveService,
  updateKeepAliveService,
} from './backgroundTransfer';
import { requestNotificationPermission } from './notifications';

export interface ApkInstallProgress {
  stage: 'downloading' | 'verifying' | 'ready' | 'installing' | 'error';
  percent: number;
  message: string;
  bytesWritten?: number;
  totalBytes?: number;
}

function formatMb(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 MB';
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export interface CachedReadyApk {
  version: string;
  apkName: string;
  uri: string;
  sha256: string;
  sizeBytes: number;
  savedAtUtc: string;
}

const READY_APK_KEY = 'nscd_ready_apk_v1';
const FLAG_GRANT_READ_URI_PERMISSION = 1;
const FLAG_ACTIVITY_NEW_TASK = 268435456;

// Singleton in-flight download state survives tab switches and app backgrounding!
let inFlightDownload: Promise<{ ok: boolean; reason: string; ready?: CachedReadyApk }> | null = null;
let inFlightVersion = '';
let lastProgress: ApkInstallProgress | null = null;
const listeners = new Set<(p: ApkInstallProgress) => void>();

function emit(p: ApkInstallProgress) {
  lastProgress = p;
  for (const fn of listeners) {
    try {
      fn(p);
    } catch {
      // listener error must not kill download
    }
  }
}

export function subscribeUpdateProgress(fn: (p: ApkInstallProgress) => void): () => void {
  listeners.add(fn);
  if (lastProgress) fn(lastProgress);
  return () => {
    listeners.delete(fn);
  };
}

export function isUpdateDownloadInFlight(version?: string): boolean {
  if (!inFlightDownload) return false;
  return version ? inFlightVersion === version : true;
}

function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

/**
 * Streaming SHA-256 hash using Expo File readableStream() so even a 100 MB+ APK
 * uses only tiny constant RAM instead of allocating the whole binary in Hermes!
 */
export async function computeFileSha256Streaming(fileUri: string): Promise<string> {
  const hasher = sha256.create();
  const file = new ExpoFile(fileUri);
  const stream = file.readableStream();
  const reader = stream.getReader();
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value && value.byteLength > 0) {
        hasher.update(value);
      }
    }
  } finally {
    try {
      reader.releaseLock();
    } catch {
      // already released
    }
  }
  return bytesToHex(hasher.digest());
}

export async function getCachedReadyApk(expectedVersion?: string): Promise<CachedReadyApk | null> {
  try {
    const raw = await AsyncStorage.getItem(READY_APK_KEY);
    if (!raw) return null;
    const rec = JSON.parse(raw) as CachedReadyApk;
    if (!rec?.uri || !rec?.version || !/^[0-9a-f]{64}$/i.test(rec.sha256 || '')) return null;
    if (expectedVersion && rec.version !== expectedVersion) return null;
    const info = await FileSystem.getInfoAsync(rec.uri);
    if (!info.exists || info.isDirectory) {
      await AsyncStorage.removeItem(READY_APK_KEY).catch(() => {});
      return null;
    }
    if (rec.sizeBytes > 0 && typeof info.size === 'number' && info.size !== rec.sizeBytes) {
      await AsyncStorage.removeItem(READY_APK_KEY).catch(() => {});
      return null;
    }
    return rec;
  } catch {
    return null;
  }
}

export async function clearCachedReadyApk(): Promise<void> {
  try {
    const raw = await AsyncStorage.getItem(READY_APK_KEY);
    if (raw) {
      const rec = JSON.parse(raw) as CachedReadyApk;
      if (rec?.uri) {
        await FileSystem.deleteAsync(rec.uri, { idempotent: true }).catch(() => {});
      }
    }
  } catch {
    // ignore
  }
  await AsyncStorage.removeItem(READY_APK_KEY).catch(() => {});
}

export async function launchCachedApkInstaller(ready: CachedReadyApk): Promise<{ ok: boolean; reason: string }> {
  try {
    const contentUri = await FileSystem.getContentUriAsync(ready.uri);
    emit({ stage: 'installing', percent: 100, message: `Opening installer for v${ready.version}...` });
    await IntentLauncher.startActivityAsync('android.intent.action.VIEW', {
      data: contentUri,
      type: 'application/vnd.android.package-archive',
      flags: FLAG_GRANT_READ_URI_PERMISSION | FLAG_ACTIVITY_NEW_TASK,
    });
    return { ok: true, reason: 'installer_launched' };
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'install_failed';
    emit({ stage: 'error', percent: 0, message: `Could not launch installer (${msg}).` });
    return { ok: false, reason: msg };
  }
}

async function fetchExpectedSha256(update: UpdateCheckResult): Promise<string | undefined> {
  if (update.sha256Url && isTrustedReleaseUrl(update.sha256Url)) {
    const cacheDir = FileSystem.cacheDirectory;
    for (let attempt = 0; attempt < 3; attempt++) {
      // Prefer native Android OkHttp (FileSystem.downloadAsync) to avoid RN AbortController redirect cancellations.
      if (cacheDir) {
        const tmpShaUri = `${cacheDir}nscd_sha_${Date.now()}_${attempt}.txt`;
        try {
          const dl = await FileSystem.downloadAsync(update.sha256Url, tmpShaUri);
          if (dl.status >= 200 && dl.status < 300) {
            const text = await FileSystem.readAsStringAsync(tmpShaUri);
            const parsed = parseSha256Sidecar(text);
            if (parsed) return parsed;
          }
        } catch {
          // retry below
        } finally {
          await FileSystem.deleteAsync(tmpShaUri, { idempotent: true }).catch(() => {});
        }
      } else {
        try {
          const shaResp = await fetch(update.sha256Url, {
            headers: { 'User-Agent': `NSCloudDrive-Mobile/${update.currentVersion}` },
          });
          if (shaResp.ok) {
            const parsed = parseSha256Sidecar(await shaResp.text());
            if (parsed) return parsed;
          }
        } catch {
          // retry below
        }
      }
      if (attempt < 2) {
        await new Promise((r) => setTimeout(r, 800 * (attempt + 1)));
      }
    }
  }
  if (update.expectedSha256 && /^[0-9a-f]{64}$/i.test(update.expectedSha256)) {
    return update.expectedSha256.toLowerCase();
  }
  return undefined;
}

/**
 * Downloads (only if not already cached & SHA-256 verified), verifies using streaming
 * SHA-256 (constant ~1 MB RAM), persists ready state across minimize/resume, and
 * launches the Android installer cleanly.
 */
export async function downloadAndInstallApkUpdate(
  update: UpdateCheckResult,
  onProgress?: (p: ApkInstallProgress) => void
): Promise<{ ok: boolean; reason: string; ready?: CachedReadyApk }> {
  const unsub = onProgress ? subscribeUpdateProgress(onProgress) : () => {};
  try {
    if (Platform.OS !== 'android') {
      await Linking.openURL(update.releaseUrl);
      return { ok: true, reason: 'opened_browser' };
    }
    if (!update.apkUrl || !isTrustedReleaseUrl(update.apkUrl)) {
      await Linking.openURL(update.releaseUrl);
      return { ok: false, reason: 'no_trusted_apk_url' };
    }

    // 1. Reuse already-downloaded APK immediately (NO re-download after cancel/minimize!)
    const cached = await getCachedReadyApk(update.latestVersion);
    if (cached) {
      emit({ stage: 'ready', percent: 100, message: `v${cached.version} ready — opening installer...` });
      const res = await launchCachedApkInstaller(cached);
      return { ...res, ready: cached };
    }

    // 2. If download is already running in background, attach to it instead of restarting!
    if (inFlightDownload && inFlightVersion === update.latestVersion) {
      return await inFlightDownload;
    }

    const cacheDir = FileSystem.cacheDirectory;
    if (!cacheDir) {
      await Linking.openURL(update.releaseUrl);
      return { ok: false, reason: 'no_cache_dir' };
    }

    const safeName = (update.apkName || `NSCloudDrive-v${update.latestVersion}.apk`).replace(/[^A-Za-z0-9._-]/g, '_');
    const destUri = `${cacheDir}${safeName}`;

    inFlightVersion = update.latestVersion;
    inFlightDownload = (async (): Promise<{ ok: boolean; reason: string; ready?: CachedReadyApk }> => {
      await requestNotificationPermission().catch(() => {});
      let keepAliveStarted = false;
      let lastNotifMs = 0;
      const updateNotif = (title: string, body: string, pct: number, force = false) => {
        const now = Date.now();
        if (!keepAliveStarted) {
          keepAliveStarted = true;
          lastNotifMs = now;
          startKeepAliveService(title, body, pct);
        } else if (force || now - lastNotifMs >= 500) {
          lastNotifMs = now;
          updateKeepAliveService(title, body, pct);
        }
      };

      try {
        emit({ stage: 'downloading', percent: 0, message: `Preparing update v${update.latestVersion}...` });
        updateNotif(`Downloading NS Cloud Drive v${update.latestVersion}`, 'Checking SHA-256 checksum...', -1, true);
        const expectedSha = await fetchExpectedSha256(update);
        if (!expectedSha) {
          emit({
            stage: 'error',
            percent: 0,
            message: 'Could not fetch SHA-256 checksum. Tap Retry or open GitHub.',
          });
          notifyTransferComplete('Update download failed', `Could not verify checksum for v${update.latestVersion}. Tap to retry.`);
          return { ok: false, reason: 'missing_sha256' };
        }

        // Check if file already exists on disk from a previous minimized download!
        const existingInfo = await FileSystem.getInfoAsync(destUri);
        let skipDownload = false;
        if (existingInfo.exists && !existingInfo.isDirectory) {
          emit({ stage: 'verifying', percent: 95, message: 'Checking previously downloaded APK...' });
          try {
            const existingSha = await computeFileSha256Streaming(destUri);
            if (verifyDigestMatch(expectedSha, existingSha)) {
              skipDownload = true;
            } else {
              await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
            }
          } catch {
            await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
          }
        }

        if (!skipDownload) {
          emit({ stage: 'downloading', percent: 2, message: `Downloading v${update.latestVersion} (2%)...` });
          updateNotif(`Downloading NS Cloud Drive v${update.latestVersion}`, 'Starting download...', 2, true);
          let lastEmitMs = 0;
          const resumable = FileSystem.createDownloadResumable(
            update.apkUrl!,
            destUri,
            {},
            (prog) => {
              const now = Date.now();
              if (prog.totalBytesExpectedToWrite > 0) {
                const pct = Math.min(98, Math.max(1, Math.round((prog.totalBytesWritten / prog.totalBytesExpectedToWrite) * 100)));
                const sizeText = `${formatMb(prog.totalBytesWritten)} / ${formatMb(prog.totalBytesExpectedToWrite)}`;
                if (now - lastEmitMs >= 250 || pct >= 98) {
                  lastEmitMs = now;
                  emit({
                    stage: 'downloading',
                    percent: pct,
                    message: `Downloading v${update.latestVersion} · ${pct}% (${sizeText})`,
                    bytesWritten: prog.totalBytesWritten,
                    totalBytes: prog.totalBytesExpectedToWrite,
                  });
                }
                updateNotif(`Downloading v${update.latestVersion} (${pct}%)`, `${sizeText} · runs in background`, pct);
              }
            }
          );
          const dl = await resumable.downloadAsync();
          if (!dl || dl.status < 200 || dl.status >= 300) {
            throw new Error(`download_failed_${dl?.status ?? 0}`);
          }
        }

        emit({ stage: 'verifying', percent: 99, message: 'Verifying SHA-256 checksum...' });
        updateNotif(`Verifying NS Cloud Drive v${update.latestVersion}`, 'Checking SHA-256 integrity...', 99, true);
        const actualSha = await computeFileSha256Streaming(destUri);
        if (!verifyDigestMatch(expectedSha, actualSha)) {
          await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
          emit({ stage: 'error', percent: 0, message: 'SHA-256 checksum mismatch. Update aborted.' });
          notifyTransferComplete('Update verification failed', `Checksum mismatch for v${update.latestVersion}.`);
          return { ok: false, reason: 'sha256_mismatch' };
        }

        const fi = await FileSystem.getInfoAsync(destUri);
        const readyRec: CachedReadyApk = {
          version: update.latestVersion,
          apkName: safeName,
          uri: destUri,
          sha256: actualSha,
          sizeBytes: fi.exists && typeof fi.size === 'number' ? fi.size : 0,
          savedAtUtc: new Date().toISOString(),
        };
        await AsyncStorage.setItem(READY_APK_KEY, JSON.stringify(readyRec)).catch(() => {});
        emit({ stage: 'ready', percent: 100, message: `v${update.latestVersion} ready — tap Install Now!` });
        notifyTransferComplete(
          `Update v${update.latestVersion} ready`,
          'Download complete & verified. Tap to install NS Cloud Drive.'
        );

        const installRes = await launchCachedApkInstaller(readyRec);
        return { ...installRes, ready: readyRec };
      } catch (err) {
        const msg = err instanceof Error ? err.message : 'install_failed';
        emit({ stage: 'error', percent: 0, message: `Update error (${msg}). Tap Download to retry.` });
        notifyTransferComplete('Update download failed', `Tap inside NS Cloud Drive to retry v${update.latestVersion}.`);
        return { ok: false, reason: msg };
      } finally {
        if (keepAliveStarted) {
          stopKeepAliveService();
        }
        inFlightDownload = null;
        inFlightVersion = '';
      }
    })();

    return await inFlightDownload;
  } finally {
    unsub();
  }
}
