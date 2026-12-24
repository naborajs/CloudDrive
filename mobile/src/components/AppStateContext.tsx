import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { EncryptedVaultItem, VaultVerifier } from '../lib/vault';
import { setSoundEffectsEnabled } from '../lib/sfx';
import { sendAnonymousUsagePing } from '../lib/telemetry';
import Constants from 'expo-constants';
import { checkForAppUpdate, UpdateCheckResult } from '../lib/updateChecker';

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
  totalBytes: number;
  usedBytes: number;
  addedAtUtc: string;
}

export interface UserFileEntry {
  id: string;
  name: string;
  provider: string;
  sizeBytes: number;
  isDir: boolean;
  cachedLocally: boolean;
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
  addPairedDevice: (d: PairedDeviceEntry) => void;
  revokePairedDevice: (id: string) => void;
  accounts: ConnectedCloudAccount[];
  addAccount: (a: ConnectedCloudAccount) => void;
  removeAccount: (id: string) => void;
  files: UserFileEntry[];
  addFile: (f: UserFileEntry) => void;
  markFileCached: (id: string) => void;
  vaultVerifier: VaultVerifier | null;
  setVaultVerifier: (v: VaultVerifier | null) => void;
  vaultItems: EncryptedVaultItem[];
  addVaultItem: (item: EncryptedVaultItem) => void;
  shares: MonitoredShareLink[];
  createShare: (fileName: string, provider: string, ttlHours?: number) => MonitoredShareLink;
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

const STORAGE_KEY = 'nscd_mobile_state_v2';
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
  const [accounts, setAccounts] = useState<ConnectedCloudAccount[]>([]);
  const [files, setFiles] = useState<UserFileEntry[]>([]);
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
      .then((raw) => {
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
          if (Array.isArray(d.pairedDevices)) setPairedDevices(d.pairedDevices);
          if (Array.isArray(d.accounts)) setAccounts(d.accounts);
          if (Array.isArray(d.files)) setFiles(d.files);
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
        accounts,
        files,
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
    accounts,
    bandwidthReceivedBytes,
    bandwidthSentBytes,
    cacheFolderLabel,
    dismissedUpdateVersion,
    files,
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
    const appVer = Constants.expoConfig?.version ?? '2.2.2';
    sendAnonymousUsagePing(appVer, telemetryEnabled).catch(() => {});
  }, [hydrated, telemetryEnabled]);

  useEffect(() => {
    if (!hydrated) return;
    const appVer = Constants.expoConfig?.version ?? '2.2.2';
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
      addPairedDevice: (d) =>
        setPairedDevices((prev) => [d, ...prev.filter((x) => x.id !== d.id)]),
      revokePairedDevice: (id) =>
        setPairedDevices((prev) => prev.filter((x) => x.id !== id)),
      accounts,
      addAccount: (a) =>
        setAccounts((prev) => [a, ...prev.filter((x) => x.id !== a.id)]),
      removeAccount: (id) =>
        setAccounts((prev) => prev.filter((x) => x.id !== id)),
      files,
      addFile: (f) => setFiles((prev) => [f, ...prev]),
      markFileCached: (id) =>
        setFiles((prev) =>
          prev.map((f) => {
            if (f.id === id && !f.cachedLocally) {
              setTempCacheBytes((b) => b + Math.max(4096, f.sizeBytes));
              setBandwidthReceivedBytes((b) => b + Math.max(4096, f.sizeBytes));
              return { ...f, cachedLocally: true };
            }
            return f;
          })
        ),
      vaultVerifier,
      setVaultVerifier: setVaultVerifierState,
      vaultItems,
      addVaultItem: (item) => setVaultItems((prev) => [item, ...prev]),
      shares,
      createShare: (fileName, provider, ttlHours = 24) => {
        const id = `sh-${Date.now().toString(36)}`;
        const link: MonitoredShareLink = {
          id,
          fileName,
          provider,
          url: `https://share.nsclouddrive.local/${id}`,
          expiresAtUtc: new Date(Date.now() + ttlHours * 3600 * 1000).toISOString(),
          views: 0,
          downloads: 0,
          revoked: false,
        };
        setShares((prev) => [link, ...prev]);
        return link;
      },
      revokeShare: (id) =>
        setShares((prev) => prev.map((s) => (s.id === id ? { ...s, revoked: true } : s))),
      cacheFolderLabel,
      setCacheFolderLabel: setCacheFolderLabelState,
      tempCacheBytes,
      clearMobileCache: () => {
        setTempCacheBytes(0);
        setFiles((prev) => prev.map((f) => ({ ...f, cachedLocally: false })));
      },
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
      accounts,
      availableUpdate,
      bandwidthReceivedBytes,
      bandwidthSentBytes,
      cacheFolderLabel,
      dismissedUpdateVersion,
      files,
      hydrated,
      notificationsEnabled,
      onboardingDone,
      pairedDevices,
      privacyAccepted,
      publicStats,
      refreshPublicStats,
      shares,
      soundEnabled,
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
