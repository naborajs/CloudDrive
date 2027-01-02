import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  Modal,
  Pressable,
  RefreshControl,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import * as DocumentPicker from 'expo-document-picker';
import { File as ExpoFile } from 'expo-file-system';
import * as Crypto from 'expo-crypto';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { LoopMascot } from '../../src/components/LoopMascot';
import { LoopStatusBanner } from '../../src/components/LoopStatusBanner';
import { LoopRecapCard } from '../../src/components/LoopRecapCard';
import { AchievementsAndHeatmapCard } from '../../src/components/AchievementsAndHeatmapCard';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { BackupHistoryEntry, useAppState } from '../../src/components/AppStateContext';
import { BackupConstraints } from '../../src/lib/backupEngine';
import {
  CompanionApiClient,
  CompanionBackupItem,
  friendlyNetworkError,
} from '../../src/lib/companionClient';
import { getDeviceToken } from '../../src/lib/secureTokens';
import { getProviderBadge } from '../../src/lib/sourceBadges';
import { playSfx } from '../../src/lib/sfx';

const UPLOAD_CHUNK_BYTES = 512 * 1024;

interface DisplayBackupRow {
  key: string;
  historyId?: string;
  fileName: string;
  sizeBytes: number;
  deviceId: string;
  deviceName: string;
  endpoint?: string;
  driveId: string;
  driveName: string;
  provider: string;
  remotePath: string;
  atUtc: string;
  isLive: boolean;
  status: 'completed' | 'failed';
  error?: string;
}

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

function formatTimeShort(iso: string | null): string {
  if (!iso) return 'Never';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return 'Unknown';
  return `${d.toLocaleDateString()} ${d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`;
}

function bytesToHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export default function BackupScreen() {
  const { theme } = useAppTheme();
  const router = useRouter();
  const {
    shares,
    revokeShare,
    bandwidthSentBytes,
    bandwidthReceivedBytes,
    pairedDevices,
    deviceOnlineMap,
    remoteDrives,
    standaloneAccounts,
    backupRules,
    setBackupRules,
    backupConstraints,
    setBackupConstraints,
    backupEnabled,
    setBackupEnabled,
    lastBackupAtUtc,
    lastBackupError,
    setLastBackupError,
    backupHistory,
    recordBackupEntry,
    removeBackupHistoryEntry,
    updateBackupHistoryDrive,
    recordBandwidth,
    refreshRemoteDrives,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const isDark = theme.polarity === 'dark';

  const [selectedDriveKey, setSelectedDriveKey] = useState<string>('');
  const [busyMsg, setBusyMsg] = useState<string | null>(null);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [remoteBackups, setRemoteBackups] = useState<Array<CompanionBackupItem & { deviceId: string; deviceName: string; endpoint: string }>>([]);
  const [loadingBackups, setLoadingBackups] = useState(false);
  const [backupListError, setBackupListError] = useState<string | null>(null);
  const [movingItem, setMovingItem] = useState<DisplayBackupRow | null>(null);
  const [actionBusyKey, setActionBusyKey] = useState<string | null>(null);

  const destinationDrives = useMemo(
    () => remoteDrives.map((d) => ({ key: `${d.deviceId}:${d.id}`, drive: d })),
    [remoteDrives]
  );

  const activeDest = useMemo(() => {
    if (destinationDrives.length === 0) return null;
    return destinationDrives.find((x) => x.key === selectedDriveKey)?.drive ?? destinationDrives[0].drive;
  }, [destinationDrives, selectedDriveKey]);

  const loadRemoteBackups = useCallback(async () => {
    const onlineDevs = pairedDevices.filter((d) => deviceOnlineMap[d.id] === true);
    if (onlineDevs.length === 0) {
      setRemoteBackups([]);
      setBackupListError(null);
      return;
    }
    setLoadingBackups(true);
    setBackupListError(null);
    const collected: Array<CompanionBackupItem & { deviceId: string; deviceName: string; endpoint: string }> = [];
    const errs: string[] = [];
    for (const dev of onlineDevs) {
      try {
        const token = await getDeviceToken(dev.id);
        if (!token) continue;
        const client = new CompanionApiClient({ endpoint: dev.endpoint, bearerToken: token, timeoutMs: 10000 });
        const res = await client.listBackups('MobileBackups');
        for (const item of res.items ?? []) {
          collected.push({ ...item, deviceId: dev.id, deviceName: dev.name, endpoint: dev.endpoint });
        }
      } catch (err) {
        errs.push(`${dev.name}: ${friendlyNetworkError(err)}`);
      }
    }
    setRemoteBackups(collected);
    if (errs.length > 0 && collected.length === 0) {
      setBackupListError(errs.join(' · '));
    }
    setLoadingBackups(false);
  }, [deviceOnlineMap, pairedDevices]);

  useEffect(() => {
    loadRemoteBackups().catch(() => {});
  }, [loadRemoteBackups]);

  const combinedRows = useMemo<DisplayBackupRow[]>(() => {
    const map = new Map<string, DisplayBackupRow>();
    for (const item of remoteBackups) {
      const k = `${item.deviceId}:${item.driveId}:${item.path}`;
      map.set(k, {
        key: k,
        fileName: item.name,
        sizeBytes: item.sizeBytes,
        deviceId: item.deviceId,
        deviceName: item.deviceName,
        endpoint: item.endpoint,
        driveId: item.driveId,
        driveName: item.driveName,
        provider: item.provider,
        remotePath: item.path,
        atUtc: item.modifiedUtc,
        isLive: true,
        status: 'completed',
      });
    }
    for (const h of backupHistory) {
      const k = `${h.deviceId}:${h.driveId}:${h.remotePath}`;
      if (!map.has(k)) {
        const dev = pairedDevices.find((p) => p.id === h.deviceId);
        map.set(k, {
          key: k,
          historyId: h.id,
          fileName: h.fileName,
          sizeBytes: h.sizeBytes,
          deviceId: h.deviceId,
          deviceName: h.deviceName,
          endpoint: dev?.endpoint,
          driveId: h.driveId,
          driveName: h.driveName,
          provider: h.provider,
          remotePath: h.remotePath,
          atUtc: h.backedUpAtUtc,
          isLive: false,
          status: h.status,
          error: h.error,
        });
      }
    }
    return Array.from(map.values()).sort((a, b) => (b.atUtc || '').localeCompare(a.atUtc || ''));
  }, [backupHistory, pairedDevices, remoteBackups]);

  const toggleRule = (id: string) => {
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setBackupRules((prev) => prev.map((r) => (r.id === id ? { ...r, enabled: !r.enabled } : r)));
  };

  const cycleRuleTarget = (id: string) => {
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    const targets: Array<'gdrive' | 'terabox' | 'vps' | 'pc' | 's3'> = ['gdrive', 'terabox', 'vps', 'pc', 's3'];
    setBackupRules((prev) =>
      prev.map((r) => {
        if (r.id !== id) return r;
        const idx = targets.indexOf(r.targetProvider as (typeof targets)[number]);
        const next = targets[(idx + 1) % targets.length];
        return { ...r, targetProvider: next };
      })
    );
  };

  const toggleConstraint = (key: keyof BackupConstraints) => {
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setBackupConstraints((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  const handleBackupNow = async () => {
    if (busyMsg) return;
    if (!backupEnabled) {
      playSfx('error');
      setStatusMsg('Turn Auto-Backup ON at the top first to run backups.');
      return;
    }
    if (!activeDest) {
      playSfx('error');
      setStatusMsg('Pair your PC first to select a backup target (Google Drive, TeraBox, VPS, or PC folder).');
      return;
    }
    if (!activeDest.online) {
      playSfx('error');
      setStatusMsg(`${activeDest.name} is currently offline. Reconnect your PC to run backups.`);
      return;
    }
    try {
      const res = await DocumentPicker.getDocumentAsync({ multiple: true, copyToCacheDirectory: true });
      if (res.canceled || !res.assets?.length) return;
      const token = await getDeviceToken(activeDest.deviceId);
      if (!token) throw new Error(`Missing token for ${activeDest.deviceName}.`);
      const client = new CompanionApiClient({ endpoint: activeDest.endpoint, bearerToken: token, timeoutMs: 30000 });
      let uploadedCount = 0;
      let failedCount = 0;
      let totalBytes = 0;
      const firstErrs: string[] = [];

      for (const asset of res.assets) {
        const destPath = `MobileBackups/${asset.name}`;
        setBusyMsg(`Backing up ${asset.name} (${uploadedCount + failedCount + 1}/${res.assets.length})...`);
        try {
          const fileBytes = await new ExpoFile(asset.uri).bytes();
          const sha = bytesToHex(await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, fileBytes));
          const { uploadId } = await client.initUpload(activeDest.id, destPath, fileBytes.byteLength, sha);
          let offset = 0;
          while (offset < fileBytes.byteLength) {
            const end = Math.min(offset + UPLOAD_CHUNK_BYTES, fileBytes.byteLength);
            await client.uploadChunk(uploadId, offset, fileBytes.subarray(offset, end));
            offset = end;
          }
          await client.completeUpload(uploadId);
          recordBandwidth(fileBytes.byteLength, 0);
          const entry: BackupHistoryEntry = {
            id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
            fileName: asset.name,
            sizeBytes: fileBytes.byteLength,
            sha256: sha,
            deviceId: activeDest.deviceId,
            deviceName: activeDest.deviceName,
            driveId: activeDest.id,
            driveName: activeDest.name,
            provider: activeDest.provider,
            remotePath: destPath,
            backedUpAtUtc: new Date().toISOString(),
            status: 'completed',
          };
          recordBackupEntry(entry);
          uploadedCount += 1;
          totalBytes += fileBytes.byteLength;
        } catch (fileErr) {
          failedCount += 1;
          const msg = friendlyNetworkError(fileErr);
          firstErrs.push(`${asset.name}: ${msg}`);
          recordBackupEntry({
            id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
            fileName: asset.name,
            sizeBytes: asset.size ?? 0,
            deviceId: activeDest.deviceId,
            deviceName: activeDest.deviceName,
            driveId: activeDest.id,
            driveName: activeDest.name,
            provider: activeDest.provider,
            remotePath: destPath,
            backedUpAtUtc: new Date().toISOString(),
            status: 'failed',
            error: msg,
          });
        }
      }
      if (failedCount === 0) {
        playSfx('success');
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
        setStatusMsg(`Backed up ${uploadedCount} file(s) (${formatBytes(totalBytes)}) to ${activeDest.name}/MobileBackups.`);
      } else {
        playSfx('error');
        setStatusMsg(`Backed up ${uploadedCount}, failed ${failedCount}. ${firstErrs[0] ?? ''}`);
      }
      await loadRemoteBackups();
    } catch (err) {
      playSfx('error');
      const msg = friendlyNetworkError(err);
      setLastBackupError(msg);
      setStatusMsg(msg);
    } finally {
      setBusyMsg(null);
    }
  };

  const handleDeleteBackup = (row: DisplayBackupRow) => {
    Alert.alert(
      'Delete Backup',
      row.isLive
        ? `Permanently delete "${row.fileName}" from ${row.driveName}/MobileBackups?`
        : `Remove "${row.fileName}" from backup history?`,
      [
        { text: 'Cancel', style: 'cancel' },
        {
          text: 'Delete',
          style: 'destructive',
          onPress: async () => {
            setActionBusyKey(row.key);
            playSfx('lock');
            try {
              if (row.isLive && row.endpoint) {
                const token = await getDeviceToken(row.deviceId);
                if (!token) throw new Error(`Missing token for ${row.deviceName}.`);
                const client = new CompanionApiClient({ endpoint: row.endpoint, bearerToken: token, timeoutMs: 12000 });
                await client.deleteFile(row.driveId, row.remotePath);
              }
              removeBackupHistoryEntry({
                id: row.historyId,
                deviceId: row.deviceId,
                driveId: row.driveId,
                remotePath: row.remotePath,
              });
              setRemoteBackups((prev) =>
                prev.filter((x) => !(x.deviceId === row.deviceId && x.driveId === row.driveId && x.path === row.remotePath))
              );
              playSfx('success');
              setStatusMsg(`Deleted backup "${row.fileName}".`);
            } catch (err) {
              playSfx('error');
              setStatusMsg(`Delete failed: ${friendlyNetworkError(err)}`);
            } finally {
              setActionBusyKey(null);
            }
          },
        },
      ]
    );
  };

  const handleMoveBackup = async (row: DisplayBackupRow, targetDrive: (typeof remoteDrives)[number]) => {
    setMovingItem(null);
    if (!row.endpoint) {
      setStatusMsg('Reconnect your PC to move this backup.');
      return;
    }
    setActionBusyKey(row.key);
    playSfx('tap');
    try {
      const token = await getDeviceToken(row.deviceId);
      if (!token) throw new Error(`Missing token for ${row.deviceName}.`);
      const client = new CompanionApiClient({ endpoint: row.endpoint, bearerToken: token, timeoutMs: 60000 });
      const dstPath = `MobileBackups/${row.fileName}`;
      await client.moveOrCopyFile({
        srcDrive: row.driveId,
        srcPath: row.remotePath,
        dstDrive: targetDrive.id,
        dstPath,
        copyOnly: false,
      });
      updateBackupHistoryDrive(row.deviceId, row.driveId, row.remotePath, {
        driveId: targetDrive.id,
        driveName: targetDrive.name,
        provider: targetDrive.provider,
        remotePath: dstPath,
      });
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setStatusMsg(`Moved "${row.fileName}" to ${targetDrive.name}/MobileBackups.`);
      await loadRemoteBackups();
    } catch (err) {
      playSfx('error');
      setStatusMsg(`Move failed: ${friendlyNetworkError(err)}`);
    } finally {
      setActionBusyKey(null);
    }
  };

  const handleViewBackup = async (row: DisplayBackupRow) => {
    if (!row.isLive || !row.endpoint) {
      setStatusMsg('Reconnect your PC to open this backed-up file.');
      return;
    }
    const token = await getDeviceToken(row.deviceId);
    if (!token) return;
    const client = new CompanionApiClient({ endpoint: row.endpoint, bearerToken: token });
    router.push({
      pathname: '/viewer',
      params: {
        name: row.fileName,
        url: client.downloadUrl(row.driveId, row.remotePath),
        sizeBytes: String(row.sizeBytes),
        deviceId: row.deviceId,
        driveId: row.driveId,
        relPath: row.remotePath,
        endpoint: row.endpoint,
        sourceLabel: `${row.driveName} / ${row.remotePath}`,
      },
    });
  };

  const moveCandidates = useMemo(() => {
    if (!movingItem) return [];
    return remoteDrives.filter(
      (d) => d.online && d.deviceId === movingItem.deviceId && d.id !== movingItem.driveId
    );
  }, [movingItem, remoteDrives]);

  const activeTotalBytes = combinedRows
    .filter((r) => r.status === 'completed')
    .reduce((sum, r) => sum + r.sizeBytes, 0);

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Photos &amp; Auto-Backup</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            SHA-256 verified · View, move &amp; delete backups across drives
          </Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView
        contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}
        refreshControl={
          <RefreshControl
            refreshing={loadingBackups}
            onRefresh={() => {
              refreshRemoteDrives()
                .then(() => loadRemoteBackups())
                .catch(() => {});
            }}
            tintColor={c.primary}
          />
        }
      >
        {/* Master Backup Status Card */}
        <View style={[styles.card, { backgroundColor: c.card, borderColor: backupEnabled ? '#10B981' : c.border, borderRadius: theme.radius.card, gap: 10 }]}>
          <View style={styles.row}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>
                {backupEnabled ? 'Backup is ON' : 'Backup is Paused'}
              </Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                Last backup: {formatTimeShort(lastBackupAtUtc)}
              </Text>
            </View>
            <Switch
              value={backupEnabled}
              onValueChange={(v) => {
                playSfx('tap');
                setBackupEnabled(v);
              }}
              trackColor={{ false: c.muted, true: '#10B981' }}
            />
          </View>
          <View style={[styles.bwRow, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Backed Up</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>
                {combinedRows.filter((r) => r.status === 'completed').length}
              </Text>
            </View>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Total Size</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{formatBytes(activeTotalBytes)}</Text>
            </View>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Targets</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>
                {remoteDrives.length + standaloneAccounts.length}
              </Text>
            </View>
          </View>
          <View style={styles.bwRow}>
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              Session: ↑ {formatBytes(bandwidthSentBytes)} · ↓ {formatBytes(bandwidthReceivedBytes)}
            </Text>
          </View>
          {lastBackupError ? (
            <View style={[styles.errBanner, { borderColor: c.destructive }]}>
              <Text style={{ color: c.destructive, fontSize: 12, flex: 1 }}>{lastBackupError}</Text>
              <Pressable
                onPress={() => {
                  setLastBackupError(null);
                  refreshRemoteDrives().then(() => loadRemoteBackups()).catch(() => {});
                }}
              >
                <Text style={{ color: c.primary, fontSize: 12, fontWeight: '700' }}>Dismiss</Text>
              </Pressable>
            </View>
          ) : null}
        </View>

        <LoopRecapCard history={backupHistory} />

        <AchievementsAndHeatmapCard
          history={backupHistory}
          bandwidthSentBytes={bandwidthSentBytes + bandwidthReceivedBytes}
        />

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Backup Destination</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card, gap: 10 }]}>
          {destinationDrives.length === 0 ? (
            <View style={{ gap: 10, alignItems: 'center', paddingVertical: 4 }}>
              <LoopMascot pose="welcome" size={56} />
              <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center' }]}>
                Pair your PC to unlock live backup destinations (Google Drive, TeraBox, VPS, or Local PC).
              </Text>
              <Pressable
                accessibilityRole="button"
                accessibilityLabel="Pair with PC (Recommended)"
                onPress={() => {
                  playSfx('tap');
                  router.push('/pair');
                }}
                style={[styles.ctaBtn, { backgroundColor: c.primary, width: '100%', minHeight: 48 }]}
              >
                <Text style={{ color: c.primaryForeground, fontWeight: '700', fontSize: 13.5 }}>
                  Pair with PC (Recommended)
                </Text>
              </Pressable>
            </View>
          ) : (
            <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 8 }}>
              {destinationDrives.map(({ key, drive }) => {
                const selected = activeDest && `${activeDest.deviceId}:${activeDest.id}` === key;
                const b = getProviderBadge(drive.provider, isDark);
                return (
                  <Pressable
                    key={key}
                    onPress={() => {
                      playSfx('tap');
                      setSelectedDriveKey(key);
                    }}
                    style={[
                      styles.destChip,
                      {
                        backgroundColor: selected ? b.color : b.bg,
                        borderColor: selected ? 'transparent' : b.border,
                      },
                    ]}
                  >
                    <Text style={{ color: selected ? '#FFFFFF' : c.foreground, fontSize: 12, fontWeight: '600' }}>
                      {drive.name} ({drive.online ? 'Live' : 'Offline'})
                    </Text>
                  </Pressable>
                );
              })}
            </ScrollView>
          )}
          {busyMsg ? (
            <LoopStatusBanner pose="upload" message={busyMsg} />
          ) : (
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="Pick Files and Back Up Now"
              onPress={handleBackupNow}
              style={({ pressed }) => [
                styles.ctaBtn,
                { backgroundColor: c.primary, minHeight: 50, opacity: activeDest && backupEnabled ? 1 : 0.72 },
                pressed && { transform: [{ scale: 0.97 }] },
              ]}
            >
              <Text style={{ color: c.primaryForeground, fontWeight: '700', fontSize: 14 }}>
                Pick Files &amp; Back Up Now
              </Text>
            </Pressable>
          )}
          {statusMsg ? (
            <Text style={{ color: c.mutedForeground, fontSize: 12, lineHeight: 17 }}>{statusMsg}</Text>
          ) : null}
        </View>

        {/* Backed-Up Files & History (View / Move between Drives / Delete) */}
        <View style={styles.sectionHeader}>
          <Text style={[styles.sectionLabel, { color: c.mutedForeground, marginTop: 0 }]}>
            Backed-Up Files ({combinedRows.length})
          </Text>
          <Pressable
            onPress={() => {
              playSfx('tap');
              loadRemoteBackups().catch(() => {});
            }}
            style={[styles.smallChip, { backgroundColor: c.secondary, borderColor: c.border }]}
          >
            <Text style={{ color: c.foreground, fontSize: 11.5, fontWeight: '600' }}>
              {loadingBackups ? 'Syncing...' : 'Refresh'}
            </Text>
          </Pressable>
        </View>

        {loadingBackups ? (
          <LoopStatusBanner
            pose="backup"
            steps={['Checking paired PC...', 'Listing MobileBackups/...']}
          />
        ) : null}

        {backupListError ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.warning, borderRadius: theme.radius.card, flexDirection: 'row', alignItems: 'center', gap: 10 }]}>
            <LoopMascot pose="oops" size={30} />
            <Text style={{ color: c.warning, fontSize: 12, flex: 1 }}>{backupListError}</Text>
          </View>
        ) : null}

        {combinedRows.length === 0 ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card, alignItems: 'center', gap: 10, paddingVertical: 18 }]}>
            <LoopMascot pose="backup" size={76} />
            <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center' }]}>
              No backed-up files found yet. Protect your first file with SHA-256 verification.
            </Text>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={destinationDrives.length > 0 ? 'Back Up Your First File' : 'Pair with PC to Back Up'}
              onPress={() => {
                playSfx('tap');
                if (destinationDrives.length > 0) handleBackupNow();
                else router.push('/pair');
              }}
              style={({ pressed }) => [
                styles.ctaBtn,
                { backgroundColor: c.primary, width: '100%', minHeight: 48 },
                pressed && { transform: [{ scale: 0.97 }] },
              ]}
            >
              <Text style={{ color: c.primaryForeground, fontWeight: '700', fontSize: 13.5 }}>
                {destinationDrives.length > 0 ? 'Back Up Your First File' : 'Pair with PC to Start'}
              </Text>
            </Pressable>
          </View>
        ) : (
          combinedRows.map((row) => {
            const b = getProviderBadge(row.provider, isDark);
            const busy = actionBusyKey === row.key;
            return (
              <View
                key={row.key}
                style={[
                  styles.card,
                  {
                    backgroundColor: c.card,
                    borderColor: row.status === 'failed' ? c.destructive : c.border,
                    borderRadius: theme.radius.card,
                    gap: 8,
                  },
                ]}
              >
                <View style={styles.row}>
                  <View style={styles.info}>
                    <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground }]}>
                      {row.fileName}
                    </Text>
                    <Text numberOfLines={1} style={[styles.sub, { color: row.status === 'failed' ? c.destructive : c.mutedForeground }]}>
                      {row.status === 'failed'
                        ? `Failed: ${row.error || 'upload error'}`
                        : `${formatBytes(row.sizeBytes)} · ${row.driveName} · ${row.isLive ? 'Live' : 'History'} · ${formatTimeShort(row.atUtc)}`}
                    </Text>
                  </View>
                  <View style={[styles.targetPill, { backgroundColor: b.bg, borderColor: b.border }]}>
                    <Text style={{ color: b.color, fontSize: 10.5, fontWeight: '700' }}>{b.label}</Text>
                  </View>
                </View>
                <View style={styles.actionRow}>
                  {row.isLive ? (
                    <>
                      <Pressable
                        disabled={busy}
                        onPress={() => handleViewBackup(row)}
                        style={[styles.actBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
                      >
                        <Text style={{ color: c.foreground, fontSize: 11.5, fontWeight: '600' }}>View</Text>
                      </Pressable>
                      <Pressable
                        disabled={busy}
                        onPress={() => {
                          playSfx('tap');
                          setMovingItem(row);
                        }}
                        style={[styles.actBtn, { backgroundColor: 'rgba(37,99,235,0.14)', borderColor: '#2563EB' }]}
                      >
                        <Text style={{ color: '#2563EB', fontSize: 11.5, fontWeight: '700' }}>Move</Text>
                      </Pressable>
                    </>
                  ) : null}
                  <Pressable
                    disabled={busy}
                    onPress={() => handleDeleteBackup(row)}
                    style={[styles.actBtn, { backgroundColor: 'rgba(239,68,68,0.12)', borderColor: c.destructive }]}
                  >
                    <Text style={{ color: c.destructive, fontSize: 11.5, fontWeight: '700' }}>
                      {busy ? '...' : 'Delete'}
                    </Text>
                  </Pressable>
                </View>
              </View>
            );
          })
        )}

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Folder Backup Rules (tap target to change)</Text>
        {backupRules.map((rule) => {
          const b = getProviderBadge(rule.targetProvider, isDark);
          return (
            <View key={rule.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
              <View style={styles.row}>
                <View style={styles.info}>
                  <Text style={[styles.cardTitle, { color: c.foreground }]}>{rule.label}</Text>
                  <Text style={[styles.sub, { color: c.mutedForeground }]}>{rule.localPath}</Text>
                </View>
                <Pressable
                  onPress={() => cycleRuleTarget(rule.id)}
                  style={[styles.targetPill, { backgroundColor: b.bg, borderColor: b.border }]}
                >
                  <Text style={{ color: b.color, fontSize: 11, fontWeight: '700' }}>{b.label}</Text>
                </Pressable>
                <Switch
                  value={rule.enabled}
                  onValueChange={() => toggleRule(rule.id)}
                  trackColor={{ false: c.muted, true: c.primary }}
                />
              </View>
            </View>
          );
        })}

        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Wi-Fi Only</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Pause backups on cellular</Text>
            </View>
            <Switch value={backupConstraints.wifiOnly} onValueChange={() => toggleConstraint('wifiOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Charging Only</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Save battery for large uploads</Text>
            </View>
            <Switch value={backupConstraints.chargingOnly} onValueChange={() => toggleConstraint('chargingOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Free Up Space (Verified Only)</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Deletes local copy only after remote SHA-256 confirmation</Text>
            </View>
            <Switch
              value={backupConstraints.freeUpAfterVerifiedUpload}
              onValueChange={() => toggleConstraint('freeUpAfterVerifiedUpload')}
              trackColor={{ false: c.muted, true: c.primary }}
            />
          </View>
        </View>

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Monitored Share Links</Text>
        {shares.length === 0 ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card, gap: 10 }]}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
              <LoopMascot pose="point-right" size={48} />
              <Text style={[styles.sub, { color: c.mutedForeground, flex: 1 }]}>
                No active share links yet. Pick any file to create a monitored link or send via P2P.
              </Text>
            </View>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="Browse Files to Share"
              onPress={() => {
                playSfx('tap');
                router.push('/(tabs)/files');
              }}
              style={[styles.ctaBtn, { backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, minHeight: 46 }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '600', fontSize: 13 }}>Browse Files to Share →</Text>
            </Pressable>
          </View>
        ) : (
          shares.map((s) => (
            <View key={s.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
              <View style={styles.row}>
                <View style={styles.info}>
                  <Text style={[styles.cardTitle, { color: c.foreground }]}>{s.fileName}</Text>
                  <Text style={[styles.sub, { color: s.revoked ? c.destructive : c.mutedForeground }]}>
                    {s.revoked ? 'Access revoked' : `${s.views} views · ${s.downloads} downloads · ${s.provider.toUpperCase()}`}
                  </Text>
                </View>
                {!s.revoked ? (
                  <Pressable
                    onPress={() => {
                      playSfx('lock');
                      revokeShare(s.id);
                    }}
                    style={[styles.revokeBtn, { borderColor: c.destructive, borderRadius: 10 }]}
                  >
                    <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '600' }}>Revoke</Text>
                  </Pressable>
                ) : null}
              </View>
            </View>
          ))
        )}
      </ScrollView>

      {/* Move Backup Between Drives Modal */}
      <Modal visible={Boolean(movingItem)} transparent animationType="fade" onRequestClose={() => setMovingItem(null)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Move Backup</Text>
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              {movingItem ? `Move "${movingItem.fileName}" from ${movingItem.driveName} to:` : ''}
            </Text>
            {moveCandidates.length === 0 ? (
              <Text style={[styles.sub, { color: c.warning, marginTop: 6 }]}>
                No other online drives available on {movingItem?.deviceName || 'your PC'}.
              </Text>
            ) : (
              moveCandidates.map((d) => {
                const b = getProviderBadge(d.provider, isDark);
                return (
                  <Pressable
                    key={`${d.deviceId}:${d.id}`}
                    onPress={() => movingItem && handleMoveBackup(movingItem, d)}
                    style={[styles.moveOption, { backgroundColor: c.card, borderColor: c.border }]}
                  >
                    <Text style={[styles.cardTitle, { color: c.foreground, flex: 1 }]}>{d.name}</Text>
                    <View style={[styles.targetPill, { backgroundColor: b.bg, borderColor: b.border }]}>
                      <Text style={{ color: b.color, fontSize: 10.5, fontWeight: '700' }}>{b.label}</Text>
                    </View>
                  </Pressable>
                );
              })
            )}
            <Pressable
              onPress={() => setMovingItem(null)}
              style={[styles.ctaBtn, { backgroundColor: c.secondary, marginTop: 8 }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
            </Pressable>
          </LiquidGlassSurface>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerBody: { padding: 14 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  sub: { fontSize: 12, marginTop: 2 },
  scroll: { paddingHorizontal: 14, paddingTop: 4, gap: 10 },
  sectionHeader: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', marginTop: 8 },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  smallChip: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 10, paddingVertical: 4 },
  card: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 12 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingVertical: 4, gap: 10 },
  sep: { borderTopWidth: 1, marginTop: 4, paddingTop: 10 },
  info: { flex: 1, minWidth: 0 },
  cardTitle: { fontSize: 14.5, fontWeight: '600' },
  bwRow: { flexDirection: 'row', gap: 10 },
  bwCell: { flex: 1 },
  bwVal: { fontSize: 18, fontWeight: '700', marginTop: 2 },
  errBanner: { flexDirection: 'row', alignItems: 'center', gap: 8, borderWidth: 1, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 7 },
  destChip: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 12, paddingVertical: 7 },
  ctaBtn: { minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
  targetPill: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 8, paddingVertical: 4 },
  actionRow: { flexDirection: 'row', gap: 8, paddingTop: 2 },
  actBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 6 },
  revokeBtn: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 6 },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.6)', justifyContent: 'center', padding: 20 },
  modalSheet: { padding: 16, gap: 8 },
  modalTitle: { fontSize: 17, fontWeight: '700' },
  moveOption: { flexDirection: 'row', alignItems: 'center', gap: 8, borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 11 },
});
