import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import AsyncStorage from '@react-native-async-storage/async-storage';
import * as Crypto from 'expo-crypto';
import * as FileSystem from 'expo-file-system/legacy';
import { File as ExpoFile, FileMode } from 'expo-file-system';
import { CompanionApiClient, friendlyNetworkError } from '../lib/companionClient';
import { DOWNLOAD_CACHE_SUBDIR, enforceCacheBudget } from '../lib/cacheManager';
import { getDeviceToken, getStandaloneCredential, saveStandaloneCredential } from '../lib/secureTokens';
import {
  getTeraBoxRequestHeaders,
  isAllowedDownloadHttpsUrl,
  refreshGoogleAccessToken,
  StandaloneGoogleSecret,
  StandaloneTeraBoxSecret,
} from '../lib/standaloneClouds';
import {
  notifyTransferComplete,
  startKeepAliveService,
  stopKeepAliveService,
  updateKeepAliveService,
} from '../lib/backgroundTransfer';
import { requestNotificationPermission } from '../lib/notifications';
import {
  pruneStaleFinishedJobs,
  safeCacheFileName,
  STREAMING_HASH_THRESHOLD_BYTES,
  summarizeActiveNotification,
  TransferJob,
  UPLOAD_CHUNK_BYTES,
} from '../lib/transferQueue';
import { playSfx } from '../lib/sfx';
import { useAppTheme } from '../theme/ThemeContext';
import { useAppState } from './AppStateContext';

const QUEUE_STORAGE_KEY = 'nscd_transfer_queue_v1';

export interface EnqueuePcDownloadInput {
  fileName: string;
  sizeBytes: number;
  deviceId: string;
  deviceName: string;
  endpoint: string;
  driveId: string;
  remotePath: string;
  onComplete?: (destUri: string, sizeBytes: number) => void;
}

export interface EnqueueStandaloneDownloadInput {
  fileName: string;
  sizeBytes: number;
  accountId: string;
  providerId: string;
  downloadUrl: string;
  onComplete?: (destUri: string, sizeBytes: number) => void;
}

export interface EnqueuePcUploadInput {
  fileName: string;
  sizeBytes: number;
  localUri: string;
  deviceId: string;
  deviceName: string;
  endpoint: string;
  driveId: string;
  remotePath: string;
}

interface TransferQueueContextValue {
  jobs: TransferJob[];
  enqueuePcDownload: (input: EnqueuePcDownloadInput) => Promise<string>;
  enqueueStandaloneDownload: (input: EnqueueStandaloneDownloadInput) => Promise<string>;
  enqueuePcUpload: (input: EnqueuePcUploadInput) => Promise<string>;
  pauseJob: (jobId: string) => Promise<void>;
  resumeJob: (jobId: string) => Promise<void>;
  cancelJob: (jobId: string) => Promise<void>;
  dismissFinished: (jobId?: string) => void;
  hasActiveTransfers: boolean;
}

const TransferQueueContext = createContext<TransferQueueContextValue | null>(null);

function makeJobId(): string {
  return `tx_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
}

function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

export function TransferQueueProvider({ children }: { children: React.ReactNode }) {
  const { maxCacheBytes, pairedDevices, recordBandwidth, refreshCacheStats } = useAppState();
  const pairedDevicesRef = useRef(pairedDevices);
  useEffect(() => {
    pairedDevicesRef.current = pairedDevices;
  }, [pairedDevices]);
  // Keep theme hook subscribed cleanly if needed; unused here beyond mounting safety.
  void useAppTheme;

  const [jobs, setJobs] = useState<TransferJob[]>([]);
  const jobsRef = useRef<TransferJob[]>([]);
  const pauseFlagsRef = useRef<Set<string>>(new Set());
  const cancelFlagsRef = useRef<Set<string>>(new Set());
  const resumeRequestedRef = useRef<Set<string>>(new Set());
  const resumablesRef = useRef<Map<string, FileSystem.DownloadResumable>>(new Map());
  const activeWorkersRef = useRef<Set<string>>(new Set());
  const onCompleteMapRef = useRef<Map<string, (destUri: string, sizeBytes: number) => void>>(new Map());
  const keepAliveRunningRef = useRef(false);
  const lastNotifMsRef = useRef(0);
  const lastPersistMsRef = useRef(0);
  const notifAskedRef = useRef(false);

  const commitJobs = useCallback((updater: (prev: TransferJob[]) => TransferJob[], forcePersist = false) => {
    setJobs((prev) => {
      const next = pruneStaleFinishedJobs(updater(prev));
      jobsRef.current = next;
      const now = Date.now();
      if (forcePersist || now - lastPersistMsRef.current >= 2000) {
        lastPersistMsRef.current = now;
        AsyncStorage.setItem(QUEUE_STORAGE_KEY, JSON.stringify(next)).catch(() => {});
      }
      return next;
    });
  }, []);

  const patchJob = useCallback(
    (jobId: string, patch: Partial<TransferJob>) => {
      const force = patch.status !== undefined;
      commitJobs((prev) =>
        prev.map((j) => (j.id === jobId ? { ...j, ...patch, updatedAtMs: Date.now() } : j)),
        force
      );
    },
    [commitJobs]
  );

  // Sync Android Foreground Service keep-alive notification with active jobs.
  useEffect(() => {
    const summary = summarizeActiveNotification(jobs);
    if (summary) {
      const now = Date.now();
      if (!keepAliveRunningRef.current) {
        keepAliveRunningRef.current = true;
        lastNotifMsRef.current = now;
        startKeepAliveService(summary.title, summary.body, summary.progress);
      } else if (now - lastNotifMsRef.current >= 600) {
        lastNotifMsRef.current = now;
        updateKeepAliveService(summary.title, summary.body, summary.progress);
      }
    } else if (keepAliveRunningRef.current) {
      keepAliveRunningRef.current = false;
      stopKeepAliveService();
    }
  }, [jobs]);

  // Restore saved queue across app restarts (mark interrupted "running" jobs as "paused" so user can resume!).
  useEffect(() => {
    AsyncStorage.getItem(QUEUE_STORAGE_KEY)
      .then((raw) => {
        if (!raw) return;
        const parsed = JSON.parse(raw) as TransferJob[];
        if (!Array.isArray(parsed)) return;
        const restored = parsed
          .filter((j) => j && typeof j.id === 'string' && j.status !== 'cancelled')
          .map((j) =>
            j.status === 'running' || j.status === 'queued'
              ? { ...j, status: 'paused' as const, speedBps: 0 }
              : j
          );
        jobsRef.current = restored;
        setJobs(restored);
      })
      .catch(() => {});
  }, []);

  const maybePromptNotifications = useCallback(async (sizeBytes: number) => {
    if (notifAskedRef.current) return;
    if (sizeBytes >= 20 * 1024 * 1024) {
      notifAskedRef.current = true;
      await requestNotificationPermission().catch(() => {});
    }
  }, []);

  const runDownloadJob = useCallback(
    async (jobSnapshot: TransferJob) => {
      if (activeWorkersRef.current.has(jobSnapshot.id)) return;
      activeWorkersRef.current.add(jobSnapshot.id);
      pauseFlagsRef.current.delete(jobSnapshot.id);
      cancelFlagsRef.current.delete(jobSnapshot.id);

      const cacheRoot = FileSystem.cacheDirectory;
      if (!cacheRoot) {
        patchJob(jobSnapshot.id, { status: 'failed', error: 'App cache directory unavailable.', speedBps: 0 });
        activeWorkersRef.current.delete(jobSnapshot.id);
        return;
      }

      const dirUri = `${cacheRoot}${DOWNLOAD_CACHE_SUBDIR}/`;
      const destUri = jobSnapshot.destUri || `${dirUri}${safeCacheFileName(jobSnapshot.fileName)}`;
      const partUri = jobSnapshot.partUri || `${destUri}.${jobSnapshot.id}.part`;
      await FileSystem.makeDirectoryAsync(dirUri, { intermediates: true }).catch(() => {});

      let lastSampleMs = Date.now();
      let lastSampleBytes = jobSnapshot.bytesTransferred;
      let lastCommitMs = 0;

      try {
        let url = '';
        let headers: Record<string, string> = {};
        if (jobSnapshot.sourceKind === 'pc') {
          if (!jobSnapshot.deviceId || !jobSnapshot.endpoint || !jobSnapshot.driveId || !jobSnapshot.remotePath) {
            throw new Error('Download metadata incomplete.');
          }
          const token = await getDeviceToken(jobSnapshot.deviceId);
          if (!token) throw new Error(`Missing secure token for ${jobSnapshot.deviceName || 'PC'}.`);
          const liveDev = pairedDevicesRef.current.find((d) => d.id === jobSnapshot.deviceId);
          const ep = liveDev?.endpoint || jobSnapshot.endpoint;
          const client = new CompanionApiClient({ endpoint: ep, bearerToken: token });
          url = client.downloadUrl(jobSnapshot.driveId, jobSnapshot.remotePath);
          headers = client.getAuthHeaders();
        } else {
          if (!jobSnapshot.downloadUrl || !isAllowedDownloadHttpsUrl(jobSnapshot.downloadUrl)) {
            throw new Error('Insecure or missing download URL.');
          }
          if (!jobSnapshot.standaloneAccountId) throw new Error('Cloud account missing.');
          const raw = await getStandaloneCredential(jobSnapshot.standaloneAccountId);
          if (!raw) throw new Error('Cloud credentials missing. Reconnect account.');
          url = jobSnapshot.downloadUrl;
          if (jobSnapshot.standaloneProviderId === 'gdrive') {
            let secret = JSON.parse(raw) as StandaloneGoogleSecret;
            if (secret.expiresAtMs && secret.expiresAtMs < Date.now() + 60_000 && secret.refreshToken && secret.clientId) {
              secret = await refreshGoogleAccessToken(secret);
              await saveStandaloneCredential(jobSnapshot.standaloneAccountId, JSON.stringify(secret));
            }
            headers = { Authorization: `Bearer ${secret.accessToken}` };
          } else if (jobSnapshot.standaloneProviderId === 'terabox') {
            const secret = JSON.parse(raw) as StandaloneTeraBoxSecret;
            headers = getTeraBoxRequestHeaders(secret.cookie, secret.baseUrl);
          }
        }

        patchJob(jobSnapshot.id, { status: 'running', error: undefined, destUri, partUri });

        const onProgress: FileSystem.FileSystemNetworkTaskProgressCallback<FileSystem.DownloadProgressData> = (prog) => {
          const now = Date.now();
          if (now - lastCommitMs < 400 && prog.totalBytesWritten < prog.totalBytesExpectedToWrite) return;
          const dtSec = Math.max(0.1, (now - lastSampleMs) / 1000);
          const speedBps = Math.max(0, (prog.totalBytesWritten - lastSampleBytes) / dtSec);
          lastSampleMs = now;
          lastSampleBytes = prog.totalBytesWritten;
          lastCommitMs = now;
          patchJob(jobSnapshot.id, {
            bytesTransferred: prog.totalBytesWritten,
            totalBytes: prog.totalBytesExpectedToWrite > 0 ? prog.totalBytesExpectedToWrite : jobSnapshot.totalBytes,
            speedBps,
          });
        };

        const dl = FileSystem.createDownloadResumable(
          url,
          partUri,
          { headers },
          onProgress,
          jobSnapshot.downloadResumeData
        );
        resumablesRef.current.set(jobSnapshot.id, dl);

        const res = jobSnapshot.downloadResumeData ? await dl.resumeAsync() : await dl.downloadAsync();
        if (cancelFlagsRef.current.has(jobSnapshot.id)) {
          await FileSystem.deleteAsync(partUri, { idempotent: true }).catch(() => {});
          commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id));
          return;
        }
        if (pauseFlagsRef.current.has(jobSnapshot.id)) {
          return;
        }
        if (!res || res.status < 200 || res.status >= 300) {
          throw new Error(`Download failed (HTTP ${res?.status ?? 0}).`);
        }

        await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
        await FileSystem.moveAsync({ from: partUri, to: destUri });
        const finalInfo = await FileSystem.getInfoAsync(destUri);
        const savedSize = finalInfo.exists && typeof finalInfo.size === 'number' ? finalInfo.size : jobSnapshot.totalBytes;
        recordBandwidth(0, savedSize);
        await enforceCacheBudget(maxCacheBytes);
        await refreshCacheStats().catch(() => {});
        patchJob(jobSnapshot.id, {
          status: 'completed',
          bytesTransferred: savedSize,
          totalBytes: savedSize,
          speedBps: 0,
          destUri,
          downloadResumeData: undefined,
        });
        playSfx('success');
        notifyTransferComplete('Download complete', `${jobSnapshot.fileName} is saved in cache and ready to open.`);
        const isApk = /\.apk$/i.test(jobSnapshot.fileName);
        if (!isApk) {
          // Auto-clear completed non-APK download rows cleanly after brief confirmation!
          setTimeout(() => {
            commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id), true);
          }, 1800);
        }
        const cb = onCompleteMapRef.current.get(jobSnapshot.id);
        onCompleteMapRef.current.delete(jobSnapshot.id);
        if (cb) {
          try {
            cb(destUri, savedSize);
          } catch {
            // UI callback errors never fail download
          }
        }
      } catch (err) {
        if (cancelFlagsRef.current.has(jobSnapshot.id)) {
          await FileSystem.deleteAsync(partUri, { idempotent: true }).catch(() => {});
          commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id));
        } else if (pauseFlagsRef.current.has(jobSnapshot.id)) {
          // Pause handler persists snapshot cleanly
        } else {
          patchJob(jobSnapshot.id, {
            status: 'failed',
            speedBps: 0,
            error: friendlyNetworkError(err, 'request'),
          });
          playSfx('error');
        }
      } finally {
        resumablesRef.current.delete(jobSnapshot.id);
        activeWorkersRef.current.delete(jobSnapshot.id);
        if (resumeRequestedRef.current.delete(jobSnapshot.id)) {
          const latest = jobsRef.current.find((j) => j.id === jobSnapshot.id);
          if (latest && latest.status !== 'completed' && !cancelFlagsRef.current.has(jobSnapshot.id)) {
            setTimeout(() => {
              runDownloadJob(latest).catch(() => {});
            }, 50);
          }
        }
      }
    },
    [commitJobs, maxCacheBytes, patchJob, recordBandwidth, refreshCacheStats]
  );

  const runUploadJob = useCallback(
    async (jobSnapshot: TransferJob) => {
      if (activeWorkersRef.current.has(jobSnapshot.id)) return;
      activeWorkersRef.current.add(jobSnapshot.id);
      pauseFlagsRef.current.delete(jobSnapshot.id);
      cancelFlagsRef.current.delete(jobSnapshot.id);

      let handle: ReturnType<ExpoFile['open']> | null = null;
      let activeUploadId = jobSnapshot.uploadId || '';
      let stagedContentCopy: string | null = null;

      try {
        if (!jobSnapshot.deviceId || !jobSnapshot.endpoint || !jobSnapshot.driveId || !jobSnapshot.remotePath || !jobSnapshot.localUri) {
          throw new Error('Upload metadata incomplete.');
        }
        const token = await getDeviceToken(jobSnapshot.deviceId);
        if (!token) throw new Error(`Missing secure token for ${jobSnapshot.deviceName || 'PC'}.`);
        const liveDev = pairedDevicesRef.current.find((d) => d.id === jobSnapshot.deviceId);
        const ep = liveDev?.endpoint || jobSnapshot.endpoint;
        const client = new CompanionApiClient({ endpoint: ep, bearerToken: token, timeoutMs: 30000 });

        // Copy Android content:// URIs into app cache so random-offset chunk reads always succeed.
        let readableUri = jobSnapshot.localUri;
        if (readableUri.startsWith('content://') && FileSystem.cacheDirectory) {
          const safeName = safeCacheFileName(jobSnapshot.fileName);
          stagedContentCopy = `${FileSystem.cacheDirectory}upload_stage_${jobSnapshot.id}_${Date.now()}_${safeName}`;
          await FileSystem.copyAsync({ from: readableUri, to: stagedContentCopy });
          readableUri = stagedContentCopy;
        }

        const file = new ExpoFile(readableUri);
        const totalSize = file.size && file.size > 0 ? file.size : Math.max(0, jobSnapshot.totalBytes);
        const useStreamingHash = totalSize > STREAMING_HASH_THRESHOLD_BYTES;

        let offset = 0;
        if (activeUploadId) {
          try {
            const st = await client.uploadStatus(activeUploadId);
            offset = Math.min(totalSize, Math.max(0, st.bytesWritten || 0));
          } catch {
            activeUploadId = '';
            offset = 0;
          }
        }

        if (!activeUploadId) {
          let preSha = '';
          if (!useStreamingHash) {
            patchJob(jobSnapshot.id, { status: 'running', error: undefined });
            const smallBytes = await file.bytes();
            const digestBuf = await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, smallBytes);
            preSha = bytesToHex(new Uint8Array(digestBuf));
          }
          const initRes = await client.initUpload(
            jobSnapshot.driveId,
            jobSnapshot.remotePath,
            totalSize,
            preSha,
            { streaming: useStreamingHash }
          );
          activeUploadId = initRes.uploadId;
          patchJob(jobSnapshot.id, { status: 'running', uploadId: activeUploadId, totalBytes: totalSize, bytesTransferred: 0, error: undefined });
        } else {
          patchJob(jobSnapshot.id, { status: 'running', bytesTransferred: offset, totalBytes: totalSize, error: undefined });
        }

        handle = file.open(FileMode.ReadOnly);
        let lastSampleMs = Date.now();
        let lastSampleBytes = offset;

        while (offset < totalSize) {
          if (cancelFlagsRef.current.has(jobSnapshot.id)) {
            await client.cancelUpload(activeUploadId).catch(() => {});
            commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id));
            return;
          }
          if (pauseFlagsRef.current.has(jobSnapshot.id)) {
            patchJob(jobSnapshot.id, { status: 'paused', bytesTransferred: offset, uploadId: activeUploadId, speedBps: 0 });
            return;
          }

          const toRead = Math.min(UPLOAD_CHUNK_BYTES, totalSize - offset);
          handle.offset = offset;
          const chunk = await handle.readBytes(toRead);
          if (!chunk || chunk.byteLength === 0) {
            throw new Error('Unexpected end of file while reading local chunk.');
          }
          await client.uploadChunk(activeUploadId, offset, chunk);
          offset += chunk.byteLength;

          const now = Date.now();
          const dtSec = Math.max(0.15, (now - lastSampleMs) / 1000);
          const speedBps = Math.max(0, (offset - lastSampleBytes) / dtSec);
          if (now - lastSampleMs >= 450 || offset >= totalSize) {
            lastSampleMs = now;
            lastSampleBytes = offset;
            patchJob(jobSnapshot.id, {
              bytesTransferred: offset,
              uploadId: activeUploadId,
              speedBps,
            });
          }
        }

        if (cancelFlagsRef.current.has(jobSnapshot.id)) {
          await client.cancelUpload(activeUploadId).catch(() => {});
          commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id));
          return;
        }
        if (pauseFlagsRef.current.has(jobSnapshot.id)) {
          patchJob(jobSnapshot.id, { status: 'paused', bytesTransferred: offset, uploadId: activeUploadId, speedBps: 0 });
          return;
        }

        const done = await client.completeUpload(activeUploadId);
        recordBandwidth(totalSize, 0);
        patchJob(jobSnapshot.id, {
          status: 'completed',
          bytesTransferred: totalSize,
          totalBytes: totalSize,
          speedBps: 0,
          uploadId: undefined,
          verifiedSha256: done.sha256,
        });
        playSfx('success');
        notifyTransferComplete('Upload complete', `${jobSnapshot.fileName} uploaded to ${jobSnapshot.deviceName || 'PC'}.`);
      } catch (err) {
        if (cancelFlagsRef.current.has(jobSnapshot.id)) {
          commitJobs((prev) => prev.filter((j) => j.id !== jobSnapshot.id));
        } else if (pauseFlagsRef.current.has(jobSnapshot.id)) {
          patchJob(jobSnapshot.id, { status: 'paused', uploadId: activeUploadId || undefined, speedBps: 0 });
        } else {
          patchJob(jobSnapshot.id, {
            status: 'failed',
            speedBps: 0,
            uploadId: activeUploadId || undefined,
            error: friendlyNetworkError(err, 'request'),
          });
          playSfx('error');
        }
      } finally {
        try {
          handle?.close();
        } catch {
          // already closed
        }
        if (stagedContentCopy) {
          await FileSystem.deleteAsync(stagedContentCopy, { idempotent: true }).catch(() => {});
        }
        activeWorkersRef.current.delete(jobSnapshot.id);
        if (resumeRequestedRef.current.delete(jobSnapshot.id)) {
          const latest = jobsRef.current.find((j) => j.id === jobSnapshot.id);
          if (latest && latest.status !== 'completed' && !cancelFlagsRef.current.has(jobSnapshot.id)) {
            setTimeout(() => {
              runUploadJob(latest).catch(() => {});
            }, 50);
          }
        }
      }
    },
    [commitJobs, patchJob, recordBandwidth]
  );

  const enqueuePcDownload = useCallback(
    async (input: EnqueuePcDownloadInput): Promise<string> => {
      // Deduplicate active or already-running download of the exact same remote file!
      const existing = jobsRef.current.find(
        (j) =>
          j.direction === 'download' &&
          j.sourceKind === 'pc' &&
          j.driveId === input.driveId &&
          j.remotePath === input.remotePath &&
          (j.status === 'queued' || j.status === 'running')
      );
      if (existing) {
        if (input.onComplete) onCompleteMapRef.current.set(existing.id, input.onComplete);
        return existing.id;
      }
      await maybePromptNotifications(input.sizeBytes);
      const id = makeJobId();
      if (input.onComplete) onCompleteMapRef.current.set(id, input.onComplete);
      const job: TransferJob = {
        id,
        direction: 'download',
        sourceKind: 'pc',
        fileName: input.fileName,
        totalBytes: input.sizeBytes,
        bytesTransferred: 0,
        speedBps: 0,
        status: 'queued',
        createdAtMs: Date.now(),
        updatedAtMs: Date.now(),
        deviceId: input.deviceId,
        deviceName: input.deviceName,
        endpoint: input.endpoint,
        driveId: input.driveId,
        remotePath: input.remotePath,
      };
      commitJobs((prev) => [job, ...prev]);
      runDownloadJob(job).catch(() => {});
      return id;
    },
    [commitJobs, maybePromptNotifications, runDownloadJob]
  );

  const enqueueStandaloneDownload = useCallback(
    async (input: EnqueueStandaloneDownloadInput): Promise<string> => {
      const existing = jobsRef.current.find(
        (j) =>
          j.direction === 'download' &&
          j.sourceKind === 'standalone' &&
          j.downloadUrl === input.downloadUrl &&
          (j.status === 'queued' || j.status === 'running')
      );
      if (existing) {
        if (input.onComplete) onCompleteMapRef.current.set(existing.id, input.onComplete);
        return existing.id;
      }
      await maybePromptNotifications(input.sizeBytes);
      const id = makeJobId();
      if (input.onComplete) onCompleteMapRef.current.set(id, input.onComplete);
      const job: TransferJob = {
        id,
        direction: 'download',
        sourceKind: 'standalone',
        fileName: input.fileName,
        totalBytes: input.sizeBytes,
        bytesTransferred: 0,
        speedBps: 0,
        status: 'queued',
        createdAtMs: Date.now(),
        updatedAtMs: Date.now(),
        standaloneAccountId: input.accountId,
        standaloneProviderId: input.providerId,
        downloadUrl: input.downloadUrl,
      };
      commitJobs((prev) => [job, ...prev]);
      runDownloadJob(job).catch(() => {});
      return id;
    },
    [commitJobs, maybePromptNotifications, runDownloadJob]
  );

  const enqueuePcUpload = useCallback(
    async (input: EnqueuePcUploadInput): Promise<string> => {
      await maybePromptNotifications(input.sizeBytes);
      const id = makeJobId();
      const job: TransferJob = {
        id,
        direction: 'upload',
        sourceKind: 'pc',
        fileName: input.fileName,
        totalBytes: input.sizeBytes,
        bytesTransferred: 0,
        speedBps: 0,
        status: 'queued',
        createdAtMs: Date.now(),
        updatedAtMs: Date.now(),
        localUri: input.localUri,
        deviceId: input.deviceId,
        deviceName: input.deviceName,
        endpoint: input.endpoint,
        driveId: input.driveId,
        remotePath: input.remotePath,
      };
      commitJobs((prev) => [job, ...prev]);
      runUploadJob(job).catch(() => {});
      return id;
    },
    [commitJobs, maybePromptNotifications, runUploadJob]
  );

  const pauseJob = useCallback(
    async (jobId: string) => {
      const target = jobsRef.current.find((j) => j.id === jobId);
      if (!target) return;
      pauseFlagsRef.current.add(jobId);
      if (target.direction === 'download') {
        const res = resumablesRef.current.get(jobId);
        if (res) {
          try {
            const snap = await res.pauseAsync();
            patchJob(jobId, {
              status: 'paused',
              speedBps: 0,
              downloadResumeData: snap?.resumeData,
            });
            return;
          } catch {
            // fallback below
          }
        }
      }
      patchJob(jobId, { status: 'paused', speedBps: 0 });
    },
    [patchJob]
  );

  const resumeJob = useCallback(
    async (jobId: string) => {
      const target = jobsRef.current.find((j) => j.id === jobId);
      if (!target) return;
      pauseFlagsRef.current.delete(jobId);
      cancelFlagsRef.current.delete(jobId);
      if (activeWorkersRef.current.has(jobId)) {
        resumeRequestedRef.current.add(jobId);
        return;
      }
      if (target.direction === 'download') {
        await runDownloadJob(target);
      } else {
        await runUploadJob(target);
      }
    },
    [runDownloadJob, runUploadJob]
  );

  const cancelJob = useCallback(
    async (jobId: string) => {
      const target = jobsRef.current.find((j) => j.id === jobId);
      cancelFlagsRef.current.add(jobId);
      pauseFlagsRef.current.delete(jobId);
      if (target?.direction === 'download') {
        const res = resumablesRef.current.get(jobId);
        if (res) {
          await res.pauseAsync().catch(() => {});
        }
        if (target.partUri) {
          await FileSystem.deleteAsync(target.partUri, { idempotent: true }).catch(() => {});
        }
      } else if (target?.direction === 'upload' && target.uploadId && target.deviceId && target.endpoint) {
        const tok = await getDeviceToken(target.deviceId).catch(() => null);
        if (tok) {
          const liveDev = pairedDevicesRef.current.find((d) => d.id === target.deviceId);
          const ep = liveDev?.endpoint || target.endpoint;
          const client = new CompanionApiClient({ endpoint: ep, bearerToken: tok, timeoutMs: 6000 });
          await client.cancelUpload(target.uploadId).catch(() => {});
        }
      }
      commitJobs((prev) => prev.filter((j) => j.id !== jobId));
    },
    [commitJobs]
  );

  const dismissFinished = useCallback(
    (jobId?: string) => {
      if (jobId) {
        commitJobs((prev) => prev.filter((j) => j.id !== jobId));
      } else {
        commitJobs((prev) => prev.filter((j) => j.status !== 'completed' && j.status !== 'failed'));
      }
    },
    [commitJobs]
  );

  const hasActiveTransfers = useMemo(
    () => jobs.some((j) => j.status === 'running' || j.status === 'queued' || j.status === 'paused'),
    [jobs]
  );

  const value = useMemo<TransferQueueContextValue>(
    () => ({
      jobs,
      enqueuePcDownload,
      enqueueStandaloneDownload,
      enqueuePcUpload,
      pauseJob,
      resumeJob,
      cancelJob,
      dismissFinished,
      hasActiveTransfers,
    }),
    [jobs, enqueuePcDownload, enqueueStandaloneDownload, enqueuePcUpload, pauseJob, resumeJob, cancelJob, dismissFinished, hasActiveTransfers]
  );

  return <TransferQueueContext.Provider value={value}>{children}</TransferQueueContext.Provider>;
}

export function useTransferQueue(): TransferQueueContextValue {
  const ctx = useContext(TransferQueueContext);
  if (!ctx) throw new Error('useTransferQueue must be used within TransferQueueProvider');
  return ctx;
}
