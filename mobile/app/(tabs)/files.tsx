import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Linking,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useLocalSearchParams } from 'expo-router';
import { FlashList } from '@shopify/flash-list';
import { Image } from 'expo-image';
import * as DocumentPicker from 'expo-document-picker';
import * as FileSystem from 'expo-file-system/legacy';
import { File as ExpoFile } from 'expo-file-system';
import * as Crypto from 'expo-crypto';
import * as MediaLibrary from 'expo-media-library/legacy';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../../src/components/GlidingCaretInput';
import { MediaPreviewModal, PreviewTarget } from '../../src/components/MediaPreviewModal';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { ConnectedCloudAccount, RemoteDriveItem, useAppState } from '../../src/components/AppStateContext';
import { CompanionApiClient, CompanionFileEntry } from '../../src/lib/companionClient';
import { getDeviceToken, getStandaloneCredential, saveStandaloneCredential } from '../../src/lib/secureTokens';
import { getFileTypeBadge, getProviderBadge } from '../../src/lib/sourceBadges';
import {
  CachedFileEntry,
  clearAllCachedFiles,
  deleteCachedFile,
  DOWNLOAD_CACHE_SUBDIR,
  enforceCacheBudget,
  listCachedFiles,
  openLocalFileNative,
} from '../../src/lib/cacheManager';
import {
  getTeraBoxRequestHeaders,
  isAllowedDownloadHttpsUrl,
  listGoogleDriveFiles,
  listTeraBoxFiles,
  refreshGoogleAccessToken,
  StandaloneFileEntry,
  StandaloneGoogleSecret,
  StandaloneTeraBoxSecret,
} from '../../src/lib/standaloneClouds';
import {
  authenticateWithBiometrics,
  buildEncryptedVaultEntry,
  createVaultVerifier,
  isBiometricAvailable,
  verifyVaultPassword,
} from '../../src/lib/vault';
import { playSfx } from '../../src/lib/sfx';

const PHONE_SOURCE_ID = '__this_phone__';
const UPLOAD_CHUNK_BYTES = 512 * 1024;
type PhoneFilter = 'all' | 'photo' | 'video' | 'audio' | 'folders' | 'cached';

interface DisplayFileItem {
  key: string;
  name: string;
  isDir: boolean;
  sizeBytes?: number;
  subtitle: string;
  badge: string;
  uri?: string;
  mediaType?: MediaLibrary.MediaTypeValue;
  modifiedLabel?: string;
  rawPhone?: MediaLibrary.Asset;
  rawRemote?: CompanionFileEntry;
  rawStandalone?: StandaloneFileEntry;
  rawCached?: CachedFileEntry;
  safUri?: string;
}

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

function formatDuration(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) return '';
  const total = Math.round(seconds);
  const mins = Math.floor(total / 60);
  const secs = total % 60;
  return `${mins}:${secs.toString().padStart(2, '0')}`;
}

function joinRelPath(base: string, name: string): string {
  const cleanBase = base.replace(/^\/+|\/+$/g, '');
  const cleanName = name.replace(/^\/+|\/+$/g, '');
  return cleanBase ? `${cleanBase}/${cleanName}` : cleanName;
}

function parentRelPath(p: string): string {
  const clean = p.replace(/^\/+|\/+$/g, '');
  const idx = clean.lastIndexOf('/');
  return idx === -1 ? '' : clean.slice(0, idx);
}

function safeCacheName(name: string): string {
  return name.replace(/[^A-Za-z0-9._-]/g, '_') || 'download.bin';
}

function bytesToHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function driveSourceKey(d: { deviceId: string; id: string }): string {
  return `${d.deviceId}:${d.id}`;
}

export default function FilesScreen() {
  const { theme } = useAppTheme();
  const {
    remoteDrives,
    standaloneAccounts,
    vaultVerifier,
    setVaultVerifier,
    vaultItems,
    addVaultItem,
    maxCacheBytes,
    refreshCacheStats,
    recordBandwidth,
  } = useAppState();
  const params = useLocalSearchParams<{ driveId?: string; deviceId?: string; standaloneId?: string }>();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const isDark = theme.polarity === 'dark';

  const findMatchingDrive = useCallback(
    (driveId: string, deviceId: string): RemoteDriveItem | undefined => {
      if (!driveId) return undefined;
      if (deviceId) {
        return remoteDrives.find((d) => d.deviceId === deviceId && d.id === driveId);
      }
      return remoteDrives.find((d) => d.id === driveId);
    },
    [remoteDrives]
  );

  const [selectedSourceKey, setSelectedSourceKey] = useState<string>(() => {
    const reqStandalone = typeof params.standaloneId === 'string' ? params.standaloneId : '';
    if (reqStandalone) return `sa:${reqStandalone}`;
    const requestedDrive = typeof params.driveId === 'string' ? params.driveId : '';
    const requestedDevice = typeof params.deviceId === 'string' ? params.deviceId : '';
    const match = findMatchingDrive(requestedDrive, requestedDevice);
    return match ? driveSourceKey(match) : PHONE_SOURCE_ID;
  });

  const lastParamRef = useRef<string>('');
  const saReqSeqRef = useRef<number>(0);

  // Auto-select drive passed from Drives tab without stealing focus on unrelated account edits
  useEffect(() => {
    const reqStandalone = typeof params.standaloneId === 'string' ? params.standaloneId : '';
    const requestedDrive = typeof params.driveId === 'string' ? params.driveId : '';
    const requestedDevice = typeof params.deviceId === 'string' ? params.deviceId : '';
    const sig = reqStandalone ? `sa:${reqStandalone}` : requestedDrive ? `${requestedDevice}:${requestedDrive}` : '';
    if (!sig || sig === lastParamRef.current) return;

    if (reqStandalone && standaloneAccounts.some((a) => a.id === reqStandalone)) {
      lastParamRef.current = sig;
      setSelectedSourceKey(`sa:${reqStandalone}`);
      setCurrentPath('');
      setSaFolderStack([]);
      return;
    }
    const match = findMatchingDrive(requestedDrive, requestedDevice);
    if (match) {
      lastParamRef.current = sig;
      setSelectedSourceKey(driveSourceKey(match));
      setCurrentPath('');
      setSaFolderStack([]);
    }
  }, [findMatchingDrive, params.deviceId, params.driveId, params.standaloneId, standaloneAccounts]);

  const activeStandalone: ConnectedCloudAccount | null = useMemo(() => {
    if (!selectedSourceKey.startsWith('sa:')) return null;
    const saId = selectedSourceKey.slice(3);
    return standaloneAccounts.find((a) => a.id === saId) ?? null;
  }, [selectedSourceKey, standaloneAccounts]);

  // Fallback to This Phone if selected remote drive disappears
  const activeDrive: RemoteDriveItem | null = useMemo(() => {
    if (selectedSourceKey === PHONE_SOURCE_ID || selectedSourceKey.startsWith('sa:')) return null;
    return remoteDrives.find((d) => driveSourceKey(d) === selectedSourceKey) ?? null;
  }, [remoteDrives, selectedSourceKey]);

  const activeDriveId = activeDrive?.id ?? null;
  const activeDriveDeviceId = activeDrive?.deviceId ?? null;
  const activeDriveEndpoint = activeDrive?.endpoint ?? null;
  const activeDriveName = activeDrive?.name ?? '';
  const activeDriveDeviceName = activeDrive?.deviceName ?? '';

  const isPhoneMode = activeDrive === null && activeStandalone === null;
  const [standaloneEntries, setStandaloneEntries] = useState<StandaloneFileEntry[]>([]);
  const [standaloneLoading, setStandaloneLoading] = useState(false);
  const [standaloneError, setStandaloneError] = useState<string | null>(null);
  const [saFolderStack, setSaFolderStack] = useState<Array<{ id: string; label: string }>>([]);

  const [query, setQuery] = useState('');
  const [gridView, setGridView] = useState(false);
  const [toast, setToast] = useState<string | null>(null);

  // Remote drive state
  const [currentPath, setCurrentPath] = useState('');
  const [remoteEntries, setRemoteEntries] = useState<CompanionFileEntry[]>([]);
  const [remoteLoading, setRemoteLoading] = useState(false);
  const [remoteError, setRemoteError] = useState<string | null>(null);
  const [busyAction, setBusyAction] = useState<string | null>(null);

  // This Phone MediaLibrary + ZArchiver folder + Smart Cache state
  const [phoneFilter, setPhoneFilter] = useState<PhoneFilter>('all');
  const [phonePermission, setPhonePermission] = useState<MediaLibrary.PermissionResponse | null>(null);
  const [phoneAssets, setPhoneAssets] = useState<MediaLibrary.Asset[]>([]);
  const [phoneLoading, setPhoneLoading] = useState(false);
  const [phoneError, setPhoneError] = useState<string | null>(null);
  const [previewTarget, setPreviewTarget] = useState<PreviewTarget | null>(null);
  const [cachedEntries, setCachedEntries] = useState<CachedFileEntry[]>([]);
  const [safDirUri, setSafDirUri] = useState<string | null>(null);
  const [safEntries, setSafEntries] = useState<Array<{ uri: string; name: string; isDir: boolean; sizeBytes: number }>>([]);

  // Personal Encrypted Vault state (Preview)
  const [vaultOpen, setVaultOpen] = useState(false);
  const [vaultUnlocked, setVaultUnlocked] = useState(false);
  const [vaultPassInput, setVaultPassInput] = useState('');
  const [vaultError, setVaultError] = useState('');
  const [vaultActivePass, setVaultActivePass] = useState('');

  const flashToast = useCallback((msg: string, durationMs = 3000) => {
    setToast(msg);
    setTimeout(() => {
      setToast((prev) => (prev === msg ? null : prev));
    }, durationMs);
  }, []);

  const loadPhoneAssets = useCallback(async (askPermission: boolean) => {
    setPhoneLoading(true);
    setPhoneError(null);
    try {
      const perm = askPermission
        ? await MediaLibrary.requestPermissionsAsync()
        : await MediaLibrary.getPermissionsAsync();
      setPhonePermission(perm);
      if (!perm.granted) {
        setPhoneAssets([]);
        return;
      }
      const page = await MediaLibrary.getAssetsAsync({
        first: 200,
        sortBy: [[MediaLibrary.SortBy.creationTime, false]],
        mediaType: [
          MediaLibrary.MediaType.photo,
          MediaLibrary.MediaType.video,
          MediaLibrary.MediaType.audio,
        ],
      });
      setPhoneAssets(page.assets ?? []);
    } catch (err) {
      setPhoneError(err instanceof Error ? err.message : 'Could not read device media library.');
    } finally {
      setPhoneLoading(false);
    }
  }, []);

  const loadCachedEntries = useCallback(async () => {
    const entries = await listCachedFiles();
    setCachedEntries(entries);
    refreshCacheStats().catch(() => {});
  }, [refreshCacheStats]);

  const browseDeviceFolder = useCallback(async () => {
    try {
      const perm = await FileSystem.StorageAccessFramework.requestDirectoryPermissionsAsync();
      if (!perm.granted || !perm.directoryUri) return;
      setSafDirUri(perm.directoryUri);
      setPhoneFilter('folders');
      const uris = await FileSystem.StorageAccessFramework.readDirectoryAsync(perm.directoryUri);
      const mapped = uris.map((u) => {
        const decoded = decodeURIComponent(u);
        const rawName = decoded.split('/').pop()?.split(':').pop() || 'item';
        const hasExt = /\.[A-Za-z0-9]{1,8}$/.test(rawName);
        return { uri: u, name: rawName, isDir: !hasExt, sizeBytes: 0 };
      });
      mapped.sort((a, b) => (a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name)));
      setSafEntries(mapped);
    } catch (err) {
      setPhoneError(err instanceof Error ? err.message : 'Could not open device folder.');
    }
  }, []);

  const loadRemoteFiles = useCallback(async (drive: RemoteDriveItem, relPath: string) => {
    setRemoteLoading(true);
    setRemoteError(null);
    try {
      const token = await getDeviceToken(drive.deviceId);
      if (!token) {
        setRemoteEntries([]);
        setRemoteError(`Missing secure token for ${drive.deviceName}. Please pair again.`);
        return;
      }
      const client = new CompanionApiClient({ endpoint: drive.endpoint, bearerToken: token });
      const res = await client.listFiles(drive.id, relPath);
      const sorted = [...(res.entries ?? [])].sort((a, b) => {
        if (a.isDir !== b.isDir) return a.isDir ? -1 : 1;
        return a.name.localeCompare(b.name);
      });
      setRemoteEntries(sorted);
    } catch (err) {
      setRemoteEntries([]);
      setRemoteError(err instanceof Error ? err.message : 'Could not list files from PC.');
    } finally {
      setRemoteLoading(false);
    }
  }, []);

  const resolveFreshGoogleSecret = useCallback(async (accId: string, raw: string): Promise<StandaloneGoogleSecret> => {
    let secret = JSON.parse(raw) as StandaloneGoogleSecret;
    if (secret.expiresAtMs && secret.expiresAtMs < Date.now() + 60_000 && secret.refreshToken && secret.clientId) {
      secret = await refreshGoogleAccessToken(secret);
      await saveStandaloneCredential(accId, JSON.stringify(secret));
    }
    return secret;
  }, []);

  const loadStandaloneFiles = useCallback(async (acc: ConnectedCloudAccount, targetId: string) => {
    const seq = ++saReqSeqRef.current;
    setStandaloneLoading(true);
    setStandaloneError(null);
    try {
      const raw = await getStandaloneCredential(acc.id);
      if (seq !== saReqSeqRef.current) return;
      if (!raw) throw new Error(`Credentials missing for ${acc.displayName}. Please reconnect.`);
      if (acc.providerId === 'gdrive') {
        const secret = await resolveFreshGoogleSecret(acc.id, raw);
        const entries = await listGoogleDriveFiles(secret.accessToken, targetId || 'root');
        if (seq !== saReqSeqRef.current) return;
        setStandaloneEntries(entries);
      } else if (acc.providerId === 'terabox') {
        const secret = JSON.parse(raw) as StandaloneTeraBoxSecret;
        const entries = await listTeraBoxFiles(secret, targetId || '/');
        if (seq !== saReqSeqRef.current) return;
        setStandaloneEntries(entries);
      } else {
        setStandaloneEntries([]);
        setStandaloneError(`Direct browsing for ${acc.providerId.toUpperCase()} is not enabled yet.`);
      }
    } catch (err) {
      if (seq !== saReqSeqRef.current) return;
      setStandaloneEntries([]);
      setStandaloneError(err instanceof Error ? err.message : `Could not load ${acc.displayName}.`);
    } finally {
      if (seq === saReqSeqRef.current) {
        setStandaloneLoading(false);
      }
    }
  }, [resolveFreshGoogleSecret]);

  // Load device media & cache stats when This Phone tab is active
  useEffect(() => {
    if (isPhoneMode) {
      if (phoneFilter === 'cached') {
        loadCachedEntries().catch(() => {});
      } else if (phoneFilter !== 'folders') {
        loadPhoneAssets(false).catch(() => {});
      }
    }
  }, [isPhoneMode, loadCachedEntries, loadPhoneAssets, phoneFilter]);

  // Load standalone cloud files when a standalone source is active
  useEffect(() => {
    if (activeStandalone) {
      const curTarget = saFolderStack.length > 0 ? saFolderStack[saFolderStack.length - 1].id : '';
      loadStandaloneFiles(activeStandalone, curTarget).catch(() => {});
    }
  }, [activeStandalone, loadStandaloneFiles, saFolderStack]);

  // Load remote directory when active drive identity or path changes
  useEffect(() => {
    if (activeDriveId && activeDriveDeviceId && activeDriveEndpoint) {
      loadRemoteFiles(
        {
          id: activeDriveId,
          deviceId: activeDriveDeviceId,
          endpoint: activeDriveEndpoint,
          deviceName: activeDriveDeviceName,
          name: activeDriveName,
          provider: activeDrive?.provider ?? '',
          totalBytes: activeDrive?.totalBytes ?? 0,
          usedBytes: activeDrive?.usedBytes ?? 0,
          freeBytes: activeDrive?.freeBytes ?? 0,
          online: activeDrive?.online ?? true,
        },
        currentPath
      ).catch(() => {});
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDriveDeviceId, activeDriveEndpoint, activeDriveId, currentPath, loadRemoteFiles]);

  const selectSource = (key: string) => {
    if (key === selectedSourceKey) return;
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setSelectedSourceKey(key);
    setCurrentPath('');
    setSaFolderStack([]);
    setRemoteError(null);
    setStandaloneError(null);
    setPhoneError(null);
  };

  const displayItems: DisplayFileItem[] = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (activeStandalone) {
      return standaloneEntries
        .filter((e) => !q || e.name.toLowerCase().includes(q))
        .map((e) => {
          const ext = e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase();
          const modDate = e.modifiedUtc ? new Date(e.modifiedUtc) : null;
          const modLabel =
            modDate && !Number.isNaN(modDate.getTime()) ? modDate.toLocaleDateString() : undefined;
          return {
            key: `sa:${activeStandalone.id}:${e.id}:${e.name}`,
            name: e.name,
            isDir: e.isDir,
            sizeBytes: e.sizeBytes,
            subtitle: e.isDir
              ? 'Folder'
              : [formatBytes(e.sizeBytes), modLabel].filter(Boolean).join(' · '),
            badge: ext,
            modifiedLabel: modLabel,
            rawStandalone: e,
          };
        });
    }
    if (isPhoneMode) {
      if (phoneFilter === 'cached') {
        return cachedEntries
          .filter((e) => !q || e.name.toLowerCase().includes(q))
          .map((e) => ({
            key: `cache:${e.uri}`,
            name: e.name,
            isDir: false,
            sizeBytes: e.sizeBytes,
            subtitle: `Cached · ${formatBytes(e.sizeBytes)}`,
            badge: (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
            uri: e.uri,
            rawCached: e,
          }));
      }
      if (phoneFilter === 'folders') {
        return safEntries
          .filter((e) => !q || e.name.toLowerCase().includes(q))
          .map((e) => ({
            key: `saf:${e.uri}`,
            name: e.name,
            isDir: e.isDir,
            subtitle: e.isDir ? 'Folder' : 'Device file (tap to open)',
            badge: e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
            safUri: e.uri,
          }));
      }
      return phoneAssets
        .filter((a) => {
          if (phoneFilter === 'photo' && a.mediaType !== MediaLibrary.MediaType.photo) return false;
          if (phoneFilter === 'video' && a.mediaType !== MediaLibrary.MediaType.video) return false;
          if (phoneFilter === 'audio' && a.mediaType !== MediaLibrary.MediaType.audio) return false;
          return !q || a.filename.toLowerCase().includes(q) || a.mediaType.toLowerCase().includes(q);
        })
        .map((a) => {
          const ext = (a.filename.split('.').pop() || a.mediaType || 'FILE').slice(0, 4).toUpperCase();
          const dur = formatDuration(a.duration);
          const dims = a.width > 0 && a.height > 0 ? `${a.width}×${a.height}` : '';
          const typeLabel = a.mediaType.toUpperCase();
          const subtitle = [typeLabel, dur || dims].filter(Boolean).join(' · ');
          return {
            key: `phone:${a.id}`,
            name: a.filename,
            isDir: false,
            subtitle: subtitle || 'Device media',
            badge: ext,
            uri: a.uri,
            mediaType: a.mediaType,
            rawPhone: a,
          };
        });
    }

    return remoteEntries
      .filter((e) => !q || e.name.toLowerCase().includes(q))
      .map((e) => {
        const ext = e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase();
        const modDate = e.modifiedUtc ? new Date(e.modifiedUtc) : null;
        const modLabel =
          modDate && !Number.isNaN(modDate.getTime()) ? modDate.toLocaleDateString() : undefined;
        return {
          key: `remote:${currentPath}/${e.name}`,
          name: e.name,
          isDir: e.isDir,
          sizeBytes: e.sizeBytes,
          subtitle: e.isDir
            ? 'Folder'
            : [formatBytes(e.sizeBytes), modLabel].filter(Boolean).join(' · '),
          badge: ext,
          modifiedLabel: modLabel,
          rawRemote: e,
        };
      });
  }, [activeStandalone, cachedEntries, currentPath, isPhoneMode, phoneAssets, phoneFilter, query, remoteEntries, safEntries, standaloneEntries]);

  const handleDownloadRemoteFile = async (drive: RemoteDriveItem, entry: CompanionFileEntry) => {
    if (busyAction) return;
    const cacheRoot = FileSystem.cacheDirectory;
    if (!cacheRoot) {
      playSfx('error');
      flashToast('App cache directory is unavailable.');
      return;
    }

    playSfx('tap');
    setBusyAction(`Downloading ${entry.name}...`);
    const dirUri = `${cacheRoot}${DOWNLOAD_CACHE_SUBDIR}/`;
    const destUri = `${dirUri}${safeCacheName(entry.name)}`;

    try {
      const token = await getDeviceToken(drive.deviceId);
      if (!token) {
        throw new Error(`Missing secure token for ${drive.deviceName}.`);
      }
      await FileSystem.makeDirectoryAsync(dirUri, { intermediates: true });
      const client = new CompanionApiClient({ endpoint: drive.endpoint, bearerToken: token });
      const fullPath = joinRelPath(currentPath, entry.name);
      const resumable = FileSystem.createDownloadResumable(
        client.downloadUrl(drive.id, fullPath),
        destUri,
        { headers: client.getAuthHeaders() },
        (prog) => {
          if (prog.totalBytesExpectedToWrite > 0) {
            const pct = Math.min(100, Math.round((prog.totalBytesWritten / prog.totalBytesExpectedToWrite) * 100));
            setBusyAction(`Downloading ${entry.name} (${pct}%)...`);
          }
        }
      );
      const result = await resumable.downloadAsync();
      if (!result || result.status < 200 || result.status >= 300) {
        await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
        throw new Error(`Download failed (HTTP ${result?.status ?? 0}).`);
      }
      const dlInfo = await FileSystem.getInfoAsync(destUri);
      const savedSize = dlInfo.exists && typeof dlInfo.size === 'number' ? dlInfo.size : entry.sizeBytes;
      recordBandwidth(0, savedSize);
      const pruned = await enforceCacheBudget(maxCacheBytes);
      refreshCacheStats().catch(() => {});
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      flashToast(
        pruned.evictedCount > 0
          ? `Cached ${entry.name} (auto-cleaned ${pruned.evictedCount} old file(s))`
          : `Saved to cache: ${entry.name} (tap to open/play)`,
        4000
      );
      setPreviewTarget({ name: entry.name, uri: destUri, sizeLabel: formatBytes(savedSize), canDelete: true });
    } catch (err) {
      await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
      playSfx('error');
      flashToast(err instanceof Error ? err.message : `Failed to download ${entry.name}.`, 4500);
    } finally {
      setBusyAction(null);
    }
  };

  const handleDownloadStandaloneFile = async (acc: ConnectedCloudAccount, entry: StandaloneFileEntry) => {
    if (busyAction || !entry.downloadUrl) {
      if (!entry.downloadUrl) flashToast('No direct download URL available for this file.');
      return;
    }
    if (!isAllowedDownloadHttpsUrl(entry.downloadUrl)) {
      playSfx('error');
      flashToast('Refused insecure non-HTTPS download URL.');
      return;
    }
    const cacheRoot = FileSystem.cacheDirectory;
    if (!cacheRoot) {
      flashToast('App cache directory is unavailable.');
      return;
    }
    playSfx('tap');
    setBusyAction(`Downloading ${entry.name}...`);
    const dirUri = `${cacheRoot}${DOWNLOAD_CACHE_SUBDIR}/`;
    const destUri = `${dirUri}${safeCacheName(entry.name)}`;
    try {
      const raw = await getStandaloneCredential(acc.id);
      if (!raw) throw new Error(`Credentials missing for ${acc.displayName}.`);
      let headers: Record<string, string> = {};
      if (acc.providerId === 'gdrive') {
        const secret = await resolveFreshGoogleSecret(acc.id, raw);
        headers = { Authorization: `Bearer ${secret.accessToken}` };
      } else if (acc.providerId === 'terabox') {
        const secret = JSON.parse(raw) as StandaloneTeraBoxSecret;
        headers = getTeraBoxRequestHeaders(secret.cookie, secret.baseUrl);
      }
      await FileSystem.makeDirectoryAsync(dirUri, { intermediates: true });
      const dl = FileSystem.createDownloadResumable(entry.downloadUrl, destUri, { headers });
      const result = await dl.downloadAsync();
      if (!result || result.status < 200 || result.status >= 300) {
        await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
        throw new Error(`Download failed (HTTP ${result?.status ?? 0}).`);
      }
      const dlInfo = await FileSystem.getInfoAsync(destUri);
      const savedSize = dlInfo.exists && typeof dlInfo.size === 'number' ? dlInfo.size : entry.sizeBytes;
      recordBandwidth(0, savedSize);
      const pruned = await enforceCacheBudget(maxCacheBytes);
      refreshCacheStats().catch(() => {});
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      flashToast(
        pruned.evictedCount > 0
          ? `Cached ${entry.name} (auto-cleaned ${pruned.evictedCount} old file(s))`
          : `Saved to cache: ${entry.name}`,
        4000
      );
      setPreviewTarget({ name: entry.name, uri: destUri, sizeLabel: formatBytes(savedSize), canDelete: true });
    } catch (err) {
      await FileSystem.deleteAsync(destUri, { idempotent: true }).catch(() => {});
      playSfx('error');
      flashToast(err instanceof Error ? err.message : `Failed to download ${entry.name}.`, 4500);
    } finally {
      setBusyAction(null);
    }
  };

  const handleItemPress = (item: DisplayFileItem) => {
    if (item.rawCached) {
      playSfx('tap');
      setPreviewTarget({
        name: item.rawCached.name,
        uri: item.rawCached.uri,
        sizeLabel: formatBytes(item.rawCached.sizeBytes),
        subtitle: 'Cached on device',
        canDelete: true,
      });
      return;
    }
    if (item.safUri) {
      playSfx('tap');
      if (item.isDir) {
        browseDeviceFolder().catch(() => {});
      } else {
        openLocalFileNative(item.safUri, item.name).then((r) => {
          if (!r.ok) flashToast(r.error || 'No compatible viewer found.');
        });
      }
      return;
    }
    if (item.rawPhone) {
      playSfx('tap');
      setPreviewTarget({
        name: item.rawPhone.filename,
        uri: item.rawPhone.uri,
        subtitle: [
          item.rawPhone.mediaType.toUpperCase(),
          item.rawPhone.width > 0 && item.rawPhone.height > 0 ? `${item.rawPhone.width}×${item.rawPhone.height}` : '',
          formatDuration(item.rawPhone.duration),
        ]
          .filter(Boolean)
          .join(' · '),
      });
      return;
    }
    if (activeStandalone && item.rawStandalone) {
      if (item.isDir) {
        playSfx('tap');
        setSaFolderStack((prev) => [...prev, { id: item.rawStandalone!.id, label: item.name }]);
        return;
      }
      handleDownloadStandaloneFile(activeStandalone, item.rawStandalone).catch(() => {});
      return;
    }
    if (!activeDrive || !item.rawRemote) return;
    if (item.isDir) {
      playSfx('tap');
      setCurrentPath((prev) => joinRelPath(prev, item.name));
      return;
    }
    handleDownloadRemoteFile(activeDrive, item.rawRemote).catch(() => {});
  };

  const handleUpload = async () => {
    if (busyAction) return;
    playSfx('tap');

    if (!activeDrive) {
      flashToast(
        remoteDrives.length > 0
          ? 'Select a PC drive tab above to upload files.'
          : 'Pair a PC first to upload files to your drives.',
        3500
      );
      return;
    }

    try {
      const res = await DocumentPicker.getDocumentAsync({ copyToCacheDirectory: true });
      if (res.canceled || !res.assets || res.assets.length === 0) return;
      const asset = res.assets[0];
      setBusyAction(`Preparing ${asset.name}...`);

      const token = await getDeviceToken(activeDrive.deviceId);
      if (!token) {
        throw new Error(`Missing secure token for ${activeDrive.deviceName}.`);
      }

      const fileBytes = await new ExpoFile(asset.uri).bytes();
      const digestBuf = await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, fileBytes);
      const sha256Hex = bytesToHex(digestBuf);
      const remoteRelPath = joinRelPath(currentPath, asset.name);

      const client = new CompanionApiClient({
        endpoint: activeDrive.endpoint,
        bearerToken: token,
        timeoutMs: 30000,
      });

      const { uploadId } = await client.initUpload(
        activeDrive.id,
        remoteRelPath,
        fileBytes.byteLength,
        sha256Hex
      );

      let offset = 0;
      while (offset < fileBytes.byteLength) {
        const end = Math.min(offset + UPLOAD_CHUNK_BYTES, fileBytes.byteLength);
        const chunk = fileBytes.subarray(offset, end);
        const pct = Math.min(99, Math.round((end / Math.max(1, fileBytes.byteLength)) * 100));
        setBusyAction(`Uploading ${asset.name} (${pct}%)...`);
        await client.uploadChunk(uploadId, offset, chunk);
        offset = end;
      }

      await client.completeUpload(uploadId);
      recordBandwidth(fileBytes.byteLength, 0);
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      flashToast(`Uploaded ${asset.name} (${formatBytes(fileBytes.byteLength)}).`, 4000);
      await loadRemoteFiles(activeDrive, currentPath);
    } catch (err) {
      playSfx('error');
      flashToast(err instanceof Error ? err.message : 'Upload failed.', 4500);
    } finally {
      setBusyAction(null);
    }
  };

  const openVault = async () => {
    playSfx('tap');
    setVaultError('');
    setVaultPassInput('');
    setVaultOpen(true);
    if (vaultVerifier && (await isBiometricAvailable())) {
      const ok = await authenticateWithBiometrics();
      if (ok) {
        setVaultUnlocked(true);
        playSfx('success');
      }
    }
  };

  const handleVaultUnlockOrSetup = async () => {
    try {
      setVaultError('');
      if (!vaultVerifier) {
        const created = await createVaultVerifier(vaultPassInput);
        setVaultVerifier(created);
        setVaultActivePass(vaultPassInput);
        setVaultUnlocked(true);
        playSfx('lock');
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      } else {
        const ok = await verifyVaultPassword(vaultPassInput, vaultVerifier);
        if (!ok) {
          playSfx('error');
          setVaultError('Incorrect vault password.');
          return;
        }
        setVaultActivePass(vaultPassInput);
        setVaultUnlocked(true);
        playSfx('success');
      }
    } catch (err) {
      playSfx('error');
      setVaultError(err instanceof Error ? err.message : 'Vault error.');
    }
  };

  const handleAddToVault = async () => {
    try {
      const res = await DocumentPicker.getDocumentAsync({ copyToCacheDirectory: true });
      if (res.canceled || !res.assets?.length) return;
      const a = res.assets[0];
      const entry = await buildEncryptedVaultEntry(a.name, Number(a.size ?? 0), 'local-vault-preview', vaultActivePass);
      addVaultItem(entry);
      playSfx('lock');
      flashToast(`Indexed ${a.name} in Vault (preview).`);
    } catch {
      playSfx('error');
    }
  };

  const isLoading = isPhoneMode ? phoneLoading : activeStandalone ? standaloneLoading : remoteLoading;
  const activeError = isPhoneMode ? phoneError : activeStandalone ? standaloneError : remoteError;
  const phoneNeedsPermission = isPhoneMode && phoneFilter !== 'cached' && phoneFilter !== 'folders' && !phoneLoading && !phonePermission?.granted;

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <View style={styles.titleRow}>
            <Text style={[styles.title, { color: c.foreground }]}>Files</Text>
            <View style={styles.toolbarActions}>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  if (isPhoneMode) {
                    if (phoneFilter === 'cached') {
                      loadCachedEntries().catch(() => {});
                    } else {
                      loadPhoneAssets(false).catch(() => {});
                    }
                  } else if (activeStandalone) {
                    const curTarget = saFolderStack.length > 0 ? saFolderStack[saFolderStack.length - 1].id : '';
                    loadStandaloneFiles(activeStandalone, curTarget).catch(() => {});
                  } else if (activeDrive) {
                    loadRemoteFiles(activeDrive, currentPath).catch(() => {});
                  }
                }}
                style={[styles.iconPill, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>Refresh</Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  setGridView((g) => !g);
                }}
                style={[styles.iconPill, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>
                  {gridView ? 'List' : 'Grid'}
                </Text>
              </Pressable>
              <Pressable
                disabled={Boolean(busyAction)}
                onPress={handleUpload}
                style={({ pressed }) => [
                  styles.uploadPill,
                  { backgroundColor: c.primary },
                  pressed && { transform: [{ scale: 0.95 }] },
                  busyAction && { opacity: 0.6 },
                ]}
              >
                <Text style={{ color: c.primaryForeground, fontSize: 12.5, fontWeight: '600' }}>↑ Upload</Text>
              </Pressable>
            </View>
          </View>

          <GlidingCaretInput
            theme={theme}
            value={query}
            onChangeText={setQuery}
            placeholder={
              isPhoneMode
                ? 'Search phone media...'
                : activeStandalone
                  ? `Search ${activeStandalone.displayName}...`
                  : `Search ${activeDrive?.name ?? 'drive'}...`
            }
            autoCapitalize="none"
            autoCorrect={false}
          />

          {/* Horizontal color-coded source selector pills */}
          <ScrollView
            horizontal
            showsHorizontalScrollIndicator={false}
            contentContainerStyle={styles.sourcePillsRow}
          >
            {(() => {
              const b = getProviderBadge('phone', isDark);
              return (
                <Pressable
                  onPress={() => selectSource(PHONE_SOURCE_ID)}
                  style={[
                    styles.sourcePill,
                    {
                      backgroundColor: isPhoneMode ? c.primary : b.bg,
                      borderColor: isPhoneMode ? 'transparent' : b.border,
                      flexDirection: 'row',
                      alignItems: 'center',
                      gap: 6,
                    },
                  ]}
                >
                  <View style={{ width: 7, height: 7, borderRadius: 3.5, backgroundColor: isPhoneMode ? c.primaryForeground : b.color }} />
                  <Text
                    style={{
                      color: isPhoneMode ? c.primaryForeground : c.foreground,
                      fontSize: 12,
                      fontWeight: '600',
                    }}
                  >
                    This Phone
                  </Text>
                </Pressable>
              );
            })()}
            {standaloneAccounts.map((acc) => {
              const key = `sa:${acc.id}`;
              const selected = selectedSourceKey === key;
              const b = getProviderBadge(acc.providerId, isDark);
              return (
                <Pressable
                  key={key}
                  onPress={() => selectSource(key)}
                  style={[
                    styles.sourcePill,
                    {
                      backgroundColor: selected ? b.color : b.bg,
                      borderColor: selected ? 'transparent' : b.border,
                      flexDirection: 'row',
                      alignItems: 'center',
                      gap: 6,
                    },
                  ]}
                >
                  <View style={{ width: 7, height: 7, borderRadius: 3.5, backgroundColor: selected ? '#FFFFFF' : b.color }} />
                  <Text
                    numberOfLines={1}
                    style={{
                      color: selected ? '#FFFFFF' : c.foreground,
                      fontSize: 12,
                      fontWeight: '600',
                    }}
                  >
                    {acc.displayName}
                  </Text>
                </Pressable>
              );
            })}
            {remoteDrives.map((d) => {
              const key = driveSourceKey(d);
              const selected = selectedSourceKey === key;
              const b = getProviderBadge(d.provider, isDark);
              return (
                <Pressable
                  key={key}
                  onPress={() => selectSource(key)}
                  style={[
                    styles.sourcePill,
                    {
                      backgroundColor: selected ? b.color : b.bg,
                      borderColor: selected ? 'transparent' : b.border,
                      flexDirection: 'row',
                      alignItems: 'center',
                      gap: 6,
                    },
                  ]}
                >
                  <View style={{ width: 7, height: 7, borderRadius: 3.5, backgroundColor: selected ? '#FFFFFF' : b.color }} />
                  <Text
                    numberOfLines={1}
                    style={{
                      color: selected ? '#FFFFFF' : c.foreground,
                      fontSize: 12,
                      fontWeight: '600',
                    }}
                  >
                    {d.name}
                  </Text>
                </Pressable>
              );
            })}
          </ScrollView>
        </LiquidGlassSurface>
      </View>

      {busyAction ? (
        <View style={[styles.toastBar, styles.busyRow, { backgroundColor: c.card, borderColor: c.primary }]}>
          <ActivityIndicator size="small" color={c.primary} />
          <Text numberOfLines={1} style={{ color: c.foreground, fontSize: 12.5, flex: 1 }}>
            {busyAction}
          </Text>
        </View>
      ) : null}

      {toast ? (
        <View style={[styles.toastBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Text style={{ color: c.foreground, fontSize: 12.5, lineHeight: 18 }}>{toast}</Text>
        </View>
      ) : null}

      {activeStandalone && saFolderStack.length > 0 ? (
        <View style={[styles.breadcrumbBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setSaFolderStack((prev) => prev.slice(0, -1));
            }}
            style={[styles.backBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
          >
            <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>← Back</Text>
          </Pressable>
          <Text numberOfLines={1} style={[styles.breadcrumbText, { color: c.mutedForeground }]}>
            {activeStandalone.displayName} / {saFolderStack.map((f) => f.label).join(' / ')}
          </Text>
        </View>
      ) : null}

      {activeDrive && currentPath ? (
        <View style={[styles.breadcrumbBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setCurrentPath((prev) => parentRelPath(prev));
            }}
            style={[styles.backBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
          >
            <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>← Back</Text>
          </Pressable>
          <Text numberOfLines={1} style={[styles.breadcrumbText, { color: c.mutedForeground }]}>
            {activeDrive.name} / {currentPath}
          </Text>
        </View>
      ) : null}

      {isPhoneMode ? (
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          style={{ maxHeight: 40, marginBottom: 6 }}
          contentContainerStyle={{ paddingHorizontal: 14, gap: 6, alignItems: 'center' }}
        >
          {([
            { id: 'all', label: 'All' },
            { id: 'photo', label: 'Photos' },
            { id: 'video', label: 'Videos' },
            { id: 'audio', label: 'Audio' },
            { id: 'folders', label: safDirUri ? 'Folder ✓' : 'Browse Folder' },
            { id: 'cached', label: `Cached (${cachedEntries.length})` },
          ] as Array<{ id: PhoneFilter; label: string }>).map((f) => {
            const active = phoneFilter === f.id;
            return (
              <Pressable
                key={f.id}
                onPress={() => {
                  playSfx('tap');
                  if (f.id === 'folders') {
                    browseDeviceFolder().catch(() => {});
                  } else {
                    setPhoneFilter(f.id);
                    if (f.id === 'cached') loadCachedEntries().catch(() => {});
                  }
                }}
                style={[
                  styles.sourcePill,
                  {
                    backgroundColor: active ? c.primary : c.card,
                    borderColor: active ? 'transparent' : c.border,
                    paddingVertical: 5,
                  },
                ]}
              >
                <Text style={{ color: active ? c.primaryForeground : c.foreground, fontSize: 11.5, fontWeight: '600' }}>
                  {f.label}
                </Text>
              </Pressable>
            );
          })}
          {phoneFilter === 'cached' && cachedEntries.length > 0 ? (
            <Pressable
              onPress={async () => {
                playSfx('lock');
                const freed = await clearAllCachedFiles();
                await loadCachedEntries();
                flashToast(`Cleared cache (${formatBytes(freed)} freed).`);
              }}
              style={[styles.sourcePill, { borderColor: c.destructive, backgroundColor: 'transparent', paddingVertical: 5 }]}
            >
              <Text style={{ color: c.destructive, fontSize: 11.5, fontWeight: '700' }}>Clear All</Text>
            </Pressable>
          ) : null}
        </ScrollView>
      ) : null}

      <FlashList
        key={gridView ? 'grid-2' : 'list-1'}
        numColumns={gridView ? 2 : 1}
        data={phoneNeedsPermission ? [] : displayItems}
        keyExtractor={(item) => item.key}
        contentContainerStyle={{ paddingHorizontal: 14, paddingBottom: insets.bottom + 104 }}
        ListHeaderComponent={
          <View>
            <Pressable
              onPress={openVault}
              style={({ pressed }) => [
                styles.vaultCard,
                { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                pressed && { transform: [{ scale: 0.98 }] },
              ]}
            >
              <View style={[styles.vaultIcon, { backgroundColor: c.secondary, borderColor: c.border }]}>
                <Text style={{ fontSize: 16 }}>🔒</Text>
              </View>
              <View style={styles.meta}>
                <Text style={[styles.name, { color: c.foreground }]}>Personal Vault (Preview)</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {vaultVerifier ? `Locked · ${vaultItems.length} encrypted file(s)` : 'Set password + fingerprint lock'}
                </Text>
              </View>
              <Text style={{ color: c.mutedForeground, fontSize: 13, fontWeight: '600' }}>Open</Text>
            </Pressable>

            {activeError ? (
              <View style={[styles.errorBox, { backgroundColor: c.card, borderColor: c.destructive, borderRadius: theme.radius.card }]}>
                <Text style={{ color: c.destructive, fontSize: 12.5, lineHeight: 18 }}>{activeError}</Text>
              </View>
            ) : null}

            {isLoading ? (
              <View style={styles.loadingRow}>
                <ActivityIndicator size="small" color={c.primary} />
                <Text style={{ color: c.mutedForeground, fontSize: 12.5 }}>
                  {isPhoneMode ? 'Loading phone media...' : `Loading ${activeDrive?.name ?? 'drive'}...`}
                </Text>
              </View>
            ) : null}
          </View>
        }
        ListEmptyComponent={
          isLoading ? null : phoneNeedsPermission ? (
            <View style={[styles.emptyBox, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
              <Text style={[styles.name, { color: c.foreground }]}>Allow storage access</Text>
              <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center', marginTop: 4 }]}>
                Grant permission to browse your real photos, videos, and audio stored on this phone.
              </Text>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  if (phonePermission && !phonePermission.canAskAgain) {
                    Linking.openSettings().catch(() => {});
                    return;
                  }
                  loadPhoneAssets(true).catch(() => {});
                }}
                style={({ pressed }) => [
                  styles.permBtn,
                  { backgroundColor: c.primary, borderRadius: 12 },
                  pressed && { transform: [{ scale: 0.96 }] },
                ]}
              >
                <Text style={{ color: c.primaryForeground, fontSize: 13, fontWeight: '600' }}>
                  {phonePermission && !phonePermission.canAskAgain
                    ? 'Open App Settings'
                    : 'Grant Storage Access'}
                </Text>
              </Pressable>
            </View>
          ) : (
            <View style={[styles.emptyBox, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
              <Text style={[styles.name, { color: c.foreground }]}>
                {isPhoneMode ? 'No media files found' : 'Folder is empty'}
              </Text>
              <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center', marginTop: 4 }]}>
                {query.trim()
                  ? 'No files match your search.'
                  : isPhoneMode
                    ? 'Take a photo or add media to your phone, or pair your PC to browse cloud drives.'
                    : 'Tap ↑ Upload to send a file to this folder.'}
              </Text>
            </View>
          )
        }
        renderItem={({ item }) => {
          const showThumb =
            Boolean(item.uri) &&
            (item.mediaType === MediaLibrary.MediaType.photo ||
              item.mediaType === MediaLibrary.MediaType.video);

          return (
            <Pressable
              onPress={() => handleItemPress(item)}
              style={({ pressed }) => [
                gridView ? styles.gridCard : styles.rowCard,
                { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                pressed && { transform: [{ scale: 0.98 }] },
              ]}
            >
              {showThumb ? (
                <Image
                  source={{ uri: item.uri }}
                  style={gridView ? styles.gridThumb : styles.listThumb}
                  contentFit="cover"
                />
              ) : (
                (() => {
                  const tb = getFileTypeBadge(item.name, item.isDir, isDark);
                  return (
                    <View style={[gridView ? styles.gridGlyph : styles.glyph, { backgroundColor: tb.bg, borderColor: c.border }]}>
                      <Text style={{ color: tb.color, fontSize: 10, fontWeight: '800' }}>
                        {tb.label}
                      </Text>
                    </View>
                  );
                })()
              )}
              <View style={styles.meta}>
                <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                  {item.name}
                </Text>
                <Text numberOfLines={1} style={[styles.sub, { color: c.mutedForeground }]}>
                  {item.subtitle}
                </Text>
              </View>
              {!gridView && !isPhoneMode ? (
                <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>
                  {item.isDir ? '›' : '↓'}
                </Text>
              ) : null}
            </Pressable>
          );
        }}
      />

      {/* Universal Media Preview & Audio/Video/File Player Modal */}
      <MediaPreviewModal
        target={previewTarget}
        onClose={() => setPreviewTarget(null)}
        onStatus={(m) => flashToast(m)}
        onDelete={
          previewTarget?.canDelete
            ? async () => {
                const uri = previewTarget.uri;
                await deleteCachedFile(uri);
                setPreviewTarget(null);
                await loadCachedEntries();
                flashToast('Removed from device cache.');
              }
            : undefined
        }
      />

      {/* Personal Encrypted Vault Modal (Preview) */}
      <Modal
        visible={vaultOpen}
        transparent
        animationType="fade"
        onRequestClose={() => {
          setVaultOpen(false);
          setVaultUnlocked(false);
          setVaultActivePass('');
        }}
      >
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Personal Vault (Preview)</Text>
            {!vaultUnlocked ? (
              <>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {vaultVerifier
                    ? 'Enter your vault password or use fingerprint to unlock.'
                    : 'Create an 8+ character password to lock your local Vault index (preview: full AES-256-GCM file encryption & cloud sync coming soon).'}
                </Text>
                <TextInput
                  value={vaultPassInput}
                  onChangeText={setVaultPassInput}
                  secureTextEntry
                  placeholder={vaultVerifier ? 'Vault password' : 'New password (min 8 chars)'}
                  placeholderTextColor={c.subtleForeground}
                  style={[styles.input, { backgroundColor: c.input, color: c.foreground, borderColor: c.border }]}
                />
                {vaultError ? <Text style={{ color: c.destructive, fontSize: 12 }}>{vaultError}</Text> : null}
                <View style={styles.modalActions}>
                  <Pressable
                    onPress={() => {
                      setVaultOpen(false);
                      setVaultUnlocked(false);
                      setVaultActivePass('');
                      setVaultPassInput('');
                      setVaultError('');
                    }}
                    style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
                  </Pressable>
                  <Pressable onPress={handleVaultUnlockOrSetup} style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}>
                    <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>
                      {vaultVerifier ? 'Unlock' : 'Create Vault'}
                    </Text>
                  </Pressable>
                </View>
              </>
            ) : (
              <>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  Unlocked · {vaultItems.length} item(s) · Preview index only
                </Text>
                {vaultItems.map((vi) => (
                  <View key={vi.id} style={[styles.vaultItemRow, { borderColor: c.border }]}>
                    <View style={{ flex: 1 }}>
                      <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>{vi.name}</Text>
                      <Text style={{ color: c.mutedForeground, fontSize: 11 }}>
                        Tag {vi.cipherPreviewHex.slice(0, 10)}... · {formatBytes(vi.sizeBytes)} (not yet uploaded)
                      </Text>
                    </View>
                  </View>
                ))}
                <View style={styles.modalActions}>
                  <Pressable onPress={handleAddToVault} style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}>
                    <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>+ Index File</Text>
                  </Pressable>
                  <Pressable
                    onPress={() => {
                      playSfx('lock');
                      setVaultUnlocked(false);
                      setVaultActivePass('');
                      setVaultOpen(false);
                    }}
                    style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600' }}>Lock</Text>
                  </Pressable>
                </View>
              </>
            )}
          </LiquidGlassSurface>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 10 },
  headerBody: { padding: 14, gap: 10 },
  titleRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  toolbarActions: { flexDirection: 'row', gap: 6 },
  iconPill: { minHeight: 34, paddingHorizontal: 10, borderRadius: 10, borderWidth: 1, justifyContent: 'center' },
  uploadPill: { minHeight: 34, paddingHorizontal: 12, borderRadius: 10, justifyContent: 'center' },
  sourcePillsRow: { flexDirection: 'row', gap: 8, paddingTop: 2 },
  sourcePill: {
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 12,
    paddingVertical: 6,
    maxWidth: 180,
  },
  toastBar: { marginHorizontal: 14, marginBottom: 8, borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 8 },
  busyRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  breadcrumbBar: {
    marginHorizontal: 14,
    marginBottom: 8,
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 10,
    paddingVertical: 7,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
  },
  backBtn: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 4 },
  breadcrumbText: { flex: 1, fontSize: 12, fontWeight: '500' },
  vaultCard: { flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, padding: 12, marginBottom: 10 },
  vaultIcon: { width: 40, height: 40, borderRadius: 12, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  errorBox: { borderWidth: 1, padding: 12, marginBottom: 10 },
  loadingRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 8, paddingVertical: 12 },
  emptyBox: { borderWidth: 1, padding: 24, alignItems: 'center', marginTop: 6, gap: 6 },
  permBtn: { marginTop: 8, minHeight: 40, paddingHorizontal: 18, alignItems: 'center', justifyContent: 'center' },
  rowCard: { flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, padding: 12, marginBottom: 8 },
  gridCard: { flex: 1, margin: 4, borderWidth: 1, padding: 10, gap: 8 },
  glyph: { width: 40, height: 40, borderRadius: 11, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  gridGlyph: { width: '100%', height: 92, borderRadius: 11, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  listThumb: { width: 40, height: 40, borderRadius: 10 },
  gridThumb: { width: '100%', height: 92, borderRadius: 10 },
  meta: { flex: 1, minWidth: 0 },
  name: { fontSize: 14, fontWeight: '600' },
  sub: { fontSize: 12, marginTop: 2, lineHeight: 17 },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.6)', justifyContent: 'center', padding: 18 },
  modalSheet: { padding: 18, gap: 12 },
  modalTitle: { fontSize: 18, fontWeight: '700' },
  previewImage: { width: '100%', height: 220, borderRadius: 14 },
  input: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  vaultItemRow: { borderWidth: 1, borderRadius: 12, padding: 10 },
  modalActions: { flexDirection: 'row', gap: 8, marginTop: 4 },
  modalBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
});
