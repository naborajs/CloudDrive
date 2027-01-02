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
import { LoopMascot } from '../../src/components/LoopMascot';
import { LoopStatusBanner } from '../../src/components/LoopStatusBanner';
import { isEditableTextFile, MediaPreviewModal, PreviewTarget } from '../../src/components/MediaPreviewModal';
import { installLocalApk, isApkFileName, saveFileToDeviceFolder } from '../../src/lib/saveToDevice';
import { TransferQueueBar } from '../../src/components/TransferQueueBar';
import { useTransferQueue } from '../../src/components/TransferQueueContext';
import { useAppTheme } from '../../src/theme/ThemeContext';
import {
  ConnectedCloudAccount,
  FileClipboardItem,
  RemoteDriveItem,
  useAppState,
} from '../../src/components/AppStateContext';
import { CompanionApiClient, CompanionFileEntry, friendlyNetworkError } from '../../src/lib/companionClient';
import { getDeviceToken, getStandaloneCredential, saveStandaloneCredential } from '../../src/lib/secureTokens';
import { getFileTypeBadge, getProviderBadge } from '../../src/lib/sourceBadges';
import { getProviderIconSource } from '../../src/lib/providerIcons';
import { StandaloneCloudModal } from '../../src/components/StandaloneCloudModal';
import { useRouter } from 'expo-router';
import {
  CachedFileEntry,
  clearAllCachedFiles,
  deleteCachedFile,
  DOWNLOAD_CACHE_SUBDIR,
  enforceCacheBudget,
  guessMimeType,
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
  extractSafEntryName,
  groupItemsByFolder,
  isProbablySafDirectory,
  parseDevicePathLocation,
} from '../../src/lib/pathGrouping';
import {
  authenticateWithBiometrics,
  buildEncryptedVaultEntry,
  createVaultVerifier,
  isBiometricAvailable,
  verifyVaultPassword,
} from '../../src/lib/vault';
import { playSfx } from '../../src/lib/sfx';

const PHONE_SOURCE_ID = '__this_phone__';
const SAF_SOURCE_ID = '__saf_storage__';
const UPLOAD_CHUNK_BYTES = 512 * 1024;
type PhoneFilter = 'folders' | 'all' | 'photo' | 'video' | 'audio' | 'cached';

interface DisplayFileItem {
  key: string;
  name: string;
  isDir: boolean;
  sizeBytes?: number;
  subtitle: string;
  badge: string;
  uri?: string;
  mediaType?: MediaLibrary.MediaTypeValue;
  locationLabel?: string;
  isVirtualFolder?: boolean;
  folderKey?: string;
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
  return `${Math.floor(total / 60)}:${(total % 60).toString().padStart(2, '0')}`;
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
    pairedDevices,
    refreshRemoteDrives,
    remoteDrives,
    standaloneAccounts,
    addStandaloneAccount,
    vaultVerifier,
    setVaultVerifier,
    vaultItems,
    addVaultItem,
    maxCacheBytes,
    refreshCacheStats,
    recordBandwidth,
    fileClipboard,
    setFileClipboard,
  } = useAppState();
  const router = useRouter();
  const { jobs: transferJobs, enqueuePcDownload, enqueueStandaloneDownload, enqueuePcUpload } = useTransferQueue();
  const [downloadInsteadRef, setDownloadInsteadRef] = useState<(() => void) | null>(null);
  const [saveBackTarget, setSaveBackTarget] = useState<{ drive: RemoteDriveItem; remotePath: string } | null>(null);
  const lastTapRef = useRef<{ key: string; at: number }>({ key: '', at: 0 });

  const openInFullViewer = useCallback(
    (opts: {
      uri: string;
      name: string;
      subtitle?: string;
      sizeLabel?: string;
      drive?: RemoteDriveItem;
      remotePath?: string;
      startEdit?: boolean;
    }) => {
      router.push({
        pathname: '/viewer',
        params: {
          uri: opts.uri,
          name: opts.name,
          subtitle: opts.subtitle || '',
          sizeLabel: opts.sizeLabel || '',
          driveId: opts.drive?.id || '',
          deviceId: opts.drive?.deviceId || '',
          deviceName: opts.drive?.deviceName || '',
          endpoint: opts.drive?.endpoint || '',
          remotePath: opts.remotePath || '',
          startEdit: opts.startEdit ? '1' : '0',
        },
      });
    },
    [router]
  );
  const [addCloudOpen, setAddCloudOpen] = useState(false);
  const params = useLocalSearchParams<{ driveId?: string; deviceId?: string; standaloneId?: string }>();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const isDark = theme.polarity === 'dark';

  const findMatchingDrive = useCallback(
    (driveId: string, deviceId: string): RemoteDriveItem | undefined => {
      if (!driveId) return undefined;
      if (deviceId) return remoteDrives.find((d) => d.deviceId === deviceId && d.id === driveId);
      return remoteDrives.find((d) => d.id === driveId);
    },
    [remoteDrives]
  );

  const [selectedSourceKey, setSelectedSourceKey] = useState<string>(() => {
    const reqStandalone = typeof params.standaloneId === 'string' ? params.standaloneId : '';
    if (reqStandalone) return `sa:${reqStandalone}`;
    const match = findMatchingDrive(
      typeof params.driveId === 'string' ? params.driveId : '',
      typeof params.deviceId === 'string' ? params.deviceId : ''
    );
    return match ? driveSourceKey(match) : PHONE_SOURCE_ID;
  });

  const lastParamRef = useRef('');
  const saReqSeqRef = useRef(0);
  const remoteReqSeqRef = useRef(0);

  const [sourceMenuOpen, setSourceMenuOpen] = useState(false);
  const [uploadSheetOpen, setUploadSheetOpen] = useState(false);
  const [uploadTargetKey, setUploadTargetKey] = useState<string>('');
  const [actionItem, setActionItem] = useState<DisplayFileItem | null>(null);
  const pairedDevicesRef = useRef(pairedDevices);
  useEffect(() => {
    pairedDevicesRef.current = pairedDevices;
  }, [pairedDevices]);

  const [query, setQuery] = useState('');
  const [gridView, setGridView] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [busyAction, setBusyAction] = useState<string | null>(null);

  // Remote PC drive state
  const [currentPath, setCurrentPath] = useState('');
  const [remoteEntries, setRemoteEntries] = useState<CompanionFileEntry[]>([]);
  const [remoteLoading, setRemoteLoading] = useState(false);
  const [remoteError, setRemoteError] = useState<string | null>(null);

  // Standalone Google Drive / TeraBox state
  const [standaloneEntries, setStandaloneEntries] = useState<StandaloneFileEntry[]>([]);
  const [standaloneLoading, setStandaloneLoading] = useState(false);
  const [standaloneError, setStandaloneError] = useState<string | null>(null);
  const [saFolderStack, setSaFolderStack] = useState<Array<{ id: string; label: string }>>([]);

  // This Phone folder-grouped MediaLibrary + Smart Cache state
  const [phoneFilter, setPhoneFilter] = useState<PhoneFilter>('folders');
  const [openVirtualFolderKey, setOpenVirtualFolderKey] = useState<string | null>(null);
  const [phonePermission, setPhonePermission] = useState<MediaLibrary.PermissionResponse | null>(null);
  const [phoneAssets, setPhoneAssets] = useState<MediaLibrary.Asset[]>([]);
  const [phoneLoading, setPhoneLoading] = useState(false);
  const [phoneError, setPhoneError] = useState<string | null>(null);
  const [cachedEntries, setCachedEntries] = useState<CachedFileEntry[]>([]);
  const [previewTarget, setPreviewTarget] = useState<PreviewTarget | null>(null);

  // Android SAF (real Internal Storage / SD Card ZArchiver-style folder browser)
  const [safStack, setSafStack] = useState<Array<{ uri: string; label: string }>>([]);
  const [safEntries, setSafEntries] = useState<Array<{ uri: string; name: string; isDir: boolean }>>([]);
  const [safLoading, setSafLoading] = useState(false);
  const [safError, setSafError] = useState<string | null>(null);

  // Personal Encrypted Vault (Preview)
  const [vaultOpen, setVaultOpen] = useState(false);
  const [vaultUnlocked, setVaultUnlocked] = useState(false);
  const [vaultPassInput, setVaultPassInput] = useState('');
  const [vaultError, setVaultError] = useState('');
  const [vaultActivePass, setVaultActivePass] = useState('');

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
    return standaloneAccounts.find((a) => a.id === selectedSourceKey.slice(3)) ?? null;
  }, [selectedSourceKey, standaloneAccounts]);

  const activeDrive: RemoteDriveItem | null = useMemo(() => {
    if (
      selectedSourceKey === PHONE_SOURCE_ID ||
      selectedSourceKey === SAF_SOURCE_ID ||
      selectedSourceKey.startsWith('sa:')
    ) {
      return null;
    }
    return remoteDrives.find((d) => driveSourceKey(d) === selectedSourceKey) ?? null;
  }, [remoteDrives, selectedSourceKey]);

  const isSafMode = selectedSourceKey === SAF_SOURCE_ID;
  const isPhoneMode = selectedSourceKey === PHONE_SOURCE_ID || (!isSafMode && !activeDrive && !activeStandalone);

  const flashToast = useCallback((msg: string, durationMs = 3200) => {
    setToast(msg);
    setTimeout(() => {
      setToast((prev) => (prev === msg ? null : prev));
    }, durationMs);
  }, []);

  const resolveFreshGoogleSecret = useCallback(async (accId: string, raw: string): Promise<StandaloneGoogleSecret> => {
    let secret = JSON.parse(raw) as StandaloneGoogleSecret;
    if (secret.expiresAtMs && secret.expiresAtMs < Date.now() + 60_000 && secret.refreshToken && secret.clientId) {
      secret = await refreshGoogleAccessToken(secret);
      await saveStandaloneCredential(accId, JSON.stringify(secret));
    }
    return secret;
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
        first: 250,
        sortBy: [[MediaLibrary.SortBy.creationTime, false]],
        mediaType: [
          MediaLibrary.MediaType.photo,
          MediaLibrary.MediaType.video,
          MediaLibrary.MediaType.audio,
        ],
      });
      setPhoneAssets(page.assets ?? []);
    } catch (err) {
      setPhoneError(err instanceof Error ? err.message : 'Could not read device media.');
    } finally {
      setPhoneLoading(false);
    }
  }, []);

  const loadCachedEntries = useCallback(async () => {
    const entries = await listCachedFiles();
    setCachedEntries(entries);
    refreshCacheStats().catch(() => {});
  }, [refreshCacheStats]);

  const readSafDirectory = useCallback(async (dirUri: string) => {
    setSafLoading(true);
    setSafError(null);
    try {
      const uris = await FileSystem.StorageAccessFramework.readDirectoryAsync(dirUri);
      const mapped = uris.map((u) => {
        const name = extractSafEntryName(u);
        return { uri: u, name, isDir: isProbablySafDirectory(u, name) };
      });
      mapped.sort((a, b) => (a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name)));
      setSafEntries(mapped);
    } catch (err) {
      setSafEntries([]);
      setSafError(err instanceof Error ? err.message : 'Could not read this folder.');
    } finally {
      setSafLoading(false);
    }
  }, []);

  const pickSafRoot = useCallback(async () => {
    try {
      const perm = await FileSystem.StorageAccessFramework.requestDirectoryPermissionsAsync();
      if (!perm.granted || !perm.directoryUri) return;
      const loc = parseDevicePathLocation(perm.directoryUri);
      setSafStack([{ uri: perm.directoryUri, label: loc.displayLocation }]);
      setSelectedSourceKey(SAF_SOURCE_ID);
      await readSafDirectory(perm.directoryUri);
    } catch (err) {
      setSafError(err instanceof Error ? err.message : 'Folder permission denied.');
    }
  }, [readSafDirectory]);

  const loadRemoteFiles = useCallback(async (drive: RemoteDriveItem, relPath: string, isRetry = false) => {
    const seq = ++remoteReqSeqRef.current;
    setRemoteLoading(true);
    setRemoteError(null);
    const liveDev = pairedDevicesRef.current.find((d) => d.id === drive.deviceId);
    const ep = liveDev?.endpoint || drive.endpoint;
    try {
      const token = await getDeviceToken(drive.deviceId);
      if (seq !== remoteReqSeqRef.current) return;
      if (!token) {
        setRemoteEntries([]);
        setRemoteError(`Missing secure token for ${drive.deviceName}. Please pair again.`);
        return;
      }
      const client = new CompanionApiClient({ endpoint: ep, bearerToken: token, timeoutMs: 12000 });
      const res = await client.listFiles(drive.id, relPath);
      if (seq !== remoteReqSeqRef.current) return;
      const sorted = [...(res.entries ?? [])].sort((a, b) =>
        a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name)
      );
      setRemoteEntries(sorted);
    } catch (err) {
      if (seq !== remoteReqSeqRef.current) return;
      if (!isRetry) {
        try {
          const freshMap = await refreshRemoteDrives();
          if (seq !== remoteReqSeqRef.current) return;
          const freshEp = freshMap[drive.deviceId];
          if (freshEp && freshEp !== ep) {
            await loadRemoteFiles({ ...drive, endpoint: freshEp, online: true }, relPath, true);
            return;
          }
        } catch {
          // fall through to friendly error below
        }
      }
      if (seq !== remoteReqSeqRef.current) return;
      setRemoteEntries([]);
      setRemoteError(friendlyNetworkError(err, 'request'));
    } finally {
      if (seq === remoteReqSeqRef.current) setRemoteLoading(false);
    }
  }, [refreshRemoteDrives]);

  const loadStandaloneFiles = useCallback(
    async (acc: ConnectedCloudAccount, targetId: string) => {
      const seq = ++saReqSeqRef.current;
      setStandaloneLoading(true);
      setStandaloneError(null);
      try {
        const raw = await getStandaloneCredential(acc.id);
        if (seq !== saReqSeqRef.current) return;
        if (!raw) throw new Error(`Credentials missing for ${acc.displayName}.`);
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
        if (seq === saReqSeqRef.current) setStandaloneLoading(false);
      }
    },
    [resolveFreshGoogleSecret]
  );

  useEffect(() => {
    if (isPhoneMode) {
      if (phoneFilter === 'cached') loadCachedEntries().catch(() => {});
      else loadPhoneAssets(false).catch(() => {});
    }
  }, [isPhoneMode, loadCachedEntries, loadPhoneAssets, phoneFilter]);

  useEffect(() => {
    if (activeStandalone) {
      const curTarget = saFolderStack.length > 0 ? saFolderStack[saFolderStack.length - 1].id : '';
      loadStandaloneFiles(activeStandalone, curTarget).catch(() => {});
    }
  }, [activeStandalone, loadStandaloneFiles, saFolderStack]);

  const activeDriveId = activeDrive?.id ?? null;
  const activeDriveDeviceId = activeDrive?.deviceId ?? null;
  const activeDriveEndpoint = activeDrive?.endpoint ?? null;
  useEffect(() => {
    if (activeDriveId && activeDriveDeviceId && activeDriveEndpoint && activeDrive) {
      loadRemoteFiles(activeDrive, currentPath).catch(() => {});
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeDriveDeviceId, activeDriveEndpoint, activeDriveId, currentPath, loadRemoteFiles]);

  const selectSource = (key: string) => {
    setSourceMenuOpen(false);
    if (key === SAF_SOURCE_ID) {
      playSfx('tap');
      if (safStack.length > 0) {
        setSelectedSourceKey(SAF_SOURCE_ID);
      } else {
        pickSafRoot().catch(() => {});
      }
      return;
    }
    if (key === selectedSourceKey) return;
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setSelectedSourceKey(key);
    setCurrentPath('');
    setSaFolderStack([]);
    setOpenVirtualFolderKey(null);
    setRemoteError(null);
    setStandaloneError(null);
    setPhoneError(null);
  };

  const phoneFolders = useMemo(() => groupItemsByFolder(phoneAssets), [phoneAssets]);

  const activeSourceInfo = useMemo(() => {
    if (isSafMode) {
      const cur = safStack[safStack.length - 1];
      return {
        label: cur ? cur.label : 'Internal / SD Card',
        badge: getProviderBadge('phone', isDark),
        providerKey: 'phone',
        status: 'SAF Folder Browser',
      };
    }
    if (activeStandalone) {
      return {
        label: activeStandalone.displayName,
        badge: getProviderBadge(activeStandalone.providerId, isDark),
        providerKey: activeStandalone.providerId,
        status: 'Direct Cloud',
      };
    }
    if (activeDrive) {
      return {
        label: activeDrive.name,
        badge: getProviderBadge(activeDrive.provider, isDark),
        providerKey: activeDrive.provider,
        status: activeDrive.online ? `${activeDrive.deviceName} · Live` : `${activeDrive.deviceName} · Offline`,
      };
    }
    return {
      label: 'This Phone',
      badge: getProviderBadge('phone', isDark),
      providerKey: 'phone',
      status: openVirtualFolderKey ? openVirtualFolderKey.replace('::', ' / ') : 'Folder View',
    };
  }, [activeDrive, activeStandalone, isDark, isSafMode, openVirtualFolderKey, safStack]);

  const displayItems: DisplayFileItem[] = useMemo(() => {
    const q = query.trim().toLowerCase();

    if (isSafMode) {
      const loc = safStack[safStack.length - 1]?.label ?? 'Device Storage';
      return safEntries
        .filter((e) => !q || e.name.toLowerCase().includes(q))
        .map((e) => ({
          key: `saf:${e.uri}`,
          name: e.name,
          isDir: e.isDir,
          subtitle: e.isDir ? `${loc} · Folder` : `${loc} · Tap to open`,
          badge: e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
          locationLabel: loc,
          safUri: e.uri,
        }));
    }

    if (activeStandalone) {
      return standaloneEntries
        .filter((e) => !q || e.name.toLowerCase().includes(q))
        .map((e) => {
          const modDate = e.modifiedUtc ? new Date(e.modifiedUtc) : null;
          const modLabel = modDate && !Number.isNaN(modDate.getTime()) ? modDate.toLocaleDateString() : undefined;
          return {
            key: `sa:${activeStandalone.id}:${e.id}:${e.name}`,
            name: e.name,
            isDir: e.isDir,
            sizeBytes: e.sizeBytes,
            subtitle: e.isDir ? 'Folder' : [formatBytes(e.sizeBytes), modLabel].filter(Boolean).join(' · '),
            badge: e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
            locationLabel: activeStandalone.displayName,
            rawStandalone: e,
          };
        });
    }

    if (activeDrive) {
      return remoteEntries
        .filter((e) => !q || e.name.toLowerCase().includes(q))
        .map((e) => {
          const modDate = e.modifiedUtc ? new Date(e.modifiedUtc) : null;
          const modLabel = modDate && !Number.isNaN(modDate.getTime()) ? modDate.toLocaleDateString() : undefined;
          return {
            key: `remote:${currentPath}/${e.name}`,
            name: e.name,
            isDir: e.isDir,
            sizeBytes: e.sizeBytes,
            subtitle: e.isDir ? 'Folder' : [formatBytes(e.sizeBytes), modLabel].filter(Boolean).join(' · '),
            badge: e.isDir ? 'DIR' : (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
            locationLabel: currentPath ? `${activeDrive.name} / ${currentPath}` : activeDrive.name,
            rawRemote: e,
          };
        });
    }

    // This Phone
    if (phoneFilter === 'cached') {
      return cachedEntries
        .filter((e) => !q || e.name.toLowerCase().includes(q))
        .map((e) => ({
          key: `cache:${e.uri}`,
          name: e.name,
          isDir: false,
          sizeBytes: e.sizeBytes,
          subtitle: `App Cache · ${formatBytes(e.sizeBytes)}`,
          badge: (e.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase(),
          uri: e.uri,
          locationLabel: 'App Cache',
          rawCached: e,
        }));
    }

    // ZArchiver-style folder view by default!
    if (phoneFilter === 'folders' && !openVirtualFolderKey && !q) {
      return phoneFolders.map((g) => ({
        key: `vdir:${g.folderKey}`,
        name: g.folderPath,
        isDir: true,
        isVirtualFolder: true,
        folderKey: g.folderKey,
        uri: g.previewUri,
        mediaType: g.previewUri ? MediaLibrary.MediaType.photo : undefined,
        subtitle: `${g.storageLabel} · ${g.count} item${g.count === 1 ? '' : 's'}`,
        badge: 'DIR',
        locationLabel: g.displayLocation,
      }));
    }

    const baseAssets =
      phoneFilter === 'folders' && openVirtualFolderKey
        ? phoneFolders.find((g) => g.folderKey === openVirtualFolderKey)?.items ?? []
        : phoneAssets;

    return baseAssets
      .filter((a) => {
        if (phoneFilter === 'photo' && a.mediaType !== MediaLibrary.MediaType.photo) return false;
        if (phoneFilter === 'video' && a.mediaType !== MediaLibrary.MediaType.video) return false;
        if (phoneFilter === 'audio' && a.mediaType !== MediaLibrary.MediaType.audio) return false;
        return !q || a.filename.toLowerCase().includes(q) || a.uri.toLowerCase().includes(q);
      })
      .map((a) => {
        const loc = parseDevicePathLocation(a.uri);
        const dur = formatDuration(a.duration);
        const dims = a.width > 0 && a.height > 0 ? `${a.width}×${a.height}` : '';
        return {
          key: `phone:${a.id}`,
          name: a.filename,
          isDir: false,
          subtitle: [loc.displayLocation, dur || dims].filter(Boolean).join(' · '),
          badge: (a.filename.split('.').pop() || a.mediaType || 'FILE').slice(0, 4).toUpperCase(),
          uri: a.uri,
          mediaType: a.mediaType,
          locationLabel: loc.displayLocation,
          rawPhone: a,
        };
      });
  }, [
    activeDrive,
    activeStandalone,
    cachedEntries,
    currentPath,
    isSafMode,
    openVirtualFolderKey,
    phoneAssets,
    phoneFilter,
    phoneFolders,
    query,
    remoteEntries,
    safEntries,
    safStack,
    standaloneEntries,
  ]);

  const uploadLocalUriToDrive = useCallback(
    async (drive: RemoteDriveItem, localUri: string, fileName: string, remoteFolderPath: string) => {
      const token = await getDeviceToken(drive.deviceId);
      if (!token) throw new Error(`Missing secure token for ${drive.deviceName}.`);
      const fileBytes = await new ExpoFile(localUri).bytes();
      const sha256Hex = bytesToHex(await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, fileBytes));
      const remoteRelPath = joinRelPath(remoteFolderPath, fileName);
      const client = new CompanionApiClient({ endpoint: drive.endpoint, bearerToken: token, timeoutMs: 30000 });
      const { uploadId } = await client.initUpload(drive.id, remoteRelPath, fileBytes.byteLength, sha256Hex);
      let offset = 0;
      while (offset < fileBytes.byteLength) {
        const end = Math.min(offset + UPLOAD_CHUNK_BYTES, fileBytes.byteLength);
        const pct = Math.min(99, Math.round((end / Math.max(1, fileBytes.byteLength)) * 100));
        setBusyAction(`Uploading ${fileName} (${pct}%)...`);
        await client.uploadChunk(uploadId, offset, fileBytes.subarray(offset, end));
        offset = end;
      }
      await client.completeUpload(uploadId);
      recordBandwidth(fileBytes.byteLength, 0);
      return fileBytes.byteLength;
    },
    [recordBandwidth]
  );

  const handleDownloadRemoteFile = async (
    drive: RemoteDriveItem,
    entry: CompanionFileEntry,
    opts?: { autoOpen?: boolean; forceRedownload?: boolean }
  ): Promise<boolean> => {
    playSfx('tap');
    const fullPath = joinRelPath(currentPath, entry.name);
    const shouldAutoOpen = opts?.autoOpen ?? (isEditableTextFile(entry.name) || entry.sizeBytes <= 10 * 1024 * 1024);

    // Cache-first! Never re-download a file that is already saved locally!
    if (!opts?.forceRedownload && FileSystem.cacheDirectory) {
      const doneJob = transferJobs.find(
        (j) =>
          j.direction === 'download' &&
          j.status === 'completed' &&
          j.driveId === drive.id &&
          j.remotePath === fullPath &&
          Boolean(j.destUri)
      );
      const candidateUri = doneJob?.destUri || `${FileSystem.cacheDirectory}${DOWNLOAD_CACHE_SUBDIR}/${safeCacheName(entry.name)}`;
      try {
        const fi = await FileSystem.getInfoAsync(candidateUri);
        const matchesSize =
          fi.exists &&
          !fi.isDirectory &&
          (Boolean(doneJob) || entry.sizeBytes <= 0 || (typeof fi.size === 'number' && fi.size === entry.sizeBytes));
        if (matchesSize) {
          if (isApkFileName(entry.name)) {
            const inst = await installLocalApk(candidateUri);
            if (!inst.ok) flashToast(inst.error || 'Could not launch APK installer.');
            return true;
          }
          openInFullViewer({
            uri: candidateUri,
            name: entry.name,
            subtitle: `Cached from ${drive.name}`,
            sizeLabel: formatBytes(typeof fi.size === 'number' ? fi.size : entry.sizeBytes),
            drive,
            remotePath: fullPath,
          });
          return true;
        }
      } catch {
        // fall through to download
      }
    }

    await enqueuePcDownload({
      fileName: entry.name,
      sizeBytes: entry.sizeBytes,
      deviceId: drive.deviceId,
      deviceName: drive.deviceName,
      endpoint: drive.endpoint,
      driveId: drive.id,
      remotePath: fullPath,
      onComplete: shouldAutoOpen
        ? (destUri, savedSize) => {
            if (isApkFileName(entry.name)) {
              installLocalApk(destUri).then((r) => {
                if (!r.ok) flashToast(r.error || 'Could not launch installer.');
              });
              return;
            }
            openInFullViewer({
              uri: destUri,
              name: entry.name,
              subtitle: `Cached from ${drive.name}`,
              sizeLabel: formatBytes(savedSize),
              drive,
              remotePath: fullPath,
            });
          }
        : undefined,
    });
    flashToast(shouldAutoOpen ? `Downloading & opening ${entry.name}...` : `Queued download: ${entry.name}`);
    return true;
  };

  const handleStreamRemoteMedia = async (drive: RemoteDriveItem, entry: CompanionFileEntry) => {
    try {
      const token = await getDeviceToken(drive.deviceId);
      if (!token) {
        flashToast(`Missing secure token for ${drive.deviceName}.`);
        return;
      }
      const client = new CompanionApiClient({ endpoint: drive.endpoint, bearerToken: token });
      const fullPath = joinRelPath(currentPath, entry.name);
      const streamUrl = client.downloadUrl(drive.id, fullPath);
      setDownloadInsteadRef(() => () => {
        setPreviewTarget(null);
        handleDownloadRemoteFile(drive, entry).catch(() => {});
      });
      setPreviewTarget({
        name: entry.name,
        uri: streamUrl,
        headers: client.getAuthHeaders(),
        subtitle: `Streaming from ${drive.name}`,
        sizeLabel: formatBytes(entry.sizeBytes),
      });
    } catch (err) {
      flashToast(err instanceof Error ? err.message : 'Could not start stream.');
    }
  };

  const handleDownloadStandaloneFile = async (acc: ConnectedCloudAccount, entry: StandaloneFileEntry): Promise<boolean> => {
    if (!entry.downloadUrl) {
      flashToast('No direct download URL available.');
      return false;
    }
    if (!isAllowedDownloadHttpsUrl(entry.downloadUrl)) {
      playSfx('error');
      flashToast('Refused insecure non-HTTPS download URL.');
      return false;
    }
    playSfx('tap');
    await enqueueStandaloneDownload({
      fileName: entry.name,
      sizeBytes: entry.sizeBytes,
      accountId: acc.id,
      providerId: acc.providerId,
      downloadUrl: entry.downloadUrl,
    });
    flashToast(`Queued download: ${entry.name} (runs in background with Pause/Cancel)`);
    return true;
  };

  const putInClipboard = (item: DisplayFileItem, op: 'copy' | 'move') => {
    setActionItem(null);
    if (item.isDir) return flashToast('Select a file to copy or move.');
    let clip: FileClipboardItem | null = null;
    if (item.rawPhone) {
      clip = {
        op,
        sourceKind: 'phone',
        name: item.name,
        sizeBytes: 0,
        sourceLabel: item.locationLabel || 'This Phone',
        uri: item.rawPhone.uri,
      };
    } else if (item.rawCached) {
      clip = {
        op,
        sourceKind: 'cached',
        name: item.name,
        sizeBytes: item.rawCached.sizeBytes,
        sourceLabel: 'App Cache',
        uri: item.rawCached.uri,
      };
    } else if (item.safUri) {
      clip = {
        op,
        sourceKind: 'saf',
        name: item.name,
        sizeBytes: 0,
        sourceLabel: item.locationLabel || 'Device Folder',
        uri: item.safUri,
      };
    } else if (activeDrive && item.rawRemote) {
      clip = {
        op,
        sourceKind: 'pc',
        name: item.name,
        sizeBytes: item.rawRemote.sizeBytes,
        sourceLabel: activeDrive.name,
        deviceId: activeDrive.deviceId,
        deviceName: activeDrive.deviceName,
        endpoint: activeDrive.endpoint,
        driveId: activeDrive.id,
        relPath: joinRelPath(currentPath, item.name),
      };
    } else if (activeStandalone && item.rawStandalone) {
      clip = {
        op,
        sourceKind: 'standalone',
        name: item.name,
        sizeBytes: item.rawStandalone.sizeBytes,
        sourceLabel: activeStandalone.displayName,
        standaloneId: activeStandalone.id,
        providerId: activeStandalone.providerId,
        downloadUrl: item.rawStandalone.downloadUrl,
      };
    }
    if (!clip) return;
    setFileClipboard(clip);
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    flashToast(`${op === 'move' ? 'Cut' : 'Copied'} ${clip.name} — switch destination & tap Paste Here.`);
  };

  const handlePasteHere = async () => {
    if (!fileClipboard || busyAction) return;
    const clip = fileClipboard;
    const cacheRoot = FileSystem.cacheDirectory;
    if (!cacheRoot) return flashToast('App cache directory unavailable.');

    // Destination 1: Standalone Direct Cloud (read-only OAuth scope right now)
    if (activeStandalone) {
      playSfx('error');
      flashToast(
        `Direct upload to standalone ${activeStandalone.providerId.toUpperCase()} isn't enabled yet (read-only scope). Select your PC-mounted ${activeStandalone.providerId.toUpperCase()} drive from the dropdown to paste!`,
        5500
      );
      return;
    }

    // Destination 2: This Phone (App Cache)
    if (isPhoneMode) {
      if (clip.sourceKind === 'pc' && clip.driveId && clip.deviceId && clip.endpoint && clip.relPath) {
        const ok = await handleDownloadRemoteFile(
          {
            id: clip.driveId,
            deviceId: clip.deviceId,
            deviceName: clip.deviceName || 'PC',
            endpoint: clip.endpoint,
            name: clip.sourceLabel,
            provider: 'local-pc',
            totalBytes: 0,
            usedBytes: 0,
            freeBytes: 0,
            online: true,
          },
          { name: clip.name, isDir: false, sizeBytes: clip.sizeBytes, modifiedUtc: '' }
        );
        if (ok) setFileClipboard(null);
        return;
      }
      if (clip.sourceKind === 'standalone' && clip.standaloneId && clip.downloadUrl) {
        const srcAcc = standaloneAccounts.find((a) => a.id === clip.standaloneId);
        if (srcAcc) {
          const ok = await handleDownloadStandaloneFile(srcAcc, {
            id: clip.name,
            name: clip.name,
            isDir: false,
            sizeBytes: clip.sizeBytes,
            downloadUrl: clip.downloadUrl,
          });
          if (ok) setFileClipboard(null);
          return;
        }
      }
      flashToast('Switch to a PC/Cloud drive in the dropdown to upload this local file.');
      return;
    }

    // Destination 3: Connected PC or Cloud-Mounted Drive (supports Phone->Cloud & Cloud->Cloud!)
    if (!activeDrive) {
      flashToast('Choose a PC or cloud drive in the dropdown to paste here.');
      return;
    }
    if (!activeDrive.online) {
      playSfx('error');
      flashToast(`${activeDrive.name} is offline. Reconnect your PC first.`);
      return;
    }

    let tempUri: string | null = null;
    try {
      setBusyAction(`Preparing ${clip.name}...`);
      let uploadUri = clip.uri || '';

      if (clip.sourceKind === 'pc' && clip.deviceId && clip.endpoint && clip.driveId && clip.relPath) {
        // Real Cloud-to-Cloud transfer via PC companion bridge!
        const srcTok = await getDeviceToken(clip.deviceId);
        if (!srcTok) throw new Error(`Missing token for source PC ${clip.deviceName || ''}.`);
        const srcClient = new CompanionApiClient({ endpoint: clip.endpoint, bearerToken: srcTok });
        tempUri = `${cacheRoot}paste_${Date.now()}_${safeCacheName(clip.name)}`;
        setBusyAction(`Transferring ${clip.name} from ${clip.sourceLabel}...`);
        const dl = await FileSystem.createDownloadResumable(
          srcClient.downloadUrl(clip.driveId, clip.relPath),
          tempUri,
          { headers: srcClient.getAuthHeaders() }
        ).downloadAsync();
        if (!dl || dl.status < 200 || dl.status >= 300) {
          throw new Error(`Could not fetch source file (HTTP ${dl?.status ?? 0}).`);
        }
        uploadUri = tempUri;
      } else if (clip.sourceKind === 'standalone' && clip.standaloneId && clip.downloadUrl) {
        if (!isAllowedDownloadHttpsUrl(clip.downloadUrl)) {
          throw new Error('Insecure source download URL refused.');
        }
        const raw = await getStandaloneCredential(clip.standaloneId);
        if (!raw) throw new Error('Source cloud credentials missing.');
        let headers: Record<string, string> = {};
        if (clip.providerId === 'gdrive') {
          const sec = await resolveFreshGoogleSecret(clip.standaloneId, raw);
          headers = { Authorization: `Bearer ${sec.accessToken}` };
        } else if (clip.providerId === 'terabox') {
          const sec = JSON.parse(raw) as StandaloneTeraBoxSecret;
          headers = getTeraBoxRequestHeaders(sec.cookie, sec.baseUrl);
        }
        tempUri = `${cacheRoot}paste_${Date.now()}_${safeCacheName(clip.name)}`;
        setBusyAction(`Fetching ${clip.name} from ${clip.sourceLabel}...`);
        const dl = await FileSystem.createDownloadResumable(clip.downloadUrl, tempUri, { headers }).downloadAsync();
        if (!dl || dl.status < 200 || dl.status >= 300) {
          throw new Error(`Could not fetch source cloud file (HTTP ${dl?.status ?? 0}).`);
        }
        uploadUri = tempUri;
      }

      if (!uploadUri) throw new Error('Source file URI is unavailable.');
      const sentBytes = await uploadLocalUriToDrive(activeDrive, uploadUri, clip.name, currentPath);

      let deletedSource = false;
      if (clip.op === 'move' && clip.sourceKind === 'cached' && clip.uri) {
        await deleteCachedFile(clip.uri);
        refreshCacheStats().catch(() => {});
        deletedSource = true;
      }
      setFileClipboard(null);
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      flashToast(
        deletedSource
          ? `Moved ${clip.name} (${formatBytes(sentBytes)}) to ${activeDrive.name}!`
          : `Copied ${clip.name} (${formatBytes(sentBytes)}) to ${activeDrive.name} (source kept).`,
        4500
      );
      await loadRemoteFiles(activeDrive, currentPath);
    } catch (err) {
      playSfx('error');
      flashToast(err instanceof Error ? err.message : 'Paste failed.', 5000);
    } finally {
      if (tempUri) await FileSystem.deleteAsync(tempUri, { idempotent: true }).catch(() => {});
      setBusyAction(null);
    }
  };

  const handleItemPress = (item: DisplayFileItem) => {
    if (item.isVirtualFolder && item.folderKey) {
      playSfx('tap');
      setOpenVirtualFolderKey(item.folderKey);
      return;
    }
    if (item.rawCached) {
      playSfx('tap');
      if (isApkFileName(item.rawCached.name)) {
        installLocalApk(item.rawCached.uri).then((r) => {
          if (!r.ok) flashToast(r.error || 'Could not launch installer.');
        });
        return;
      }
      openInFullViewer({
        uri: item.rawCached.uri,
        name: item.rawCached.name,
        sizeLabel: formatBytes(item.rawCached.sizeBytes),
        subtitle: 'Cached on device',
      });
      return;
    }
    if (item.safUri) {
      playSfx('tap');
      if (item.isDir) {
        const nextLabel = item.name;
        setSafStack((prev) => [...prev, { uri: item.safUri!, label: nextLabel }]);
        readSafDirectory(item.safUri).catch(() => {});
      } else {
        openLocalFileNative(item.safUri, item.name).then((r) => {
          if (!r.ok) flashToast(r.error || 'No compatible viewer found.');
        });
      }
      return;
    }
    if (item.rawPhone) {
      playSfx('tap');
      openInFullViewer({
        uri: item.rawPhone.uri,
        name: item.rawPhone.filename,
        subtitle: item.locationLabel,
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
    const remoteMime = guessMimeType(item.name);
    if (remoteMime.startsWith('video/') || remoteMime.startsWith('audio/')) {
      playSfx('tap');
      handleStreamRemoteMedia(activeDrive, item.rawRemote).catch(() => {});
      return;
    }
    handleDownloadRemoteFile(activeDrive, item.rawRemote).catch(() => {});
  };

  const resolvedUploadDrive: RemoteDriveItem | null = useMemo(() => {
    if (uploadTargetKey) {
      const found = remoteDrives.find((d) => driveSourceKey(d) === uploadTargetKey);
      if (found) return found;
    }
    if (activeDrive) return activeDrive;
    return remoteDrives.find((d) => d.online) ?? remoteDrives[0] ?? null;
  }, [activeDrive, remoteDrives, uploadTargetKey]);

  const handleUpload = () => {
    playSfx('tap');
    if (activeDrive) {
      setUploadTargetKey(driveSourceKey(activeDrive));
    } else if (remoteDrives.length > 0 && !uploadTargetKey) {
      const firstLive = remoteDrives.find((d) => d.online) ?? remoteDrives[0];
      setUploadTargetKey(driveSourceKey(firstLive));
    }
    setUploadSheetOpen(true);
  };

  const runUploadPicker = async (mimeTypes: string | string[]) => {
    setUploadSheetOpen(false);
    const targetDrive = resolvedUploadDrive;
    if (!targetDrive) {
      playSfx('error');
      flashToast('Pair your PC first to choose a destination drive (VPS, Google Drive, TeraBox, or PC).', 4500);
      return;
    }
    try {
      const res = await DocumentPicker.getDocumentAsync({
        type: mimeTypes,
        multiple: true,
        copyToCacheDirectory: false,
      });
      if (res.canceled || !res.assets?.length) return;
      const folderBase = activeDrive && driveSourceKey(activeDrive) === driveSourceKey(targetDrive)
        ? currentPath
        : 'MobileUploads';
      let queued = 0;
      for (const asset of res.assets) {
        const remoteRel = joinRelPath(folderBase, asset.name);
        await enqueuePcUpload({
          fileName: asset.name,
          sizeBytes: typeof asset.size === 'number' ? asset.size : 0,
          localUri: asset.uri,
          deviceId: targetDrive.deviceId,
          deviceName: targetDrive.deviceName,
          endpoint: targetDrive.endpoint,
          driveId: targetDrive.id,
          remotePath: remoteRel,
        });
        queued += 1;
      }
      playSfx('success');
      flashToast(
        `Queued ${queued} file${queued === 1 ? '' : 's'} → ${targetDrive.name}${folderBase ? `/${folderBase}` : ''}`
      );
    } catch (err) {
      playSfx('error');
      flashToast(friendlyNetworkError(err, 'request'), 4500);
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

  const isLoading = isPhoneMode
    ? phoneLoading
    : isSafMode
      ? safLoading
      : activeStandalone
        ? standaloneLoading
        : remoteLoading;
  const activeError = isPhoneMode
    ? phoneError
    : isSafMode
      ? safError
      : activeStandalone
        ? standaloneError
        : remoteError;
  const phoneNeedsPermission = isPhoneMode && phoneFilter !== 'cached' && !phoneLoading && !phonePermission?.granted;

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
                    if (phoneFilter === 'cached') loadCachedEntries().catch(() => {});
                    else loadPhoneAssets(false).catch(() => {});
                  } else if (isSafMode && safStack.length > 0) {
                    readSafDirectory(safStack[safStack.length - 1].uri).catch(() => {});
                  } else if (activeStandalone) {
                    const cur = saFolderStack.length > 0 ? saFolderStack[saFolderStack.length - 1].id : '';
                    loadStandaloneFiles(activeStandalone, cur).catch(() => {});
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
                style={[styles.uploadPill, { backgroundColor: c.primary, opacity: busyAction ? 0.6 : 1 }]}
              >
                <Text style={{ color: c.primaryForeground, fontSize: 12.5, fontWeight: '600' }}>↑ Upload</Text>
              </Pressable>
            </View>
          </View>

          {/* High-Contrast Source Dropdown Selector with real provider icon */}
          <Pressable
            onPress={() => {
              playSfx('tap');
              setSourceMenuOpen(true);
            }}
            style={[
              styles.dropdownTrigger,
              {
                backgroundColor: isDark ? '#1F2937' : '#F3F4F6',
                borderColor: isDark ? '#374151' : '#D1D5DB',
                borderWidth: 1.5,
              },
            ]}
          >
            <View style={[styles.triggerIconWrap, { backgroundColor: activeSourceInfo.badge.bg, borderColor: activeSourceInfo.badge.border }]}>
              <Image
                source={getProviderIconSource(activeSourceInfo.providerKey)}
                style={styles.triggerIcon}
                contentFit="contain"
              />
            </View>
            <View style={{ flex: 1, minWidth: 0 }}>
              <Text numberOfLines={1} style={{ color: c.foreground, fontSize: 14, fontWeight: '700' }}>
                {activeSourceInfo.label}
              </Text>
              <Text numberOfLines={1} style={{ color: c.mutedForeground, fontSize: 11.5 }}>
                {activeSourceInfo.status}
              </Text>
            </View>
            <View style={[styles.providerChip, { backgroundColor: activeSourceInfo.badge.bg, borderColor: activeSourceInfo.badge.border }]}>
              <Text style={{ color: activeSourceInfo.badge.color, fontSize: 10, fontWeight: '800' }}>
                {activeSourceInfo.badge.label}
              </Text>
            </View>
            <Text style={{ color: c.foreground, fontSize: 16, fontWeight: '800' }}>▾</Text>
          </Pressable>

          <GlidingCaretInput
            theme={theme}
            value={query}
            onChangeText={setQuery}
            placeholder={`Search ${activeSourceInfo.label}...`}
            autoCapitalize="none"
            autoCorrect={false}
          />
        </LiquidGlassSurface>
      </View>

      {busyAction ? (
        <View style={{ paddingHorizontal: 14, marginBottom: 6 }}>
          <LoopStatusBanner pose="upload" message={busyAction} />
        </View>
      ) : null}

      {toast ? (
        <View style={[styles.toastBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Text style={{ color: c.foreground, fontSize: 12.5, lineHeight: 18 }}>{toast}</Text>
        </View>
      ) : null}

      {/* Phone Sub-Filters */}
      {isPhoneMode ? (
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          style={{ maxHeight: 40, marginBottom: 6 }}
          contentContainerStyle={{ paddingHorizontal: 14, gap: 6, alignItems: 'center' }}
        >
          {([
            { id: 'folders', label: 'Folders' },
            { id: 'all', label: 'All' },
            { id: 'photo', label: 'Photos' },
            { id: 'video', label: 'Videos' },
            { id: 'audio', label: 'Audio' },
            { id: 'cached', label: `Cached (${cachedEntries.length})` },
          ] as Array<{ id: PhoneFilter; label: string }>).map((f) => {
            const active = phoneFilter === f.id;
            return (
              <Pressable
                key={f.id}
                onPress={() => {
                  playSfx('tap');
                  setOpenVirtualFolderKey(null);
                  setPhoneFilter(f.id);
                  if (f.id === 'cached') loadCachedEntries().catch(() => {});
                }}
                style={[
                  styles.filterChip,
                  { backgroundColor: active ? c.primary : c.card, borderColor: active ? 'transparent' : c.border },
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
              style={[styles.filterChip, { borderColor: c.destructive, backgroundColor: 'transparent' }]}
            >
              <Text style={{ color: c.destructive, fontSize: 11.5, fontWeight: '700' }}>Clear All</Text>
            </Pressable>
          ) : null}
        </ScrollView>
      ) : null}

      {/* Back / Location Breadcrumb Bar */}
      {isPhoneMode && phoneFilter === 'folders' && openVirtualFolderKey ? (
        <View style={[styles.breadcrumbBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setOpenVirtualFolderKey(null);
            }}
            style={[styles.backBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
          >
            <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>← Folders</Text>
          </Pressable>
          <Text numberOfLines={1} style={[styles.breadcrumbText, { color: c.mutedForeground }]}>
            {openVirtualFolderKey.replace('::', ' / ')}
          </Text>
        </View>
      ) : null}

      {isSafMode && safStack.length > 0 ? (
        <View style={[styles.breadcrumbBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              if (safStack.length > 1) {
                const next = safStack.slice(0, -1);
                setSafStack(next);
                readSafDirectory(next[next.length - 1].uri).catch(() => {});
              } else {
                pickSafRoot().catch(() => {});
              }
            }}
            style={[styles.backBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
          >
            <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>
              {safStack.length > 1 ? '← Back' : 'Change Folder'}
            </Text>
          </Pressable>
          <Text numberOfLines={1} style={[styles.breadcrumbText, { color: c.mutedForeground }]}>
            {safStack[safStack.length - 1].label}
          </Text>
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

      <FlashList
        key={gridView ? 'grid-2' : 'list-1'}
        numColumns={gridView ? 2 : 1}
        data={phoneNeedsPermission ? [] : displayItems}
        keyExtractor={(item) => item.key}
        contentContainerStyle={{
          paddingHorizontal: 14,
          paddingBottom: insets.bottom + (fileClipboard ? 168 : 104),
        }}
        ListHeaderComponent={
          <View>
            <TransferQueueBar
              onStatus={(m) => flashToast(m)}
              onOpenCompleted={(job) => {
                if (job.destUri) {
                  if (isApkFileName(job.fileName)) {
                    installLocalApk(job.destUri).then((r) => {
                      if (!r.ok) flashToast(r.error || 'Could not launch installer.');
                    });
                    return;
                  }
                  const matchedDrive = remoteDrives.find((d) => d.id === job.driveId && d.deviceId === job.deviceId);
                  openInFullViewer({
                    uri: job.destUri,
                    name: job.fileName,
                    sizeLabel: formatBytes(job.totalBytes),
                    subtitle: 'Saved in device cache',
                    drive: matchedDrive,
                    remotePath: job.remotePath,
                  });
                }
              }}
            />
            {isPhoneMode && phoneFilter === 'folders' && !openVirtualFolderKey ? (
              <Pressable
                onPress={() => pickSafRoot().catch(() => {})}
                style={({ pressed }) => [
                  styles.vaultCard,
                  { backgroundColor: c.card, borderColor: '#3B82F6', borderRadius: theme.radius.card },
                  pressed && { transform: [{ scale: 0.985 }] },
                ]}
              >
                <View style={[styles.vaultIcon, { backgroundColor: 'rgba(59,130,246,0.18)', borderColor: 'rgba(59,130,246,0.35)' }]}>
                  <Text style={{ color: '#3B82F6', fontSize: 11, fontWeight: '800' }}>SD</Text>
                </View>
                <View style={styles.meta}>
                  <Text style={[styles.name, { color: c.foreground }]}>Browse Internal / SD Card</Text>
                  <Text style={[styles.sub, { color: c.mutedForeground }]}>
                    Full ZArchiver-style folder access (PDF, ZIP, APK, Docs, SD Card)
                  </Text>
                </View>
                <Text style={{ color: '#3B82F6', fontSize: 13, fontWeight: '700' }}>Open ›</Text>
              </Pressable>
            ) : null}

            <Pressable
              onPress={openVault}
              style={({ pressed }) => [
                styles.vaultCard,
                { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                pressed && { transform: [{ scale: 0.98 }] },
              ]}
            >
              <View style={[styles.vaultIcon, { backgroundColor: c.secondary, borderColor: c.border }]}>
                <Text style={{ color: c.foreground, fontSize: 11, fontWeight: '800' }}>LOCK</Text>
              </View>
              <View style={styles.meta}>
                <Text style={[styles.name, { color: c.foreground }]}>Personal Vault (Preview)</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {vaultVerifier ? `Locked · ${vaultItems.length} item(s)` : 'Set password + fingerprint lock'}
                </Text>
              </View>
              <Text style={{ color: c.mutedForeground, fontSize: 13, fontWeight: '600' }}>Open</Text>
            </Pressable>

            {activeError ? (
              <View style={[styles.errorBox, { backgroundColor: c.card, borderColor: c.destructive, borderRadius: theme.radius.card, gap: 8 }]}>
                <Text style={{ color: c.destructive, fontSize: 12.5, lineHeight: 18 }}>{activeError}</Text>
                {activeDrive ? (
                  <View style={{ flexDirection: 'row', gap: 8 }}>
                    <Pressable
                      onPress={async () => {
                        playSfx('tap');
                        const freshMap = await refreshRemoteDrives().catch(() => ({} as Record<string, string>));
                        const freshEp = freshMap[activeDrive.deviceId] || pairedDevicesRef.current.find((d) => d.id === activeDrive.deviceId)?.endpoint;
                        await loadRemoteFiles(
                          freshEp ? { ...activeDrive, endpoint: freshEp } : activeDrive,
                          currentPath,
                          true
                        );
                      }}
                      style={[styles.iconPill, { backgroundColor: c.primary, borderColor: 'transparent', alignSelf: 'flex-start' }]}
                    >
                      <Text style={{ color: c.primaryForeground, fontSize: 12, fontWeight: '700' }}>Reconnect &amp; Retry</Text>
                    </Pressable>
                  </View>
                ) : null}
              </View>
            ) : null}

            {isLoading ? (
              <View style={styles.loadingRow}>
                <LoopStatusBanner
                  pose="point-right"
                  steps={[`Connecting to ${activeSourceInfo.label}...`, 'Listing folder entries...']}
                />
              </View>
            ) : null}
          </View>
        }
        ListEmptyComponent={
          isLoading ? null : phoneNeedsPermission ? (
            <View style={[styles.emptyBox, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
              <LoopMascot pose="welcome" size={76} style={{ marginBottom: 8 }} />
              <Text style={[styles.name, { color: c.foreground }]}>Allow storage access</Text>
              <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center', marginTop: 4 }]}>
                Grant permission to browse your real folders, photos, videos, and audio on this phone.
              </Text>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  if (phonePermission && !phonePermission.canAskAgain) {
                    Linking.openSettings().catch(() => {});
                  } else {
                    loadPhoneAssets(true).catch(() => {});
                  }
                }}
                style={[styles.permBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.primaryForeground, fontSize: 13, fontWeight: '600' }}>
                  {phonePermission && !phonePermission.canAskAgain ? 'Open Settings' : 'Grant Access'}
                </Text>
              </Pressable>
            </View>
          ) : (
            <View style={[styles.emptyBox, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card, gap: 8 }]}>
              <LoopMascot pose={query.trim() ? 'bug-hunt' : 'point-right'} size={76} style={{ marginBottom: 4 }} />
              <Text style={[styles.name, { color: c.foreground }]}>
                {query.trim() ? 'No matching files' : 'Folder is empty'}
              </Text>
              <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center' }]}>
                {query.trim()
                  ? `Nothing matched "${query.trim()}" in ${activeSourceInfo.label}.`
                  : 'Upload a file or paste from your clipboard to fill this folder.'}
              </Text>
              {query.trim() ? (
                <Pressable
                  accessibilityRole="button"
                  accessibilityLabel="Clear search"
                  onPress={() => {
                    playSfx('tap');
                    setQuery('');
                  }}
                  style={[styles.permBtn, { backgroundColor: c.primary, borderRadius: 12, minHeight: 48, paddingHorizontal: 20, marginTop: 4 }]}
                >
                  <Text style={{ color: c.primaryForeground, fontSize: 13.5, fontWeight: '600' }}>Clear Search</Text>
                </Pressable>
              ) : null}
            </View>
          )
        }
        renderItem={({ item }) => {
          const showThumb =
            Boolean(item.uri) &&
            (item.mediaType === MediaLibrary.MediaType.photo ||
              item.mediaType === MediaLibrary.MediaType.video);
          const tb = getFileTypeBadge(item.name, item.isDir, isDark);

          return (
            <Pressable
              onPress={() => {
                if (item.isDir || item.isVirtualFolder) {
                  handleItemPress(item);
                  return;
                }
                const now = Date.now();
                const isDouble = lastTapRef.current.key === item.key && now - lastTapRef.current.at < 360;
                lastTapRef.current = { key: item.key, at: now };
                if (isDouble && item.rawCached && isApkFileName(item.name)) {
                  playSfx('tap');
                  installLocalApk(item.rawCached.uri).then((r) => {
                    if (!r.ok) flashToast(r.error || 'Could not launch installer.');
                  });
                  return;
                }
                handleItemPress(item);
              }}
              onLongPress={() => {
                if (!item.isVirtualFolder && !item.isDir) {
                  playSfx('tap');
                  Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium).catch(() => {});
                  setActionItem(item);
                }
              }}
              style={({ pressed }) => [
                gridView ? styles.gridCard : styles.rowCard,
                { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                pressed && { transform: [{ scale: 0.98 }] },
              ]}
            >
              {showThumb ? (
                <Image source={{ uri: item.uri }} style={gridView ? styles.gridThumb : styles.listThumb} contentFit="cover" />
              ) : (
                <View style={[gridView ? styles.gridGlyph : styles.glyph, { backgroundColor: tb.bg, borderColor: c.border }]}>
                  <Text style={{ color: tb.color, fontSize: 10, fontWeight: '800' }}>{tb.label}</Text>
                </View>
              )}
              <View style={styles.meta}>
                <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                  {item.name}
                </Text>
                <Text numberOfLines={1} style={[styles.sub, { color: c.mutedForeground }]}>
                  {item.subtitle}
                </Text>
              </View>
              {!gridView && !item.isDir && !item.isVirtualFolder ? (
                <Pressable
                  hitSlop={10}
                  onPress={() => {
                    playSfx('tap');
                    setActionItem(item);
                  }}
                  style={styles.moreBtn}
                >
                  <Text style={{ color: c.mutedForeground, fontSize: 17, fontWeight: '700' }}>⋮</Text>
                </Pressable>
              ) : !gridView ? (
                <Text style={{ color: c.mutedForeground, fontSize: 14, fontWeight: '700' }}>›</Text>
              ) : null}
            </Pressable>
          );
        }}
      />

      {/* Floating Paste Bar (appears whenever a file is Copied or Cut!) */}
      {fileClipboard ? (
        <View style={[styles.pasteWrap, { bottom: Math.max(76, insets.bottom + 72) }]}>
          <LiquidGlassSurface theme={theme} borderRadius={18} contentStyle={styles.pasteBar}>
            <View style={{ flex: 1, minWidth: 0 }}>
              <Text numberOfLines={1} style={{ color: c.foreground, fontSize: 12.5, fontWeight: '700' }}>
                {fileClipboard.op === 'move' ? 'MOVE' : 'COPY'}: {fileClipboard.name}
              </Text>
              <Text numberOfLines={1} style={{ color: c.mutedForeground, fontSize: 11 }}>
                From {fileClipboard.sourceLabel} → {activeSourceInfo.label}
              </Text>
            </View>
            <Pressable
              disabled={Boolean(busyAction)}
              onPress={handlePasteHere}
              style={[styles.pasteBtn, { backgroundColor: '#10B981' }]}
            >
              <Text style={{ color: '#FFFFFF', fontSize: 12, fontWeight: '700' }}>Paste Here</Text>
            </Pressable>
            <Pressable
              onPress={() => {
                playSfx('tap');
                setFileClipboard(null);
              }}
              style={[styles.cancelClipBtn, { borderColor: c.border }]}
            >
              <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '700' }}>✕</Text>
            </Pressable>
          </LiquidGlassSurface>
        </View>
      ) : null}

      {/* High-Contrast Source Dropdown Picker Modal */}
      <Modal visible={sourceMenuOpen} transparent animationType="fade" onRequestClose={() => setSourceMenuOpen(false)}>
        <Pressable style={[styles.modalBackdrop, { backgroundColor: 'rgba(0,0,0,0.78)' }]} onPress={() => setSourceMenuOpen(false)}>
          <Pressable onPress={() => {}}>
            <View
              style={[
                styles.solidSheet,
                {
                  backgroundColor: isDark ? '#111827' : '#FFFFFF',
                  borderColor: isDark ? '#374151' : '#D1D5DB',
                },
              ]}
            >
              <Text style={[styles.modalTitle, { color: c.foreground }]}>Select File Source</Text>
              <ScrollView style={{ maxHeight: 410 }} contentContainerStyle={{ gap: 7 }}>
                <Text style={[styles.menuGroupLabel, { color: c.mutedForeground }]}>This Device</Text>
                {([
                  { key: PHONE_SOURCE_ID, label: 'This Phone (Folder View)', sub: 'Internal Storage & SD Card media by folder', provider: 'phone' },
                  { key: SAF_SOURCE_ID, label: 'Browse Internal / SD Card', sub: 'Pick any folder (Downloads, ZIP, APK, Docs)', provider: 'local-pc' },
                ]).map((s) => {
                  const b = getProviderBadge(s.provider, isDark);
                  const active = selectedSourceKey === s.key;
                  return (
                    <Pressable
                      key={s.key}
                      onPress={() => selectSource(s.key)}
                      style={[
                        styles.sourceOption,
                        {
                          backgroundColor: active ? (isDark ? '#1E293B' : '#EFF6FF') : (isDark ? '#1F2937' : '#F9FAFB'),
                          borderColor: active ? b.color : (isDark ? '#374151' : '#E5E7EB'),
                        },
                      ]}
                    >
                      <View style={[styles.menuIconWrap, { backgroundColor: b.bg, borderColor: b.border }]}>
                        <Image source={getProviderIconSource(s.provider)} style={styles.menuIcon} contentFit="contain" />
                      </View>
                      <View style={{ flex: 1 }}>
                        <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '700' }}>{s.label}</Text>
                        <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>{s.sub}</Text>
                      </View>
                    </Pressable>
                  );
                })}

                <Text style={[styles.menuGroupLabel, { color: c.mutedForeground }]}>PC &amp; Cloud-Mounted Drives</Text>
                {remoteDrives.length === 0 ? (
                  <Pressable
                    onPress={() => {
                      setSourceMenuOpen(false);
                      playSfx('tap');
                      router.push('/pair');
                    }}
                    style={[styles.sourceOption, { backgroundColor: isDark ? '#1F2937' : '#F9FAFB', borderColor: '#FF3D00' }]}
                  >
                    <View style={[styles.menuIconWrap, { backgroundColor: 'rgba(255,61,0,0.16)', borderColor: '#FF3D00' }]}>
                      <Image source={getProviderIconSource('local-pc')} style={styles.menuIcon} contentFit="contain" />
                    </View>
                    <View style={{ flex: 1 }}>
                      <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '700' }}>Pair PC to view G:, I:, V:</Text>
                      <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>Access Google Drive, TeraBox, VPS &amp; PC folders</Text>
                    </View>
                    <Text style={{ color: '#FF3D00', fontSize: 12, fontWeight: '800' }}>Pair ›</Text>
                  </Pressable>
                ) : (
                  remoteDrives.map((d) => {
                    const key = driveSourceKey(d);
                    const b = getProviderBadge(d.provider, isDark);
                    const active = selectedSourceKey === key;
                    return (
                      <Pressable
                        key={key}
                        onPress={() => selectSource(key)}
                        style={[
                          styles.sourceOption,
                          {
                            backgroundColor: active ? (isDark ? '#1E293B' : '#EFF6FF') : (isDark ? '#1F2937' : '#F9FAFB'),
                            borderColor: active ? b.color : (isDark ? '#374151' : '#E5E7EB'),
                          },
                        ]}
                      >
                        <View style={[styles.menuIconWrap, { backgroundColor: b.bg, borderColor: b.border }]}>
                          <Image source={getProviderIconSource(d.provider)} style={styles.menuIcon} contentFit="contain" />
                        </View>
                        <View style={{ flex: 1 }}>
                          <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '700' }}>{d.name}</Text>
                          <Text style={{ color: d.online ? '#10B981' : '#F59E0B', fontSize: 11.5, fontWeight: '600' }}>
                            {b.label} · {d.deviceName} · {d.online ? 'Live' : 'Offline'}
                          </Text>
                        </View>
                      </Pressable>
                    );
                  })
                )}

                <Text style={[styles.menuGroupLabel, { color: c.mutedForeground }]}>Direct Cloud Accounts (No PC Needed)</Text>
                {standaloneAccounts.map((acc) => {
                  const key = `sa:${acc.id}`;
                  const b = getProviderBadge(acc.providerId, isDark);
                  const active = selectedSourceKey === key;
                  return (
                    <Pressable
                      key={key}
                      onPress={() => selectSource(key)}
                      style={[
                        styles.sourceOption,
                        {
                          backgroundColor: active ? (isDark ? '#1E293B' : '#EFF6FF') : (isDark ? '#1F2937' : '#F9FAFB'),
                          borderColor: active ? b.color : (isDark ? '#374151' : '#E5E7EB'),
                        },
                      ]}
                    >
                      <View style={[styles.menuIconWrap, { backgroundColor: b.bg, borderColor: b.border }]}>
                        <Image source={getProviderIconSource(acc.providerId)} style={styles.menuIcon} contentFit="contain" />
                      </View>
                      <View style={{ flex: 1 }}>
                        <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '700' }}>{acc.displayName}</Text>
                        <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>{b.label} · Direct</Text>
                      </View>
                    </Pressable>
                  );
                })}
                <Pressable
                  onPress={() => {
                    setSourceMenuOpen(false);
                    playSfx('tap');
                    setAddCloudOpen(true);
                  }}
                  style={[styles.sourceOption, { backgroundColor: isDark ? '#1F2937' : '#F9FAFB', borderColor: '#10B981' }]}
                >
                  <View style={[styles.menuIconWrap, { backgroundColor: 'rgba(16,185,129,0.16)', borderColor: '#10B981' }]}>
                    <Image source={getProviderIconSource('gdrive')} style={styles.menuIcon} contentFit="contain" />
                  </View>
                  <View style={{ flex: 1 }}>
                    <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '700' }}>+ Connect Google Drive / TeraBox</Text>
                    <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>Direct login stored in Android Keystore</Text>
                  </View>
                </Pressable>
              </ScrollView>
              <Pressable
                onPress={() => setSourceMenuOpen(false)}
                style={[styles.sheetCloseBtn, { backgroundColor: isDark ? '#374151' : '#E5E7EB', marginTop: 4 }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '700' }}>Close</Text>
              </Pressable>
            </View>
          </Pressable>
        </Pressable>
      </Modal>

      <StandaloneCloudModal
        visible={addCloudOpen}
        onClose={() => setAddCloudOpen(false)}
        onConnected={(acc) => {
          addStandaloneAccount(acc);
          setSelectedSourceKey(`sa:${acc.id}`);
          flashToast(`Connected ${acc.displayName}!`);
        }}
      />

      {/* Long-Press / ⋮ File Action Sheet (Open, Copy, Cut/Move, Delete) */}
      <Modal visible={Boolean(actionItem)} transparent animationType="fade" onRequestClose={() => setActionItem(null)}>
        <Pressable style={styles.modalBackdrop} onPress={() => setActionItem(null)}>
          <Pressable onPress={() => {}}>
          <LiquidGlassSurface theme={theme} borderRadius={24} contentStyle={styles.modalSheet}>
            <Text numberOfLines={2} style={[styles.modalTitle, { color: c.foreground }]}>
              {actionItem?.name}
            </Text>
            <Text numberOfLines={2} style={[styles.sub, { color: c.mutedForeground }]}>
              {actionItem?.locationLabel || actionItem?.subtitle}
            </Text>
            {actionItem && isApkFileName(actionItem.name) && (actionItem.rawCached || actionItem.safUri) ? (
              <Pressable
                onPress={() => {
                  const uri = actionItem.rawCached?.uri || actionItem.safUri!;
                  setActionItem(null);
                  installLocalApk(uri).then((r) => {
                    if (!r.ok) flashToast(r.error || 'Could not launch installer.');
                  });
                }}
                style={[styles.sheetActionBtn, { backgroundColor: '#10B981', borderColor: 'transparent' }]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>Install APK</Text>
              </Pressable>
            ) : null}
            <Pressable
              onPress={() => {
                const it = actionItem;
                setActionItem(null);
                if (it) handleItemPress(it);
              }}
              style={[styles.sheetActionBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '600', fontSize: 14 }}>View / Open / Download</Text>
            </Pressable>
            {actionItem && (actionItem.rawCached || actionItem.rawPhone) && (isEditableTextFile(actionItem.name) || /\.csv$|\.pdf$/i.test(actionItem.name)) ? (
              <Pressable
                onPress={() => {
                  const it = actionItem;
                  setActionItem(null);
                  const uri = it.rawCached?.uri || it.rawPhone?.uri;
                  if (uri) {
                    openInFullViewer({
                      uri,
                      name: it.name,
                      subtitle: it.locationLabel || it.subtitle,
                      startEdit: true,
                    });
                  }
                }}
                style={[styles.sheetActionBtn, { backgroundColor: '#10B981', borderColor: 'transparent' }]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>
                  {/\.csv$/i.test(actionItem.name) ? 'Edit CSV / View Chart' : /\.pdf$/i.test(actionItem.name) ? 'Read / Annotate PDF' : 'Edit in Full Editor'}
                </Text>
              </Pressable>
            ) : null}
            {actionItem && (actionItem.rawCached || actionItem.rawPhone || actionItem.safUri) ? (
              <Pressable
                onPress={async () => {
                  const it = actionItem;
                  setActionItem(null);
                  const uri = it.rawCached?.uri || it.rawPhone?.uri || it.safUri;
                  if (!uri) return;
                  const res = await saveFileToDeviceFolder(uri, it.name);
                  if (res.ok) flashToast(`Saved ${it.name} to device.`);
                  else if (res.error !== 'Folder selection cancelled.') flashToast(res.error || 'Save failed.');
                }}
                style={[styles.sheetActionBtn, { backgroundColor: '#4F46E5', borderColor: 'transparent' }]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>Save to Device</Text>
              </Pressable>
            ) : null}
            <Pressable
              onPress={() => actionItem && putInClipboard(actionItem, 'copy')}
              style={[styles.sheetActionBtn, { backgroundColor: '#2563EB', borderColor: 'transparent' }]}
            >
              <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>Copy (to another drive / cloud)</Text>
            </Pressable>
            <Pressable
              onPress={() => actionItem && putInClipboard(actionItem, 'move')}
              style={[styles.sheetActionBtn, { backgroundColor: '#F59E0B', borderColor: 'transparent' }]}
            >
              <Text style={{ color: '#111827', fontWeight: '700', fontSize: 14 }}>Cut / Move (to another drive / cloud)</Text>
            </Pressable>
            {actionItem?.rawCached ? (
              <Pressable
                onPress={async () => {
                  const uri = actionItem.rawCached!.uri;
                  setActionItem(null);
                  await deleteCachedFile(uri);
                  await loadCachedEntries();
                  flashToast('Removed from device cache.');
                }}
                style={[styles.sheetActionBtn, { backgroundColor: 'transparent', borderColor: c.destructive }]}
              >
                <Text style={{ color: c.destructive, fontWeight: '700', fontSize: 14 }}>Delete from Cache</Text>
              </Pressable>
            ) : null}
            <Pressable onPress={() => setActionItem(null)} style={[styles.sheetCloseBtn, { backgroundColor: c.secondary }]}>
              <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
            </Pressable>
          </LiquidGlassSurface>
          </Pressable>
        </Pressable>
      </Modal>

      {/* Universal Media Preview & Audio/Video/File Player Modal */}
      <MediaPreviewModal
        target={previewTarget}
        onClose={() => {
          setPreviewTarget(null);
          setDownloadInsteadRef(null);
          setSaveBackTarget(null);
        }}
        onDownloadInstead={downloadInsteadRef ?? undefined}
        onSaveText={
          saveBackTarget
            ? async (localUri, newContent, fileName) => {
                const byteLen = new TextEncoder().encode(newContent).byteLength;
                await enqueuePcUpload({
                  fileName,
                  sizeBytes: byteLen,
                  localUri,
                  deviceId: saveBackTarget.drive.deviceId,
                  deviceName: saveBackTarget.drive.deviceName,
                  endpoint: saveBackTarget.drive.endpoint,
                  driveId: saveBackTarget.drive.id,
                  remotePath: saveBackTarget.remotePath,
                });
              }
            : undefined
        }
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

      {/* Universal Upload Sheet (Gallery / Files / Audio / SD Card + Destination Picker) */}
      <Modal
        visible={uploadSheetOpen}
        transparent
        animationType="fade"
        onRequestClose={() => setUploadSheetOpen(false)}
      >
        <Pressable style={styles.modalBackdrop} onPress={() => setUploadSheetOpen(false)}>
          <Pressable onPress={() => {}}>
            <LiquidGlassSurface theme={theme} borderRadius={24} contentStyle={styles.modalSheet}>
              <Text style={[styles.modalTitle, { color: c.foreground }]}>Upload Files</Text>
              {remoteDrives.length === 0 ? (
                <>
                  <Text style={[styles.sub, { color: c.mutedForeground, lineHeight: 18 }]}>
                    Pair your PC to upload files directly to your VPS, Google Drive, TeraBox, or PC folders. (Standalone cloud accounts are currently read-only.)
                  </Text>
                  <View style={styles.modalActions}>
                    <Pressable
                      onPress={() => {
                        setUploadSheetOpen(false);
                        router.push('/pair');
                      }}
                      style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
                    >
                      <Text style={{ color: c.primaryForeground, fontWeight: '700' }}>Pair PC</Text>
                    </Pressable>
                  </View>
                </>
              ) : (
                <>
                  <Text style={[styles.sub, { color: c.mutedForeground }]}>Destination drive</Text>
                  <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 8, paddingVertical: 2 }}>
                    {remoteDrives.map((d) => {
                      const key = driveSourceKey(d);
                      const selected = resolvedUploadDrive && driveSourceKey(resolvedUploadDrive) === key;
                      const b = getProviderBadge(d.provider, isDark);
                      return (
                        <Pressable
                          key={key}
                          onPress={() => {
                            playSfx('tap');
                            setUploadTargetKey(key);
                          }}
                          style={[
                            styles.filterChip,
                            {
                              backgroundColor: selected ? b.color : b.bg,
                              borderColor: selected ? 'transparent' : b.border,
                              paddingVertical: 7,
                            },
                          ]}
                        >
                          <Text style={{ color: selected ? '#FFFFFF' : c.foreground, fontSize: 12, fontWeight: '700' }}>
                            {d.name}{d.online ? '' : ' (Offline)'}
                          </Text>
                        </Pressable>
                      );
                    })}
                  </ScrollView>
                  {resolvedUploadDrive ? (
                    <Text style={[styles.sub, { color: c.mutedForeground }]}>
                      Target: {resolvedUploadDrive.name} /{' '}
                      {activeDrive && driveSourceKey(activeDrive) === driveSourceKey(resolvedUploadDrive)
                        ? currentPath || 'Root'
                        : 'MobileUploads'}
                    </Text>
                  ) : null}

                  <Pressable
                    onPress={() => runUploadPicker(['image/*', 'video/*'])}
                    style={[styles.sheetActionBtn, { backgroundColor: '#2563EB', borderColor: 'transparent' }]}
                  >
                    <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>
                      Photos &amp; Videos (Gallery)
                    </Text>
                  </Pressable>
                  <Pressable
                    onPress={() => runUploadPicker('*/*')}
                    style={[styles.sheetActionBtn, { backgroundColor: '#10B981', borderColor: 'transparent' }]}
                  >
                    <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>
                      Files &amp; Documents (PDF, ZIP, APK, Any)
                    </Text>
                  </Pressable>
                  <Pressable
                    onPress={() => runUploadPicker('audio/*')}
                    style={[styles.sheetActionBtn, { backgroundColor: '#8B5CF6', borderColor: 'transparent' }]}
                  >
                    <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 14 }}>
                      Audio &amp; Music
                    </Text>
                  </Pressable>
                  <Pressable
                    onPress={() => {
                      setUploadSheetOpen(false);
                      pickSafRoot().catch(() => {});
                    }}
                    style={[styles.sheetActionBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600', fontSize: 13.5 }}>
                      Browse Phone Folders / SD Card
                    </Text>
                  </Pressable>
                </>
              )}
              <Pressable onPress={() => setUploadSheetOpen(false)} style={[styles.sheetCloseBtn, { backgroundColor: c.secondary }]}>
                <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
              </Pressable>
            </LiquidGlassSurface>
          </Pressable>
        </Pressable>
      </Modal>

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
                    : 'Create an 8+ character password to lock your local Vault index.'}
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
                        Tag {vi.cipherPreviewHex.slice(0, 10)}... · {formatBytes(vi.sizeBytes)}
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
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerBody: { padding: 14, gap: 10 },
  titleRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  toolbarActions: { flexDirection: 'row', gap: 6 },
  iconPill: { minHeight: 34, paddingHorizontal: 10, borderRadius: 10, borderWidth: 1, justifyContent: 'center' },
  uploadPill: { minHeight: 34, paddingHorizontal: 12, borderRadius: 10, justifyContent: 'center' },
  dropdownTrigger: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderWidth: 1,
    borderRadius: 14,
    paddingHorizontal: 12,
    paddingVertical: 10,
  },
  triggerIconWrap: {
    width: 34,
    height: 34,
    borderRadius: 10,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  triggerIcon: { width: 22, height: 22 },
  menuIconWrap: {
    width: 36,
    height: 36,
    borderRadius: 10,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  menuIcon: { width: 22, height: 22 },
  solidSheet: {
    borderWidth: 1.5,
    borderRadius: 24,
    padding: 18,
    gap: 10,
  },
  dot: { width: 9, height: 9, borderRadius: 4.5 },
  providerChip: { borderWidth: 1, borderRadius: 6, paddingHorizontal: 6, paddingVertical: 2 },
  filterChip: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 12, paddingVertical: 5 },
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
    gap: 8,
  },
  backBtn: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 4 },
  breadcrumbText: { fontSize: 12, flex: 1 },
  vaultCard: { borderWidth: 1, padding: 12, marginBottom: 8, flexDirection: 'row', alignItems: 'center', gap: 12 },
  vaultIcon: { width: 42, height: 42, borderRadius: 11, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  rowCard: { borderWidth: 1, padding: 11, marginBottom: 8, flexDirection: 'row', alignItems: 'center', gap: 11 },
  gridCard: { flex: 1, borderWidth: 1, padding: 10, margin: 4, gap: 8 },
  glyph: { width: 42, height: 42, borderRadius: 10, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  gridGlyph: { width: '100%', height: 96, borderRadius: 10, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  listThumb: { width: 42, height: 42, borderRadius: 10 },
  gridThumb: { width: '100%', height: 96, borderRadius: 10 },
  meta: { flex: 1, minWidth: 0 },
  name: { fontSize: 14, fontWeight: '600' },
  sub: { fontSize: 11.5, marginTop: 2 },
  moreBtn: { paddingHorizontal: 8, paddingVertical: 4 },
  errorBox: { borderWidth: 1, padding: 12, marginBottom: 8 },
  loadingRow: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingVertical: 10, paddingHorizontal: 4 },
  emptyBox: { borderWidth: 1, padding: 24, alignItems: 'center', marginTop: 12 },
  permBtn: { marginTop: 14, paddingHorizontal: 18, paddingVertical: 10 },
  pasteWrap: { position: 'absolute', left: 14, right: 14 },
  pasteBar: { flexDirection: 'row', alignItems: 'center', gap: 10, paddingHorizontal: 14, paddingVertical: 10 },
  pasteBtn: { paddingHorizontal: 12, paddingVertical: 8, borderRadius: 10 },
  cancelClipBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 7 },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.62)', justifyContent: 'center', padding: 18 },
  modalSheet: { padding: 18, gap: 10 },
  modalTitle: { fontSize: 17, fontWeight: '700' },
  menuGroupLabel: { fontSize: 11, fontWeight: '700', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 6, marginLeft: 4 },
  sourceOption: { flexDirection: 'row', alignItems: 'center', gap: 10, borderWidth: 1, borderRadius: 12, padding: 12 },
  sheetActionBtn: { minHeight: 44, borderWidth: 1, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 12 },
  input: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  vaultItemRow: { borderWidth: 1, borderRadius: 10, padding: 10, flexDirection: 'row', alignItems: 'center' },
  modalActions: { flexDirection: 'row', gap: 10, marginTop: 4 },
  modalBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
  sheetCloseBtn: { minHeight: 44, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 14 },
});
