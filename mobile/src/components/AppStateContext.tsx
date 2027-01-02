import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { AppState } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import Constants from 'expo-constants';
import { EncryptedVaultItem, VaultVerifier } from '../lib/vault';
import { setSoundEffectsEnabled } from '../lib/sfx';
import { computeBinaryReleaseDownloads, sendAnonymousUsagePing } from '../lib/telemetry';
import { checkForAppUpdate, UpdateCheckResult } from '../lib/updateChecker';
import {
  CachedReadyApk,
  clearCachedReadyApk,
  getCachedReadyApk,
} from '../lib/apkInstaller';
import {
  classifyEndpointTransport,
  CompanionApiClient,
  CompanionDrive,
  EndpointTransport,
  friendlyNetworkError,
  resolveBestEndpoint,
} from '../lib/companionClient';
import * as Crypto from 'expo-crypto';
import { hmac } from '@noble/hashes/hmac.js';
import { sha256 } from '@noble/hashes/sha2.js';
import { bytesToHex, utf8ToBytes } from '@noble/hashes/utils.js';
import { sha256Hex } from '../lib/pairingCrypto';
import { discoverCompanionOnLan } from '../lib/backgroundTransfer';
import {
  clearAllCachedFiles,
  DEFAULT_MAX_CACHE_BYTES,
  enforceCacheBudget,
  listCachedFiles,
} from '../lib/cacheManager';
import {
  BackupConstraints,
  BackupFolderRule,
  DEFAULT_BACKUP_CONSTRAINTS,
  DEFAULT_BACKUP_RULES,
} from '../lib/backupEngine';
import {
  deleteDeviceToken,
  deleteStandaloneCredential,
  deleteSyncedAccounts,
  getDeviceToken,
  getSyncedAccounts,
  saveDeviceToken,
  saveStandaloneCredential,
  saveSyncedAccounts,
} from '../lib/secureTokens';

export interface PairedDeviceEntry {
  id: string;
  name: string;
  mode: 'pc-bridge' | 'e2ee-sync';
  endpoint: string;
  endpoints?: string[];
  pairedAtUtc: string;
}

export interface ConnectedCloudAccount {
  id: string;
  providerId: string;
  displayName: string;
  sourceDeviceId?: string;
  isStandalone?: boolean;
  totalBytes: number;
  usedBytes: number;
  addedAtUtc: string;
}

export interface MonitoredShareLink {
  id: string;
  fileName: string;
  provider: string;
  url: string;
  expiresAtUtc: string;
  views: number;
  downloads: number;
  revoked: boolean;
}

export interface PublicAppStats {
  totalInstalls: number | null;
  returningUsers: number | null;
  active7d: number | null;
  active30d: number | null;
  desktopInstalls: number | null;
  mobileInstalls: number | null;
  windowsInstalls: number | null;
  linuxInstalls: number | null;
  androidInstalls: number | null;
  iosInstalls: number | null;
  githubDownloads: number | null;
}

export interface RemoteDriveItem extends CompanionDrive {
  deviceId: string;
  deviceName: string;
  endpoint: string;
}

export interface FileClipboardItem {
  op: 'copy' | 'move';
  sourceKind: 'phone' | 'saf' | 'cached' | 'pc' | 'standalone';
  name: string;
  sizeBytes: number;
  sourceLabel: string;
  uri?: string;
  deviceId?: string;
  deviceName?: string;
  endpoint?: string;
  driveId?: string;
  relPath?: string;
  standaloneId?: string;
  providerId?: string;
  downloadUrl?: string;
}

export interface BackupHistoryEntry {
  id: string;
  fileName: string;
  sizeBytes: number;
  sha256?: string;
  deviceId: string;
  deviceName: string;
  driveId: string;
  driveName: string;
  provider: string;
  remotePath: string;
  backedUpAtUtc: string;
  status: 'completed' | 'failed';
  error?: string;
}

interface AppStateContextValue {
  hydrated: boolean;
  onboardingDone: boolean;
  completeOnboarding: () => void;
  userName: string;
  setUserName: (name: string) => void;
  privacyAccepted: boolean;
  setPrivacyAccepted: (v: boolean) => void;
  notificationsEnabled: boolean;
  setNotificationsEnabled: (v: boolean) => void;
  availableUpdate: UpdateCheckResult | null;
  readyApk: CachedReadyApk | null;
  refreshReadyApk: () => Promise<void>;
  dismissedUpdateVersion: string | null;
  dismissUpdateBanner: (version: string) => void;
  soundEnabled: boolean;
  setSoundEnabled: (v: boolean) => void;
  telemetryEnabled: boolean;
  setTelemetryEnabled: (v: boolean) => void;
  pairedDevices: PairedDeviceEntry[];
  completeRealPairing: (
    device: PairedDeviceEntry,
    bearerToken: string,
    drives: CompanionDrive[],
    syncedAccountsJson?: string
  ) => Promise<void>;
  revokePairedDevice: (id: string) => Promise<{ ok: boolean; message: string }>;
  deviceOnlineMap: Record<string, boolean>;
  deviceTransportMap: Record<string, EndpointTransport>;
  remoteDrives: RemoteDriveItem[];
  drivesRefreshing: boolean;
  drivesError: string | null;
  refreshRemoteDrives: () => Promise<Record<string, string>>;
  syncedAccounts: ConnectedCloudAccount[];
  standaloneAccounts: ConnectedCloudAccount[];
  addStandaloneAccount: (account: ConnectedCloudAccount) => void;
  removeStandaloneAccount: (id: string) => Promise<void>;
  starPromptDismissed: boolean;
  dismissStarPrompt: () => void;
  dismissedSetupChecklist: boolean;
  dismissSetupChecklist: () => void;
  setupCelebrated: boolean;
  markSetupCelebrated: () => void;
  vaultVerifier: VaultVerifier | null;
  setVaultVerifier: (v: VaultVerifier | null) => void;
  vaultItems: EncryptedVaultItem[];
  addVaultItem: (item: EncryptedVaultItem) => void;
  shares: MonitoredShareLink[];
  revokeShare: (id: string) => void;
  cacheFolderLabel: string;
  setCacheFolderLabel: (label: string) => void;
  tempCacheBytes: number;
  maxCacheBytes: number;
  setMaxCacheBytes: (bytes: number) => void;
  refreshCacheStats: () => Promise<void>;
  clearMobileCache: () => void;
  backupRules: BackupFolderRule[];
  setBackupRules: React.Dispatch<React.SetStateAction<BackupFolderRule[]>>;
  backupConstraints: BackupConstraints;
  setBackupConstraints: React.Dispatch<React.SetStateAction<BackupConstraints>>;
  backupEnabled: boolean;
  setBackupEnabled: (v: boolean) => void;
  lastBackupAtUtc: string | null;
  lastBackupError: string | null;
  setLastBackupError: (msg: string | null) => void;
  backupHistory: BackupHistoryEntry[];
  recordBackupEntry: (entry: BackupHistoryEntry) => void;
  removeBackupHistoryEntry: (target: { id?: string; deviceId?: string; driveId?: string; remotePath?: string }) => void;
  updateBackupHistoryDrive: (
    srcDeviceId: string,
    srcDriveId: string,
    srcPath: string,
    dst: { driveId: string; driveName: string; provider: string; remotePath: string }
  ) => void;
  bandwidthSentBytes: number;
  bandwidthReceivedBytes: number;
  recordBandwidth: (sent: number, received: number) => void;
  fileClipboard: FileClipboardItem | null;
  setFileClipboard: (item: FileClipboardItem | null) => void;
  publicStats: PublicAppStats;
  refreshPublicStats: () => void;
}

const STORAGE_KEY = 'nscd_mobile_state_v3';
const LEGACY_STORAGE_KEYS = ['nscd_mobile_state_v2', 'nscd_mobile_state_v1'];
const STATS_URL = 'https://api.naborajs.me/functions/v1/clouddrive-stats';
const GH_RELEASES_URL = 'https://api.github.com/repos/naborajs/CloudDrive/releases?per_page=100';

const AppStateContext = createContext<AppStateContextValue | null>(null);

export function AppStateProvider({ children }: { children: React.ReactNode }) {
  const [hydrated, setHydrated] = useState(false);
  const [onboardingDone, setOnboardingDone] = useState(false);
  const [userName, setUserNameState] = useState('');
  const [privacyAccepted, setPrivacyAcceptedState] = useState(false);
  const [notificationsEnabled, setNotificationsEnabledState] = useState(true);
  const [availableUpdate, setAvailableUpdate] = useState<UpdateCheckResult | null>(null);
  const [readyApk, setReadyApk] = useState<CachedReadyApk | null>(null);
  const lastUpdateCheckMsRef = useRef<number>(0);
  const [dismissedUpdateVersion, setDismissedUpdateVersion] = useState<string | null>(null);
  const [soundEnabled, setSoundEnabledState] = useState(true);
  const [telemetryEnabled, setTelemetryEnabledState] = useState(true);
  const [pairedDevices, setPairedDevices] = useState<PairedDeviceEntry[]>([]);
  const [deviceOnlineMap, setDeviceOnlineMap] = useState<Record<string, boolean>>({});
  const [deviceTransportMap, setDeviceTransportMap] = useState<Record<string, EndpointTransport>>({});
  const [remoteDrives, setRemoteDrives] = useState<RemoteDriveItem[]>([]);
  const [drivesRefreshing, setDrivesRefreshing] = useState(false);
  const [drivesError, setDrivesError] = useState<string | null>(null);
  const [syncedAccounts, setSyncedAccounts] = useState<ConnectedCloudAccount[]>([]);
  const [standaloneAccounts, setStandaloneAccounts] = useState<ConnectedCloudAccount[]>([]);
  const [starPromptDismissed, setStarPromptDismissed] = useState(false);
  const [dismissedSetupChecklist, setDismissedSetupChecklist] = useState(false);
  const [setupCelebrated, setSetupCelebrated] = useState(false);
  const [vaultVerifier, setVaultVerifierState] = useState<VaultVerifier | null>(null);
  const [vaultItems, setVaultItems] = useState<EncryptedVaultItem[]>([]);
  const [shares, setShares] = useState<MonitoredShareLink[]>([]);
  const [cacheFolderLabel, setCacheFolderLabelState] = useState('Internal App Cache');
  const [tempCacheBytes, setTempCacheBytes] = useState(0);
  const [maxCacheBytes, setMaxCacheBytesState] = useState(DEFAULT_MAX_CACHE_BYTES);
  const [backupRules, setBackupRules] = useState<BackupFolderRule[]>(DEFAULT_BACKUP_RULES);
  const [backupConstraints, setBackupConstraints] = useState<BackupConstraints>(DEFAULT_BACKUP_CONSTRAINTS);
  const [backupEnabled, setBackupEnabledState] = useState<boolean>(true);
  const [lastBackupAtUtc, setLastBackupAtUtc] = useState<string | null>(null);
  const [lastBackupError, setLastBackupError] = useState<string | null>(null);
  const [backupHistory, setBackupHistory] = useState<BackupHistoryEntry[]>([]);
  const isRefreshingRef = useRef<boolean>(false);
  const reconnectAttemptRef = useRef<number>(0);
  const pairedDevicesRef = useRef<PairedDeviceEntry[]>([]);
  useEffect(() => {
    pairedDevicesRef.current = pairedDevices;
  }, [pairedDevices]);
  const [bandwidthSentBytes, setBandwidthSentBytes] = useState(0);
  const [bandwidthReceivedBytes, setBandwidthReceivedBytes] = useState(0);
  const [fileClipboard, setFileClipboard] = useState<FileClipboardItem | null>(null);
  const [publicStats, setPublicStats] = useState<PublicAppStats>({
    totalInstalls: null,
    returningUsers: null,
    active7d: null,
    active30d: null,
    desktopInstalls: null,
    mobileInstalls: null,
    windowsInstalls: null,
    linuxInstalls: null,
    androidInstalls: null,
    iosInstalls: null,
    githubDownloads: null,
  });

  useEffect(() => {
    const loadWithMigration = async (): Promise<string | null> => {
      const current = await AsyncStorage.getItem(STORAGE_KEY);
      if (current) return current;
      // Seamless upgrade migration: NEVER wipe user data when bumping storage schema!
      for (const legacyKey of LEGACY_STORAGE_KEYS) {
        const legacyRaw = await AsyncStorage.getItem(legacyKey);
        if (legacyRaw) {
          await AsyncStorage.setItem(STORAGE_KEY, legacyRaw).catch(() => {});
          return legacyRaw;
        }
      }
      return null;
    };

    loadWithMigration()
      .then(async (raw) => {
        if (raw) {
          const d = JSON.parse(raw);
          setOnboardingDone(Boolean(d.onboardingDone));
          if (typeof d.userName === 'string') setUserNameState(d.userName);
          if (typeof d.privacyAccepted === 'boolean') setPrivacyAcceptedState(d.privacyAccepted);
          if (typeof d.notificationsEnabled === 'boolean') setNotificationsEnabledState(d.notificationsEnabled);
          if (typeof d.dismissedUpdateVersion === 'string') setDismissedUpdateVersion(d.dismissedUpdateVersion);
          if (typeof d.starPromptDismissed === 'boolean') setStarPromptDismissed(d.starPromptDismissed);
          if (typeof d.dismissedSetupChecklist === 'boolean') setDismissedSetupChecklist(d.dismissedSetupChecklist);
          if (typeof d.setupCelebrated === 'boolean') setSetupCelebrated(d.setupCelebrated);
          if (Array.isArray(d.standaloneAccounts)) {
            setStandaloneAccounts(
              d.standaloneAccounts
                .filter((a: unknown): a is ConnectedCloudAccount => Boolean(a && typeof (a as ConnectedCloudAccount).id === 'string'))
                .map((a: ConnectedCloudAccount) => ({ ...a, isStandalone: true }))
            );
          }
          const sfx = d.soundEnabled !== false;
          setSoundEnabledState(sfx);
          setSoundEffectsEnabled(sfx);
          setTelemetryEnabledState(d.telemetryEnabled !== false);
          if (Array.isArray(d.pairedDevices)) {
            setPairedDevices(d.pairedDevices);
            // Load any real E2EE synced account metadata from SecureStore (never AsyncStorage!)
            const loadedAccs: ConnectedCloudAccount[] = [];
            for (const dev of d.pairedDevices as PairedDeviceEntry[]) {
              try {
                const rawAcc = await getSyncedAccounts(dev.id);
                if (rawAcc) {
                  const arr = JSON.parse(rawAcc);
                  if (Array.isArray(arr)) {
                    for (const a of arr) {
                      if (a && a.Id) {
                        loadedAccs.push({
                          id: String(a.Id),
                          providerId: String(a.ProviderId || 'cloud'),
                          displayName: String(a.DisplayName || a.Id),
                          sourceDeviceId: dev.id,
                          totalBytes: Number(a.TotalBytes || 0),
                          usedBytes: Number(a.UsedBytes || 0),
                          addedAtUtc: dev.pairedAtUtc,
                        });
                      }
                    }
                  }
                }
              } catch {
                // Skip corrupted secure record
              }
            }
            setSyncedAccounts(loadedAccs);
          }
          if (d.vaultVerifier && typeof d.vaultVerifier.saltHex === 'string') setVaultVerifierState(d.vaultVerifier);
          if (Array.isArray(d.vaultItems)) setVaultItems(d.vaultItems);
          if (Array.isArray(d.shares)) setShares(d.shares);
          if (Array.isArray(d.remoteDrives)) {
            setRemoteDrives(d.remoteDrives);
          }
          if (Array.isArray(d.backupRules) && d.backupRules.length > 0) {
            setBackupRules(d.backupRules);
          }
          if (d.backupConstraints && typeof d.backupConstraints === 'object') {
            setBackupConstraints({ ...DEFAULT_BACKUP_CONSTRAINTS, ...d.backupConstraints });
          }
          if (typeof d.backupEnabled === 'boolean') setBackupEnabledState(d.backupEnabled);
          if (typeof d.lastBackupAtUtc === 'string') setLastBackupAtUtc(d.lastBackupAtUtc);
          if (typeof d.lastBackupError === 'string') setLastBackupError(d.lastBackupError);
          if (Array.isArray(d.backupHistory)) setBackupHistory(d.backupHistory.slice(0, 200));
          if (typeof d.maxCacheBytes === 'number' && d.maxCacheBytes >= 50 * 1024 * 1024) {
            setMaxCacheBytesState(d.maxCacheBytes);
          }
          if (typeof d.cacheFolderLabel === 'string') setCacheFolderLabelState(d.cacheFolderLabel);
          if (typeof d.tempCacheBytes === 'number') setTempCacheBytes(d.tempCacheBytes);
          if (typeof d.bandwidthSentBytes === 'number') setBandwidthSentBytes(d.bandwidthSentBytes);
          if (typeof d.bandwidthReceivedBytes === 'number') setBandwidthReceivedBytes(d.bandwidthReceivedBytes);
        }
      })
      .catch(() => {})
      .finally(() => setHydrated(true));
  }, []);

  useEffect(() => {
    if (!hydrated) return;
    AsyncStorage.setItem(
      STORAGE_KEY,
      JSON.stringify({
        onboardingDone,
        userName,
        privacyAccepted,
        notificationsEnabled,
        dismissedUpdateVersion,
        soundEnabled,
        telemetryEnabled,
        pairedDevices,
        remoteDrives,
        standaloneAccounts,
        starPromptDismissed,
        dismissedSetupChecklist,
        setupCelebrated,
        vaultVerifier,
        vaultItems,
        shares,
        cacheFolderLabel,
        tempCacheBytes,
        maxCacheBytes,
        backupRules,
        backupConstraints,
        backupEnabled,
        lastBackupAtUtc,
        lastBackupError,
        backupHistory: backupHistory.slice(0, 200),
        bandwidthSentBytes,
        bandwidthReceivedBytes,
      })
    ).catch(() => {});
  }, [
    backupConstraints,
    backupEnabled,
    backupHistory,
    backupRules,
    bandwidthReceivedBytes,
    bandwidthSentBytes,
    cacheFolderLabel,
    dismissedUpdateVersion,
    hydrated,
    lastBackupAtUtc,
    lastBackupError,
    maxCacheBytes,
    notificationsEnabled,
    onboardingDone,
    pairedDevices,
    privacyAccepted,
    remoteDrives,
    shares,
    soundEnabled,
    standaloneAccounts,
    starPromptDismissed,
    dismissedSetupChecklist,
    setupCelebrated,
    telemetryEnabled,
    tempCacheBytes,
    userName,
    vaultItems,
    vaultVerifier,
  ]);

  const refreshRemoteDrives = useCallback(async (): Promise<Record<string, string>> => {
    if (isRefreshingRef.current) return {};
    const snapshot = pairedDevicesRef.current;
    if (snapshot.length === 0) {
      setRemoteDrives([]);
      setDeviceOnlineMap({});
      setDeviceTransportMap({});
      setDrivesError(null);
      return {};
    }
    isRefreshingRef.current = true;
    setDrivesRefreshing(true);
    const resolvedEndpoints: Record<string, string> = {};
    try {
      const nextDrives: RemoteDriveItem[] = [];
      const nextOnline: Record<string, boolean> = {};
      const nextTransport: Record<string, EndpointTransport> = {};
      const updatedDevices = new Map<string, { endpoint: string; endpoints: string[] }>();
      let lastErr: string | null = null;
      let lanCache: Awaited<ReturnType<typeof discoverCompanionOnLan>> | null = null;

      for (const dev of snapshot) {
        const token = await getDeviceToken(dev.id);
        if (!token) {
          nextOnline[dev.id] = false;
          nextTransport[dev.id] = 'Offline';
          lastErr = `Missing secure token for ${dev.name}. Please pair again.`;
          continue;
        }
        const candidates = Array.from(new Set([dev.endpoint, ...(dev.endpoints ?? [])].filter(Boolean)));
        let connected = false;
        try {
          const best = await resolveBestEndpoint(candidates, fetch, 6000);
          const client = new CompanionApiClient({ endpoint: best.endpoint, bearerToken: token, timeoutMs: 8000 });
          const res = await client.listDrives();
          const mergedEps = Array.from(new Set([best.endpoint, ...best.endpoints, ...candidates])).sort();
          const prevEps = Array.from(new Set((dev.endpoints ?? [dev.endpoint]).filter(Boolean))).sort();
          const epsChanged =
            mergedEps.length !== prevEps.length || mergedEps.some((v, idx) => v !== prevEps[idx]);
          if (best.endpoint !== dev.endpoint || epsChanged) {
            updatedDevices.set(dev.id, { endpoint: best.endpoint, endpoints: mergedEps });
          }
          nextOnline[dev.id] = true;
          nextTransport[dev.id] = best.transport;
          resolvedEndpoints[dev.id] = best.endpoint;
          for (const d of res.drives ?? []) {
            nextDrives.push({
              ...d,
              deviceId: dev.id,
              deviceName: dev.name,
              endpoint: best.endpoint,
            });
          }
          connected = true;
        } catch (err) {
          lastErr = `${dev.name}: ${friendlyNetworkError(err, 'probe')}`;
        }

        // Automatic LAN UDP rediscovery fallback with zero-exposure HMAC proof BEFORE sending bearer token!
        if (!connected) {
          try {
            if (lanCache === null) {
              lanCache = await discoverCompanionOnLan(1500);
            }
            const prioritized = [...lanCache].sort((a, b) => {
              const am = a.pcName.toLowerCase() === dev.name.toLowerCase() ? 0 : 1;
              const bm = b.pcName.toLowerCase() === dev.name.toLowerCase() ? 0 : 1;
              return am - bm;
            });
            const discoveredEps = Array.from(
              new Set(prioritized.flatMap((item) => item.endpoints ?? []))
            ).filter((ep) => !candidates.includes(ep));

            const tokenHash = sha256Hex(token).toLowerCase();
            for (const candidateEp of discoveredEps) {
              try {
                // Zero bearer token sent during identity proof!
                const unauth = new CompanionApiClient({ endpoint: candidateEp, timeoutMs: 3500 });
                const nonce = bytesToHex(Crypto.getRandomBytes(16));
                const proofRes = await unauth.proveIdentity(dev.id, nonce);
                const expectedProof = bytesToHex(
                  hmac(sha256, utf8ToBytes(tokenHash), utf8ToBytes(`nscd-prove-v1:${dev.id}:${nonce}`))
                ).toLowerCase();
                if (!proofRes?.ok || String(proofRes.proof || '').toLowerCase() !== expectedProof) {
                  // Rogue or different PC on LAN — refuse to send bearer token!
                  continue;
                }
                const authed = new CompanionApiClient({ endpoint: candidateEp, bearerToken: token, timeoutMs: 8000 });
                const res = await authed.listDrives();
                const mergedEps = Array.from(new Set([candidateEp, ...candidates])).sort();
                updatedDevices.set(dev.id, { endpoint: candidateEp, endpoints: mergedEps });
                nextOnline[dev.id] = true;
                nextTransport[dev.id] = classifyEndpointTransport(candidateEp);
                resolvedEndpoints[dev.id] = candidateEp;
                for (const d of res.drives ?? []) {
                  nextDrives.push({
                    ...d,
                    deviceId: dev.id,
                    deviceName: dev.name,
                    endpoint: candidateEp,
                  });
                }
                lastErr = null;
                connected = true;
                break;
              } catch {
                // Try next discovered endpoint
              }
            }
          } catch {
            // Keep clean friendly message from initial probe
          }
        }

        if (!connected) {
          nextOnline[dev.id] = false;
          nextTransport[dev.id] = 'Offline';
        }
      }

      // Guard against races if a device was revoked/removed while refresh was in flight.
      const liveIds = new Set(pairedDevicesRef.current.map((d) => d.id));
      for (const k of Object.keys(nextOnline)) {
        if (!liveIds.has(k)) {
          delete nextOnline[k];
          delete nextTransport[k];
        }
      }
      const filteredDrives = nextDrives.filter((d) => liveIds.has(d.deviceId));

      if (updatedDevices.size > 0) {
        setPairedDevices((prev) =>
          prev.map((d) => {
            const upd = updatedDevices.get(d.id);
            return upd ? { ...d, endpoint: upd.endpoint, endpoints: upd.endpoints } : d;
          })
        );
      }
      const anyOnline = Object.values(nextOnline).some(Boolean);
      reconnectAttemptRef.current = anyOnline ? 0 : reconnectAttemptRef.current + 1;
      setDeviceOnlineMap(nextOnline);
      setDeviceTransportMap(nextTransport);
      // Keep last-known drives visible offline so one-time paired drives never disappear when PC sleeps!
      setRemoteDrives((prev) => {
        const onlineIds = new Set(Object.keys(nextOnline).filter((k) => nextOnline[k]));
        const staleKept = prev
          .filter((d) => !onlineIds.has(d.deviceId) && liveIds.has(d.deviceId))
          .map((d) => ({ ...d, online: false }));
        return [...filteredDrives, ...staleKept];
      });
      setDrivesError(anyOnline ? null : lastErr);
      return resolvedEndpoints;
    } finally {
      isRefreshingRef.current = false;
      setDrivesRefreshing(false);
    }
  }, []);

  // Gentle auto-reconnect loop while app is foregrounded and any paired PC is offline (10s -> 20s -> 40s -> 60s).
  useEffect(() => {
    if (!hydrated || pairedDevices.length === 0) return;
    const anyOffline = pairedDevices.some((d) => deviceOnlineMap[d.id] === false);
    if (!anyOffline) return;
    const delayMs = Math.min(60000, 10000 * Math.pow(2, Math.min(reconnectAttemptRef.current, 3)));
    let timer: ReturnType<typeof setTimeout> | null = setTimeout(() => {
      if (AppState.currentState === 'active') {
        refreshRemoteDrives().catch(() => {});
      }
    }, delayMs);
    return () => {
      if (timer) clearTimeout(timer);
      timer = null;
    };
  }, [deviceOnlineMap, hydrated, pairedDevices, refreshRemoteDrives]);

  const refreshCacheStats = useCallback(async () => {
    const entries = await listCachedFiles();
    const total = entries.reduce((sum, e) => sum + e.sizeBytes, 0);
    setTempCacheBytes(total);
  }, []);

  useEffect(() => {
    if (!hydrated) return;
    enforceCacheBudget(maxCacheBytes)
      .then((res) => setTempCacheBytes(res.remainingBytes))
      .catch(() => {});
  }, [hydrated, maxCacheBytes]);

  const runUpdateCheck = useCallback(async (force = false) => {
    const now = Date.now();
    // 5-minute cooldown prevents hammering GitHub API on quick app switches.
    if (!force && now - lastUpdateCheckMsRef.current < 5 * 60 * 1000) return;
    lastUpdateCheckMsRef.current = now;
    const appVer = Constants.expoConfig?.version ?? '2.2.13';
    try {
      const res = await checkForAppUpdate(appVer);
      if (res.hasUpdate) {
        setAvailableUpdate(res);
        const cached = await getCachedReadyApk(res.latestVersion);
        setReadyApk(cached);
      } else {
        setAvailableUpdate(null);
        setReadyApk(null);
        // Clean up any stale already-installed APK left in cache.
        await clearCachedReadyApk();
      }
    } catch {
      // Keep previous update state on transient offline failure.
    }
  }, []);

  const refreshReadyApk = useCallback(async () => {
    if (!availableUpdate?.latestVersion) {
      setReadyApk(null);
      return;
    }
    const cached = await getCachedReadyApk(availableUpdate.latestVersion);
    setReadyApk(cached);
  }, [availableUpdate?.latestVersion]);

  useEffect(() => {
    if (!hydrated) return;
    runUpdateCheck(true).catch(() => {});
  }, [hydrated, runUpdateCheck]);

  useEffect(() => {
    if (!hydrated) return;
    const sub = AppState.addEventListener('change', (state) => {
      if (state === 'active') {
        if (pairedDevices.length > 0) {
          refreshRemoteDrives().catch(() => {});
        }
        runUpdateCheck(false).catch(() => {});
        enforceCacheBudget(maxCacheBytes)
          .then((res) => setTempCacheBytes(res.remainingBytes))
          .catch(() => {});
      }
    });
    return () => sub.remove();
  }, [hydrated, maxCacheBytes, pairedDevices.length, refreshRemoteDrives, runUpdateCheck]);

  useEffect(() => {
    if (hydrated && pairedDevices.length > 0) {
      refreshRemoteDrives().catch(() => {});
    }
  }, [hydrated, pairedDevices.length, refreshRemoteDrives]);

  const refreshPublicStats = useCallback(() => {
    Promise.allSettled([
      fetch(STATS_URL).then((r) => (r.ok ? r.json() : null)),
      fetch(GH_RELEASES_URL, { headers: { Accept: 'application/vnd.github+json' } }).then((r) =>
        r.ok ? r.json() : null
      ),
    ]).then(([statsRes, relRes]) => {
      const sData = statsRes.status === 'fulfilled' ? statsRes.value : null;
      const rData = relRes.status === 'fulfilled' ? relRes.value : null;
      const serverBinaryDownloads =
        typeof sData?.binary_downloads_total === 'number' && sData.binary_downloads_total > 0
          ? sData.binary_downloads_total
          : null;
      let dlCount: number | null = serverBinaryDownloads;
      if (dlCount === null && Array.isArray(rData)) {
        dlCount = computeBinaryReleaseDownloads(rData);
      }
      const total = typeof sData?.total_installs === 'number' ? sData.total_installs : null;
      const returning = typeof sData?.returning_installs === 'number' ? sData.returning_installs : null;
      const act7 = typeof sData?.active_7d === 'number' ? sData.active_7d : null;
      const win = typeof sData?.windows_installs === 'number' ? sData.windows_installs : null;
      const lin = typeof sData?.linux_installs === 'number' ? sData.linux_installs : null;
      const androidNum = typeof sData?.android_installs === 'number' ? sData.android_installs : null;
      const iosNum = typeof sData?.ios_installs === 'number' ? sData.ios_installs : null;
      const mobExplicit =
        typeof sData?.mobile_installs === 'number'
          ? sData.mobile_installs
          : androidNum !== null || iosNum !== null
            ? (androidNum ?? 0) + (iosNum ?? 0)
            : null;
      const desktop =
        typeof sData?.desktop_installs === 'number'
          ? sData.desktop_installs
          : win !== null || lin !== null
            ? Number(win || 0) + Number(lin || 0)
            : null;
      const mobile =
        mobExplicit !== null
          ? mobExplicit
          : total !== null && desktop !== null
            ? Math.max(0, total - desktop)
            : null;
      setPublicStats({
        totalInstalls: total,
        returningUsers: returning,
        active7d: act7,
        active30d: typeof sData?.active_30d === 'number' ? sData.active_30d : null,
        desktopInstalls: desktop,
        mobileInstalls: mobile,
        windowsInstalls: win,
        linuxInstalls: lin,
        androidInstalls: androidNum,
        iosInstalls: iosNum,
        githubDownloads: dlCount,
      });
    });
  }, []);

  useEffect(() => {
    refreshPublicStats();
  }, [refreshPublicStats]);

  useEffect(() => {
    if (!hydrated) return;
    const appVer = Constants.expoConfig?.version ?? '2.2.13';
    sendAnonymousUsagePing(appVer, telemetryEnabled).catch(() => {});
  }, [hydrated, telemetryEnabled]);

  const completeRealPairing = useCallback(
    async (
      device: PairedDeviceEntry,
      bearerToken: string,
      drives: CompanionDrive[],
      syncedAccountsJson?: string
    ) => {
      await saveDeviceToken(device.id, bearerToken);
      if (syncedAccountsJson) {
        try {
          const parsed = JSON.parse(syncedAccountsJson);
          if (Array.isArray(parsed)) {
            const metaOnly: unknown[] = [];
            const mapped: ConnectedCloudAccount[] = [];
            const importedStandalone: ConnectedCloudAccount[] = [];
            for (const a of parsed) {
              if (!a || !a.Id) continue;
              const accId = String(a.Id);
              const provId = String(a.ProviderId || 'cloud');
              const disp = String(a.DisplayName || a.Id);
              const tot = Number(a.TotalBytes || 0);
              const usd = Number(a.UsedBytes || 0);
              // Strip raw credential before saving metadata record!
              metaOnly.push({
                Id: accId,
                ProviderId: provId,
                DisplayName: disp,
                TotalBytes: tot,
                UsedBytes: usd,
              });
              mapped.push({
                id: accId,
                providerId: provId,
                displayName: disp,
                sourceDeviceId: device.id,
                totalBytes: tot,
                usedBytes: usd,
                addedAtUtc: device.pairedAtUtc,
              });
              // Import real E2EE-synced Google Drive / TeraBox credentials into Android Keystore for PC-off access!
              if (a.credential && typeof a.credential === 'object' && (provId === 'gdrive' || provId === 'terabox')) {
                const saId = `synced_${accId}`;
                await saveStandaloneCredential(saId, JSON.stringify(a.credential));
                importedStandalone.push({
                  id: saId,
                  providerId: provId,
                  displayName: disp,
                  sourceDeviceId: device.id,
                  isStandalone: true,
                  totalBytes: tot,
                  usedBytes: usd,
                  addedAtUtc: device.pairedAtUtc,
                });
              }
            }
            await saveSyncedAccounts(device.id, JSON.stringify(metaOnly));
            setSyncedAccounts((prev) => [
              ...mapped,
              ...prev.filter((x) => x.sourceDeviceId !== device.id),
            ]);
            if (importedStandalone.length > 0) {
              setStandaloneAccounts((prev) => {
                const importedIds = new Set(importedStandalone.map((x) => x.id));
                return [
                  ...importedStandalone,
                  ...prev.filter((x) => !importedIds.has(x.id)),
                ];
              });
            }
          }
        } catch {
          // Non-fatal
        }
      }
      setPairedDevices((prev) => [
        {
          ...device,
          endpoints: Array.from(new Set([device.endpoint, ...(device.endpoints ?? [])].filter(Boolean))),
        },
        ...prev.filter((x) => x.id !== device.id),
      ]);
      setDeviceOnlineMap((prev) => ({ ...prev, [device.id]: true }));
      setDeviceTransportMap((prev) => ({ ...prev, [device.id]: classifyEndpointTransport(device.endpoint) }));
      setRemoteDrives((prev) => [
        ...drives.map((d) => ({
          ...d,
          deviceId: device.id,
          deviceName: device.name,
          endpoint: device.endpoint,
        })),
        ...prev.filter((d) => d.deviceId !== device.id),
      ]);
      setDrivesError(null);
    },
    []
  );

  const revokePairedDevice = useCallback(
    async (id: string): Promise<{ ok: boolean; message: string }> => {
      const dev = pairedDevices.find((d) => d.id === id);
      let serverMsg = 'Removed locally.';
      if (dev) {
        const token = await getDeviceToken(id);
        if (token) {
          try {
            const client = new CompanionApiClient({ endpoint: dev.endpoint, bearerToken: token, timeoutMs: 5000 });
            await client.selfRevoke();
            serverMsg = `Revoked on ${dev.name} and removed.`;
          } catch {
            serverMsg = `Could not reach ${dev.name} to confirm revoke; token deleted locally.`;
          }
        }
      }
      await deleteDeviceToken(id);
      await deleteSyncedAccounts(id);
      setPairedDevices((prev) => prev.filter((x) => x.id !== id));
      setRemoteDrives((prev) => prev.filter((x) => x.deviceId !== id));
      setSyncedAccounts((prev) => prev.filter((x) => x.sourceDeviceId !== id));
      setDeviceOnlineMap((prev) => {
        const next = { ...prev };
        delete next[id];
        return next;
      });
      setDeviceTransportMap((prev) => {
        const next = { ...prev };
        delete next[id];
        return next;
      });
      return { ok: true, message: serverMsg };
    },
    [pairedDevices]
  );

  const addStandaloneAccount = useCallback((account: ConnectedCloudAccount) => {
    setStandaloneAccounts((prev) => [
      { ...account, isStandalone: true },
      ...prev.filter((a) => a.id !== account.id),
    ]);
  }, []);

  const removeStandaloneAccount = useCallback(async (id: string) => {
    await deleteStandaloneCredential(id).catch(() => {});
    setStandaloneAccounts((prev) => prev.filter((a) => a.id !== id));
  }, []);

  const value = useMemo<AppStateContextValue>(
    () => ({
      hydrated,
      onboardingDone,
      completeOnboarding: () => setOnboardingDone(true),
      userName,
      setUserName: (name: string) => setUserNameState(name.trim().slice(0, 40)),
      privacyAccepted,
      setPrivacyAccepted: setPrivacyAcceptedState,
      notificationsEnabled,
      setNotificationsEnabled: setNotificationsEnabledState,
      availableUpdate,
      readyApk,
      refreshReadyApk,
      dismissedUpdateVersion,
      dismissUpdateBanner: (version: string) => setDismissedUpdateVersion(version),
      soundEnabled,
      setSoundEnabled: (v: boolean) => {
        setSoundEnabledState(v);
        setSoundEffectsEnabled(v);
      },
      telemetryEnabled,
      setTelemetryEnabled: setTelemetryEnabledState,
      pairedDevices,
      completeRealPairing,
      revokePairedDevice,
      deviceOnlineMap,
      deviceTransportMap,
      remoteDrives,
      drivesRefreshing,
      drivesError,
      refreshRemoteDrives,
      syncedAccounts,
      standaloneAccounts,
      addStandaloneAccount,
      removeStandaloneAccount,
      starPromptDismissed,
      dismissStarPrompt: () => setStarPromptDismissed(true),
      dismissedSetupChecklist,
      dismissSetupChecklist: () => setDismissedSetupChecklist(true),
      setupCelebrated,
      markSetupCelebrated: () => setSetupCelebrated(true),
      vaultVerifier,
      setVaultVerifier: setVaultVerifierState,
      vaultItems,
      addVaultItem: (item) => setVaultItems((prev) => [item, ...prev]),
      shares,
      revokeShare: (id) =>
        setShares((prev) => prev.map((s) => (s.id === id ? { ...s, revoked: true } : s))),
      cacheFolderLabel,
      setCacheFolderLabel: setCacheFolderLabelState,
      tempCacheBytes,
      maxCacheBytes,
      setMaxCacheBytes: (bytes: number) => setMaxCacheBytesState(bytes),
      refreshCacheStats,
      clearMobileCache: () => {
        clearAllCachedFiles()
          .then(() => setTempCacheBytes(0))
          .catch(() => setTempCacheBytes(0));
      },
      backupRules,
      setBackupRules,
      backupConstraints,
      setBackupConstraints,
      backupEnabled,
      setBackupEnabled: setBackupEnabledState,
      lastBackupAtUtc,
      lastBackupError,
      setLastBackupError,
      backupHistory,
      recordBackupEntry: (entry) => {
        if (entry.status === 'completed') {
          setLastBackupAtUtc(entry.backedUpAtUtc);
          setLastBackupError(null);
        } else if (entry.error) {
          setLastBackupError(entry.error);
        }
        setBackupHistory((prev) => [entry, ...prev].slice(0, 200));
      },
      removeBackupHistoryEntry: (target) => {
        setBackupHistory((prev) =>
          prev.filter((e) => {
            if (target.id && e.id === target.id) return false;
            if (
              target.deviceId &&
              target.driveId &&
              target.remotePath &&
              e.deviceId === target.deviceId &&
              e.driveId === target.driveId &&
              e.remotePath === target.remotePath
            ) {
              return false;
            }
            return true;
          })
        );
      },
      updateBackupHistoryDrive: (srcDeviceId, srcDriveId, srcPath, dst) => {
        setBackupHistory((prev) =>
          prev.map((e) =>
            e.deviceId === srcDeviceId && e.driveId === srcDriveId && e.remotePath === srcPath
              ? { ...e, driveId: dst.driveId, driveName: dst.driveName, provider: dst.provider, remotePath: dst.remotePath }
              : e
          )
        );
      },
      bandwidthSentBytes,
      bandwidthReceivedBytes,
      recordBandwidth: (sent, received) => {
        setBandwidthSentBytes((b) => b + sent);
        setBandwidthReceivedBytes((b) => b + received);
      },
      fileClipboard,
      setFileClipboard,
      publicStats,
      refreshPublicStats,
    }),
    [
      availableUpdate,
      backupConstraints,
      backupEnabled,
      backupHistory,
      backupRules,
      bandwidthReceivedBytes,
      bandwidthSentBytes,
      cacheFolderLabel,
      completeRealPairing,
      deviceOnlineMap,
      deviceTransportMap,
      dismissedUpdateVersion,
      drivesError,
      drivesRefreshing,
      fileClipboard,
      hydrated,
      lastBackupAtUtc,
      lastBackupError,
      maxCacheBytes,
      notificationsEnabled,
      onboardingDone,
      pairedDevices,
      privacyAccepted,
      publicStats,
      readyApk,
      refreshCacheStats,
      refreshPublicStats,
      refreshReadyApk,
      refreshRemoteDrives,
      remoteDrives,
      revokePairedDevice,
      shares,
      soundEnabled,
      standaloneAccounts,
      addStandaloneAccount,
      removeStandaloneAccount,
      starPromptDismissed,
      dismissedSetupChecklist,
      setupCelebrated,
      syncedAccounts,
      telemetryEnabled,
      tempCacheBytes,
      userName,
      vaultItems,
      vaultVerifier,
    ]
  );

  return <AppStateContext.Provider value={value}>{children}</AppStateContext.Provider>;
}

export function useAppState(): AppStateContextValue {
  const ctx = useContext(AppStateContext);
  if (!ctx) throw new Error('useAppState must be used inside AppStateProvider');
  return ctx;
}
