import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import AsyncStorage from '@react-native-async-storage/async-storage';
import Constants from 'expo-constants';
import { EncryptedVaultItem, VaultVerifier } from '../lib/vault';
import { setSoundEffectsEnabled } from '../lib/sfx';
import { sendAnonymousUsagePing } from '../lib/telemetry';
import { checkForAppUpdate, UpdateCheckResult } from '../lib/updateChecker';
import { CompanionApiClient, CompanionDrive } from '../lib/companionClient';
import {
  deleteDeviceToken,
  deleteSyncedAccounts,
  getDeviceToken,
  getSyncedAccounts,
  saveDeviceToken,
  saveSyncedAccounts,
} from '../lib/secureTokens';

export interface PairedDeviceEntry {
  id: string;
  name: string;
  mode: 'pc-bridge' | 'e2ee-sync';
  endpoint: string;
  pairedAtUtc: string;
}

export interface ConnectedCloudAccount {
  id: string;
  providerId: string;
  displayName: string;
  sourceDeviceId?: string;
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
  active30d: number | null;
  githubDownloads: number | null;
}

export interface RemoteDriveItem extends CompanionDrive {
  deviceId: string;
  deviceName: string;
  endpoint: string;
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
  remoteDrives: RemoteDriveItem[];
  drivesRefreshing: boolean;
  drivesError: string | null;
  refreshRemoteDrives: () => Promise<void>;
  syncedAccounts: ConnectedCloudAccount[];
  vaultVerifier: VaultVerifier | null;
  setVaultVerifier: (v: VaultVerifier | null) => void;
  vaultItems: EncryptedVaultItem[];
  addVaultItem: (item: EncryptedVaultItem) => void;
  shares: MonitoredShareLink[];
  revokeShare: (id: string) => void;
  cacheFolderLabel: string;
  setCacheFolderLabel: (label: string) => void;
  tempCacheBytes: number;
  clearMobileCache: () => void;
  bandwidthSentBytes: number;
  bandwidthReceivedBytes: number;
  recordBandwidth: (sent: number, received: number) => void;
  publicStats: PublicAppStats;
  refreshPublicStats: () => void;
}

const STORAGE_KEY = 'nscd_mobile_state_v3';
const STATS_URL = 'https://api.naborajs.me/functions/v1/clouddrive-stats';
const GH_RELEASES_URL = 'https://api.github.com/repos/naborajs/CloudDrive/releases';

const AppStateContext = createContext<AppStateContextValue | null>(null);

export function AppStateProvider({ children }: { children: React.ReactNode }) {
  const [hydrated, setHydrated] = useState(false);
  const [onboardingDone, setOnboardingDone] = useState(false);
  const [userName, setUserNameState] = useState('');
  const [privacyAccepted, setPrivacyAcceptedState] = useState(false);
  const [notificationsEnabled, setNotificationsEnabledState] = useState(true);
  const [availableUpdate, setAvailableUpdate] = useState<UpdateCheckResult | null>(null);
  const [dismissedUpdateVersion, setDismissedUpdateVersion] = useState<string | null>(null);
  const [soundEnabled, setSoundEnabledState] = useState(true);
  const [telemetryEnabled, setTelemetryEnabledState] = useState(true);
  const [pairedDevices, setPairedDevices] = useState<PairedDeviceEntry[]>([]);
  const [deviceOnlineMap, setDeviceOnlineMap] = useState<Record<string, boolean>>({});
  const [remoteDrives, setRemoteDrives] = useState<RemoteDriveItem[]>([]);
  const [drivesRefreshing, setDrivesRefreshing] = useState(false);
  const [drivesError, setDrivesError] = useState<string | null>(null);
  const [syncedAccounts, setSyncedAccounts] = useState<ConnectedCloudAccount[]>([]);
  const [vaultVerifier, setVaultVerifierState] = useState<VaultVerifier | null>(null);
  const [vaultItems, setVaultItems] = useState<EncryptedVaultItem[]>([]);
  const [shares, setShares] = useState<MonitoredShareLink[]>([]);
  const [cacheFolderLabel, setCacheFolderLabelState] = useState('Internal App Cache');
  const [tempCacheBytes, setTempCacheBytes] = useState(0);
  const [bandwidthSentBytes, setBandwidthSentBytes] = useState(0);
  const [bandwidthReceivedBytes, setBandwidthReceivedBytes] = useState(0);
  const [publicStats, setPublicStats] = useState<PublicAppStats>({
    totalInstalls: null,
    active30d: null,
    githubDownloads: null,
  });

  useEffect(() => {
    AsyncStorage.getItem(STORAGE_KEY)
      .then(async (raw) => {
        if (raw) {
          const d = JSON.parse(raw);
          setOnboardingDone(Boolean(d.onboardingDone));
          if (typeof d.userName === 'string') setUserNameState(d.userName);
          if (typeof d.privacyAccepted === 'boolean') setPrivacyAcceptedState(d.privacyAccepted);
          if (typeof d.notificationsEnabled === 'boolean') setNotificationsEnabledState(d.notificationsEnabled);
          if (typeof d.dismissedUpdateVersion === 'string') setDismissedUpdateVersion(d.dismissedUpdateVersion);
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
        vaultVerifier,
        vaultItems,
        shares,
        cacheFolderLabel,
        tempCacheBytes,
        bandwidthSentBytes,
        bandwidthReceivedBytes,
      })
    ).catch(() => {});
  }, [
    bandwidthReceivedBytes,
    bandwidthSentBytes,
    cacheFolderLabel,
    dismissedUpdateVersion,
    hydrated,
    notificationsEnabled,
    onboardingDone,
    pairedDevices,
    privacyAccepted,
    shares,
    soundEnabled,
    telemetryEnabled,
    tempCacheBytes,
    userName,
    vaultItems,
    vaultVerifier,
  ]);

  const refreshRemoteDrives = useCallback(async () => {
    if (pairedDevices.length === 0) {
      setRemoteDrives([]);
      setDeviceOnlineMap({});
      setDrivesError(null);
      return;
    }
    setDrivesRefreshing(true);
    setDrivesError(null);
    const nextDrives: RemoteDriveItem[] = [];
    const nextOnline: Record<string, boolean> = {};
    let lastErr: string | null = null;
    for (const dev of pairedDevices) {
      const token = await getDeviceToken(dev.id);
      if (!token) {
        nextOnline[dev.id] = false;
        lastErr = `Missing secure token for ${dev.name}. Please pair again.`;
        continue;
      }
      const client = new CompanionApiClient({ endpoint: dev.endpoint, bearerToken: token, timeoutMs: 6000 });
      try {
        const res = await client.listDrives();
        nextOnline[dev.id] = true;
        for (const d of res.drives ?? []) {
          nextDrives.push({
            ...d,
            deviceId: dev.id,
            deviceName: dev.name,
            endpoint: dev.endpoint,
          });
        }
      } catch (err) {
        nextOnline[dev.id] = false;
        lastErr = `${dev.name} offline (${err instanceof Error ? err.message : 'unreachable'})`;
      }
    }
    setDeviceOnlineMap(nextOnline);
    setRemoteDrives(nextDrives);
    setDrivesError(nextDrives.length === 0 ? lastErr : null);
    setDrivesRefreshing(false);
  }, [pairedDevices]);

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
      let dlCount: number | null = null;
      if (Array.isArray(rData)) {
        dlCount = rData.reduce(
          (sum: number, rel: { assets?: Array<{ download_count?: number }> }) =>
            sum + (rel.assets ?? []).reduce((a: number, ast) => a + Number(ast.download_count || 0), 0),
          0
        );
      }
      setPublicStats({
        totalInstalls: typeof sData?.total_installs === 'number' ? sData.total_installs : null,
        active30d: typeof sData?.active_30d === 'number' ? sData.active_30d : null,
        githubDownloads: dlCount,
      });
    });
  }, []);

  useEffect(() => {
    refreshPublicStats();
  }, [refreshPublicStats]);

  useEffect(() => {
    if (!hydrated) return;
    const appVer = Constants.expoConfig?.version ?? '2.2.3';
    sendAnonymousUsagePing(appVer, telemetryEnabled).catch(() => {});
  }, [hydrated, telemetryEnabled]);

  useEffect(() => {
    if (!hydrated) return;
    const appVer = Constants.expoConfig?.version ?? '2.2.3';
    let cancelled = false;
    checkForAppUpdate(appVer)
      .then((res) => {
        if (!cancelled && res.hasUpdate) {
          setAvailableUpdate(res);
        }
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [hydrated]);

  const completeRealPairing = useCallback(
    async (
      device: PairedDeviceEntry,
      bearerToken: string,
      drives: CompanionDrive[],
      syncedAccountsJson?: string
    ) => {
      await saveDeviceToken(device.id, bearerToken);
      if (syncedAccountsJson) {
        await saveSyncedAccounts(device.id, syncedAccountsJson);
        try {
          const parsed = JSON.parse(syncedAccountsJson);
          if (Array.isArray(parsed)) {
            const mapped: ConnectedCloudAccount[] = parsed
              .filter((a) => a && a.Id)
              .map((a) => ({
                id: String(a.Id),
                providerId: String(a.ProviderId || 'cloud'),
                displayName: String(a.DisplayName || a.Id),
                sourceDeviceId: device.id,
                totalBytes: Number(a.TotalBytes || 0),
                usedBytes: Number(a.UsedBytes || 0),
                addedAtUtc: device.pairedAtUtc,
              }));
            setSyncedAccounts((prev) => [
              ...mapped,
              ...prev.filter((x) => x.sourceDeviceId !== device.id),
            ]);
          }
        } catch {
          // Non-fatal
        }
      }
      setPairedDevices((prev) => [device, ...prev.filter((x) => x.id !== device.id)]);
      setDeviceOnlineMap((prev) => ({ ...prev, [device.id]: true }));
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
      return { ok: true, message: serverMsg };
    },
    [pairedDevices]
  );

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
      remoteDrives,
      drivesRefreshing,
      drivesError,
      refreshRemoteDrives,
      syncedAccounts,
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
      clearMobileCache: () => setTempCacheBytes(0),
      bandwidthSentBytes,
      bandwidthReceivedBytes,
      recordBandwidth: (sent, received) => {
        setBandwidthSentBytes((b) => b + sent);
        setBandwidthReceivedBytes((b) => b + received);
      },
      publicStats,
      refreshPublicStats,
    }),
    [
      availableUpdate,
      bandwidthReceivedBytes,
      bandwidthSentBytes,
      cacheFolderLabel,
      completeRealPairing,
      deviceOnlineMap,
      dismissedUpdateVersion,
      drivesError,
      drivesRefreshing,
      hydrated,
      notificationsEnabled,
      onboardingDone,
      pairedDevices,
      privacyAccepted,
      publicStats,
      refreshPublicStats,
      refreshRemoteDrives,
      remoteDrives,
      revokePairedDevice,
      shares,
      soundEnabled,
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
