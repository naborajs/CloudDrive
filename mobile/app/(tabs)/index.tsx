import React, { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  Image,
  Pressable,
  RefreshControl,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import * as FileSystem from 'expo-file-system/legacy';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { StandaloneCloudModal } from '../../src/components/StandaloneCloudModal';
import { LoopMascot } from '../../src/components/LoopMascot';
import { LoopStatusBanner } from '../../src/components/LoopStatusBanner';
import { SetupAndSavingsCard } from '../../src/components/SetupAndSavingsCard';
import { computeSetupChecklist } from '../../src/lib/habitProgress';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import { getProviderBadge } from '../../src/lib/sourceBadges';
import { getProviderIconSource } from '../../src/lib/providerIcons';
import { CompanionApiClient } from '../../src/lib/companionClient';
import { getDeviceToken } from '../../src/lib/secureTokens';
import {
  ApkInstallProgress,
  downloadAndInstallApkUpdate,
  isUpdateDownloadInFlight,
  subscribeUpdateProgress,
} from '../../src/lib/apkInstaller';
import { playSfx } from '../../src/lib/sfx';

const DOWNLOAD_CACHE_SUBDIR = 'nscd-downloads';

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

export default function DrivesScreen() {
  const { theme } = useAppTheme();
  const {
    userName,
    availableUpdate,
    readyApk,
    refreshReadyApk,
    dismissedUpdateVersion,
    dismissUpdateBanner,
    pairedDevices,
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
    bandwidthSentBytes,
    bandwidthReceivedBytes,
    backupHistory,
    lastBackupAtUtc,
    dismissedSetupChecklist,
    dismissSetupChecklist,
    setupCelebrated,
    markSetupCelebrated,
    clearMobileCache,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [cloudInfoOpen, setCloudInfoOpen] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [revokingId, setRevokingId] = useState<string | null>(null);
  const [controllingKey, setControllingKey] = useState<string | null>(null);
  const [updateProg, setUpdateProg] = useState<ApkInstallProgress | null>(null);

  const handleDriveControl = async (
    drive: { id: string; deviceId: string; deviceName: string; endpoint: string; name: string },
    action: 'connect' | 'disconnect' | 'pause' | 'resume'
  ) => {
    const key = `${drive.deviceId}:${drive.id}`;
    if (controllingKey) return;
    setControllingKey(key);
    playSfx('tap');
    try {
      const token = await getDeviceToken(drive.deviceId);
      if (!token) throw new Error(`Missing token for ${drive.deviceName}.`);
      const client = new CompanionApiClient({ endpoint: drive.endpoint, bearerToken: token, timeoutMs: 8000 });
      await client.controlDrive(drive.id, action);
      playSfx('success');
      showNotice(`Sent "${action}" to ${drive.name} on ${drive.deviceName}.`);
      setTimeout(() => {
        refreshRemoteDrives().catch(() => {});
      }, 1500);
    } catch (err) {
      playSfx('error');
      showNotice(err instanceof Error ? err.message : `Could not send ${action} command.`);
    } finally {
      setControllingKey(null);
    }
  };

  useEffect(() => {
    return subscribeUpdateProgress((p) => {
      setUpdateProg(p);
      if (p.stage === 'ready') refreshReadyApk().catch(() => {});
    });
  }, [refreshReadyApk]);
  const [clearingScope, setClearingScope] = useState<'Mobile' | 'PC' | 'Server' | null>(null);

  const showNotice = (msg: string, durationMs = 3500) => {
    setNotice(msg);
    setTimeout(() => {
      setNotice((prev) => (prev === msg ? null : prev));
    }, durationMs);
  };

  const handleRevoke = async (deviceId: string, deviceName: string) => {
    if (revokingId) return;
    setRevokingId(deviceId);
    playSfx('lock');
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium).catch(() => {});
    try {
      const res = await revokePairedDevice(deviceId);
      showNotice(res.message || `Removed ${deviceName}.`);
    } catch (err) {
      playSfx('error');
      showNotice(err instanceof Error ? err.message : `Could not revoke ${deviceName}.`);
    } finally {
      setRevokingId(null);
    }
  };

  const triggerRemoteCacheClear = async (scope: 'PC' | 'Server' | 'Mobile') => {
    if (clearingScope) return;
    playSfx('lock');
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
    setClearingScope(scope);

    try {
      if (scope === 'Mobile') {
        if (FileSystem.cacheDirectory) {
          await FileSystem.deleteAsync(`${FileSystem.cacheDirectory}${DOWNLOAD_CACHE_SUBDIR}`, {
            idempotent: true,
          });
        }
        clearMobileCache();
        playSfx('success');
        showNotice('Mobile download & preview cache cleared.');
        return;
      }

      if (pairedDevices.length === 0) {
        showNotice(`Pair a PC first to clear ${scope} cache remotely.`);
        return;
      }

      const apiScope = scope === 'PC' ? 'pc' : 'server';
      let totalCleared = 0;
      let okCount = 0;
      const errors: string[] = [];

      for (const dev of pairedDevices) {
        const token = await getDeviceToken(dev.id);
        if (!token) {
          errors.push(`${dev.name}: missing token`);
          continue;
        }
        try {
          const client = new CompanionApiClient({
            endpoint: dev.endpoint,
            bearerToken: token,
            timeoutMs: 12000,
          });
          const res = await client.clearCache(apiScope);
          if (res.ok) {
            okCount += 1;
            totalCleared += Number(res.clearedBytes || 0);
          } else {
            errors.push(`${dev.name}: failed`);
          }
        } catch (err) {
          errors.push(`${dev.name}: ${err instanceof Error ? err.message : 'unreachable'}`);
        }
      }

      if (okCount > 0 && errors.length === 0) {
        playSfx('success');
        showNotice(
          totalCleared > 0
            ? `${scope} cache cleared (${formatBytes(totalCleared)}) on ${okCount} PC${okCount === 1 ? '' : 's'}.`
            : `${scope} cache cleared on ${okCount} PC${okCount === 1 ? '' : 's'}.`
        );
      } else if (okCount > 0) {
        showNotice(
          `Cleared ${scope} cache on ${okCount} PC${okCount === 1 ? '' : 's'} (${formatBytes(totalCleared)}); failed: ${errors.join(', ')}`,
          5000
        );
      } else {
        playSfx('error');
        showNotice(`Could not clear ${scope} cache: ${errors.join(', ')}`, 5000);
      }
    } catch (err) {
      playSfx('error');
      showNotice(err instanceof Error ? err.message : `Failed to clear ${scope} cache.`);
    } finally {
      setClearingScope(null);
    }
  };

  const hasNothing = pairedDevices.length === 0 && syncedAccounts.length === 0 && standaloneAccounts.length === 0;
  const habitSnapshot = computeSetupChecklist({
    connectedCount: standaloneAccounts.length + syncedAccounts.length + remoteDrives.length,
    pairedDevices,
    backupHistory,
    lastBackupAtUtc,
    bandwidthSentBytes,
    dismissedSetupChecklist,
  });

  useEffect(() => {
    if (habitSnapshot.allComplete && !setupCelebrated) {
      markSetupCelebrated();
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
    }
  }, [habitSnapshot.allComplete, setupCelebrated, markSetupCelebrated]);
  const driveSummary =
    `${pairedDevices.length} PC · ${remoteDrives.length} drive${remoteDrives.length === 1 ? '' : 's'}` +
    (standaloneAccounts.length > 0 ? ` · ${standaloneAccounts.length} direct` : '') +
    (syncedAccounts.length > 0 ? ` · ${syncedAccounts.length} synced` : '');
  const isDark = theme.polarity === 'dark';

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <View style={styles.headerTextWrap}>
            <Text numberOfLines={1} style={[styles.title, { color: c.foreground }]}>
              {userName ? `Hi, ${userName}` : 'Drives'}
            </Text>
            <Text numberOfLines={1} style={[styles.subtitle, { color: c.mutedForeground }]}>
              {driveSummary}
            </Text>
          </View>
          <View style={styles.headerBtns}>
            <Pressable
              disabled={drivesRefreshing}
              onPress={() => {
                playSfx('tap');
                Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
                refreshRemoteDrives().catch(() => {});
              }}
              style={({ pressed }) => [
                styles.smBtn,
                { backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, borderRadius: 12 },
                pressed && { transform: [{ scale: 0.95 }] },
                drivesRefreshing && { opacity: 0.65 },
              ]}
            >
              {drivesRefreshing ? (
                <ActivityIndicator size="small" color={c.foreground} />
              ) : (
                <Text style={[styles.smBtnText, { color: c.foreground }]}>Refresh</Text>
              )}
            </Pressable>
            <Pressable
              onPress={() => {
                playSfx('tap');
                Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
                router.push('/pair');
              }}
              style={({ pressed }) => [
                styles.smBtn,
                { backgroundColor: c.primary, borderRadius: 12 },
                pressed && { transform: [{ scale: 0.95 }] },
              ]}
            >
              <Text style={[styles.smBtnText, { color: c.primaryForeground }]}>Pair PC</Text>
            </Pressable>
          </View>
        </LiquidGlassSurface>
      </View>

      <ScrollView
        contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 172 }]}
        refreshControl={
          <RefreshControl
            refreshing={drivesRefreshing}
            onRefresh={() => {
              refreshRemoteDrives().catch(() => {});
            }}
            tintColor={c.primary}
          />
        }
      >
        {drivesRefreshing ? (
          <LoopStatusBanner
            pose="upload"
            steps={['Pinging PC on LAN...', 'Checking mounted drives...', 'Syncing storage totals...']}
          />
        ) : null}

        {notice ? (
          <View style={[styles.notice, { backgroundColor: c.card, borderColor: c.border, borderRadius: 14 }]}>
            <Text style={{ color: c.foreground, fontSize: 12.5, lineHeight: 18 }}>{notice}</Text>
          </View>
        ) : null}

        {drivesError ? (
          <View style={[styles.notice, { backgroundColor: c.card, borderColor: c.warning, borderRadius: 14, gap: 10 }]}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
              <LoopMascot pose="oops" size={34} />
              <Text style={{ color: c.warning, fontSize: 12.5, lineHeight: 18, flex: 1 }}>{drivesError}</Text>
            </View>
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <Pressable
                disabled={drivesRefreshing}
                accessibilityRole="button"
                accessibilityLabel="Reconnect to PC"
                onPress={() => {
                  playSfx('tap');
                  refreshRemoteDrives().catch(() => {});
                }}
                style={[styles.smBtn, { flex: 1, backgroundColor: c.warning, borderRadius: 10, minHeight: 44 }]}
              >
                <Text style={{ color: '#111827', fontSize: 12.5, fontWeight: '700' }}>
                  {drivesRefreshing ? 'Reconnecting...' : 'Reconnect PC'}
                </Text>
              </Pressable>
              <Pressable
                accessibilityRole="button"
                accessibilityLabel={standaloneAccounts.length > 0 ? 'Browse Direct Clouds' : 'Connect a direct cloud'}
                onPress={() => {
                  playSfx('tap');
                  if (standaloneAccounts.length > 0) {
                    router.push({ pathname: '/(tabs)/files', params: { standaloneId: standaloneAccounts[0].id } });
                  } else {
                    setCloudInfoOpen(true);
                  }
                }}
                style={[styles.smBtn, { flex: 1, backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, borderRadius: 10, minHeight: 44 }]}
              >
                <Text style={{ color: c.foreground, fontSize: 12.5, fontWeight: '600' }}>
                  {standaloneAccounts.length > 0 ? 'Direct Clouds' : '+ Add Cloud'}
                </Text>
              </Pressable>
            </View>
          </View>
        ) : null}

        {availableUpdate?.hasUpdate &&
        dismissedUpdateVersion !== availableUpdate.latestVersion ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: readyApk ? '#10B981' : '#2563EB', borderRadius: theme.radius.card }]}>
            <View style={styles.row}>
              <LoopMascot
                pose={readyApk ? 'thank-you' : updateProg?.stage === 'error' ? 'oops' : 'upload'}
                size={40}
              />
              <View style={styles.info}>
                <Text style={[styles.cardTitle, { color: c.foreground }]}>
                  {readyApk
                    ? `Update ready to install: v${availableUpdate.latestVersion}`
                    : updateProg?.stage === 'downloading' || updateProg?.stage === 'verifying'
                      ? `Downloading v${availableUpdate.latestVersion} · ${updateProg.percent}%`
                      : `Update available: v${availableUpdate.latestVersion}`}
                </Text>
                <Text style={[styles.cardSub, { color: updateProg?.stage === 'error' ? c.destructive : c.mutedForeground }]}>
                  {readyApk
                    ? 'Downloaded & SHA-256 verified — tap Install Now.'
                    : updateProg?.message
                      ? updateProg.message
                      : isUpdateDownloadInFlight(availableUpdate.latestVersion)
                        ? 'Downloading in background with live notification...'
                        : 'Downloads in background with live progress & notification.'}
                </Text>
              </View>
              <Pressable
                disabled={
                  !readyApk &&
                  (updateProg?.stage === 'downloading' || updateProg?.stage === 'verifying')
                }
                onPress={() => {
                  playSfx('tap');
                  downloadAndInstallApkUpdate(availableUpdate)
                    .then(() => refreshReadyApk().catch(() => {}))
                    .catch(() => {});
                }}
                style={[
                  styles.smBtn,
                  {
                    backgroundColor: readyApk ? '#10B981' : '#2563EB',
                    borderRadius: 10,
                    opacity:
                      !readyApk &&
                      (updateProg?.stage === 'downloading' || updateProg?.stage === 'verifying')
                        ? 0.72
                        : 1,
                  },
                ]}
              >
                <Text style={[styles.smBtnText, { color: '#FFFFFF' }]}>
                  {readyApk
                    ? 'Install Now'
                    : updateProg?.stage === 'downloading' || updateProg?.stage === 'verifying'
                      ? `${updateProg.percent}%`
                      : 'Download'}
                </Text>
              </Pressable>
              <Pressable
                onPress={() => dismissUpdateBanner(availableUpdate.latestVersion)}
                style={[styles.revokeBtn, { borderColor: c.border, borderRadius: 10 }]}
              >
                <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>Dismiss</Text>
              </Pressable>
            </View>
            {!readyApk && (updateProg?.stage === 'downloading' || updateProg?.stage === 'verifying') ? (
              <View style={[styles.barTrack, { backgroundColor: c.muted, marginTop: 8 }]}>
                <View
                  style={[
                    styles.barFill,
                    {
                      width: `${Math.max(2, Math.min(100, updateProg.percent))}%`,
                      backgroundColor: updateProg.stage === 'verifying' ? '#10B981' : '#2563EB',
                    },
                  ]}
                />
              </View>
            ) : null}
          </View>
        ) : null}

        {/* Zeigarnik 3-Step Setup Checklist & "Protected & Saved" Piggy Bank */}
        <SetupAndSavingsCard
          snapshot={habitSnapshot}
          onDismissChecklist={() => {
            playSfx('tap');
            dismissSetupChecklist();
          }}
          onStepPress={(stepId) => {
            playSfx('tap');
            if (stepId === 'connect') setCloudInfoOpen(true);
            else if (stepId === 'pair') router.push('/pair');
            else router.push('/(tabs)/backup');
          }}
        />

        {/* Honest empty state — Paved Path (1 clear primary CTA + subtle secondary) */}
        {hasNothing ? (
          <View style={[styles.emptyCard, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <LoopMascot pose="welcome" size={88} style={{ alignSelf: 'center', marginBottom: 4 }} />
            <Text style={[styles.emptyTitle, { color: c.foreground }]}>No PCs or clouds connected</Text>
            <Text style={[styles.emptySub, { color: c.mutedForeground }]}>
              Start by pairing your Windows PC for instant access to every mounted drive, or connect a cloud directly.
            </Text>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="Pair with PC (Recommended)"
              onPress={() => {
                playSfx('tap');
                router.push('/pair');
              }}
              style={({ pressed }) => [
                styles.ctaBtn,
                { backgroundColor: c.primary, borderRadius: 14, width: '100%', minHeight: 50, marginTop: 4 },
                pressed && { transform: [{ scale: 0.96 }] },
              ]}
            >
              <Text style={[styles.ctaText, { color: c.primaryForeground }]}>Pair with PC (Recommended)</Text>
            </Pressable>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="Connect a cloud directly"
              onPress={() => {
                playSfx('tap');
                setCloudInfoOpen(true);
              }}
              style={({ pressed }) => [
                { minHeight: 48, justifyContent: 'center', alignItems: 'center', paddingHorizontal: 14 },
                pressed && { opacity: 0.7 },
              ]}
            >
              <Text style={{ color: c.primary, fontSize: 13.5, fontWeight: '600' }}>
                Or connect Google Drive / TeraBox directly →
              </Text>
            </Pressable>
          </View>
        ) : null}

        {/* Standalone Direct Cloud Accounts (No PC Needed) */}
        {standaloneAccounts.length > 0 || !hasNothing ? (
          <>
            <View style={styles.sectionHeaderRow}>
              <Text style={[styles.sectionLabel, { color: c.mutedForeground, marginTop: 0 }]}>
                Direct Cloud Accounts
              </Text>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  setCloudInfoOpen(true);
                }}
                style={[styles.addCloudChip, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontSize: 11.5, fontWeight: '600' }}>+ Add Cloud</Text>
              </Pressable>
            </View>
            {standaloneAccounts.map((acc) => {
              const badge = getProviderBadge(acc.providerId, isDark);
              const hasCapacity = Number.isFinite(acc.totalBytes) && acc.totalBytes > 0;
              const pct = hasCapacity ? Math.max(0, Math.min(1, acc.usedBytes / acc.totalBytes)) : 0;
              return (
                <Pressable
                  key={acc.id}
                  onPress={() => {
                    playSfx('tap');
                    router.push({ pathname: '/(tabs)/files', params: { standaloneId: acc.id } });
                  }}
                  style={({ pressed }) => [
                    styles.card,
                    { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                    pressed && { transform: [{ scale: 0.985 }] },
                  ]}
                >
                  <View style={styles.row}>
                    <View style={styles.info}>
                      <View style={styles.titleWithBadge}>
                        <Image source={getProviderIconSource(acc.providerId)} style={styles.providerLogo} resizeMode="contain" />
                        <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground, flexShrink: 1 }]}>
                          {acc.displayName}
                        </Text>
                        <View style={[styles.providerBadge, { backgroundColor: badge.bg, borderColor: badge.border }]}>
                          <Text style={[styles.providerBadgeText, { color: badge.color }]}>{badge.label}</Text>
                        </View>
                      </View>
                      <Text numberOfLines={1} style={[styles.cardSub, { color: c.mutedForeground }]}>
                        {hasCapacity
                          ? `${formatBytes(acc.usedBytes)} / ${formatBytes(acc.totalBytes)} · Direct`
                          : 'Connected directly · Keystore'}
                      </Text>
                    </View>
                    <Pressable
                      onPress={async () => {
                        playSfx('lock');
                        await removeStandaloneAccount(acc.id);
                        showNotice(`Disconnected ${acc.displayName}.`);
                      }}
                      style={[styles.revokeBtn, { borderColor: c.destructive, borderRadius: 10 }]}
                    >
                      <Text style={{ color: c.destructive, fontSize: 11.5, fontWeight: '600' }}>Remove</Text>
                    </Pressable>
                  </View>
                  {hasCapacity ? (
                    <View style={[styles.barTrack, { backgroundColor: c.muted }]}>
                      <View style={[styles.barFill, { width: `${Math.round(pct * 100)}%`, backgroundColor: badge.color }]} />
                    </View>
                  ) : null}
                </Pressable>
              );
            })}
          </>
        ) : null}

        {/* Connected PCs */}
        {pairedDevices.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Connected PCs</Text>
            {pairedDevices.map((d) => {
              const knownOnline = deviceOnlineMap[d.id];
              const transport = deviceTransportMap[d.id];
              const isChecking = drivesRefreshing && knownOnline === undefined;
              const isOnline = knownOnline === true;
              const statusColor = isChecking ? c.mutedForeground : isOnline ? c.success : c.destructive;
              const statusLabel = isChecking
                ? 'Checking'
                : isOnline
                  ? transport && transport !== 'Offline'
                    ? `Online · ${transport}`
                    : 'Online'
                  : 'Offline · Retrying';

              return (
                <View
                  key={d.id}
                  style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}
                >
                  <View style={styles.row}>
                    <View style={styles.info}>
                      <View style={styles.titleWithBadge}>
                        <Image source={getProviderIconSource('local-pc')} style={styles.providerLogo} resizeMode="contain" />
                        <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground, flexShrink: 1 }]}>
                          {d.name}
                        </Text>
                        <View style={[styles.statusPill, { borderColor: statusColor }]}>
                          <View style={[styles.statusDot, { backgroundColor: statusColor }]} />
                          <Text style={[styles.statusText, { color: statusColor }]}>{statusLabel}</Text>
                        </View>
                      </View>
                      <Text numberOfLines={1} style={[styles.cardSub, { color: c.mutedForeground }]}>
                        {d.mode} · {d.endpoint}
                      </Text>
                    </View>
                    <Pressable
                      disabled={revokingId === d.id}
                      onPress={() => handleRevoke(d.id, d.name)}
                      style={[
                        styles.revokeBtn,
                        { borderColor: c.destructive, borderRadius: 10 },
                        revokingId === d.id && { opacity: 0.55 },
                      ]}
                    >
                      <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '600' }}>
                        {revokingId === d.id ? '...' : 'Revoke'}
                      </Text>
                    </Pressable>
                  </View>
                </View>
              );
            })}
          </>
        ) : null}

        {/* Live Drives & Clouds from paired PCs */}
        {remoteDrives.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Live Drives &amp; Clouds</Text>
            {remoteDrives.map((d) => {
              const hasCapacity = Number.isFinite(d.totalBytes) && d.totalBytes > 0;
              const pct = hasCapacity ? Math.max(0, Math.min(1, d.usedBytes / d.totalBytes)) : 0;
              const dotColor = d.online ? c.success : c.mutedForeground;

              return (
                <Pressable
                  key={`${d.deviceId}:${d.id}`}
                  onPress={() => {
                    playSfx('tap');
                    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
                    router.push({
                      pathname: '/(tabs)/files',
                      params: { driveId: d.id, deviceId: d.deviceId },
                    });
                  }}
                  style={({ pressed }) => [
                    styles.card,
                    { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
                    pressed && { transform: [{ scale: 0.985 }] },
                  ]}
                >
                  <View style={styles.row}>
                    <View style={styles.info}>
                      <View style={styles.titleWithBadge}>
                        <Image source={getProviderIconSource(d.provider)} style={styles.providerLogo} resizeMode="contain" />
                        <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground, flexShrink: 1 }]}>
                          {d.name}
                        </Text>
                        <View style={[styles.providerBadge, { backgroundColor: getProviderBadge(d.provider, isDark).bg, borderColor: getProviderBadge(d.provider, isDark).border }]}>
                          <Text style={[styles.providerBadgeText, { color: getProviderBadge(d.provider, isDark).color }]}>
                            {getProviderBadge(d.provider, isDark).label}
                          </Text>
                        </View>
                      </View>
                      <Text numberOfLines={1} style={[styles.cardSub, { color: c.mutedForeground }]}>
                        <Text style={{ color: dotColor }}>●</Text> {d.deviceName} ·{' '}
                        {hasCapacity
                          ? `${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)}`
                          : d.online
                            ? 'Online'
                            : 'Offline'}
                      </Text>
                    </View>
                    <Text style={{ color: c.mutedForeground, fontSize: 13, fontWeight: '600' }}>Open ›</Text>
                  </View>

                  {hasCapacity ? (
                    <View style={[styles.barTrack, { backgroundColor: c.muted }]}>
                      <View
                        style={[
                          styles.barFill,
                          {
                            width: `${Math.round(pct * 100)}%`,
                            backgroundColor: pct > 0.9 ? c.destructive : c.primary,
                          },
                        ]}
                      />
                    </View>
                  ) : null}

                  {d.provider !== 'local-pc' ? (
                    <View style={{ flexDirection: 'row', gap: 6, marginTop: 8 }}>
                      {d.online ? (
                        <>
                          <Pressable
                            disabled={controllingKey === `${d.deviceId}:${d.id}`}
                            onPress={() => handleDriveControl(d, 'pause')}
                            style={[styles.ctrlPill, { borderColor: '#F59E0B', backgroundColor: 'rgba(245,158,11,0.14)' }]}
                          >
                            <Text style={{ color: '#F59E0B', fontSize: 11, fontWeight: '700' }}>Pause</Text>
                          </Pressable>
                          <Pressable
                            disabled={controllingKey === `${d.deviceId}:${d.id}`}
                            onPress={() => handleDriveControl(d, 'resume')}
                            style={[styles.ctrlPill, { borderColor: '#10B981', backgroundColor: 'rgba(16,185,129,0.14)' }]}
                          >
                            <Text style={{ color: '#10B981', fontSize: 11, fontWeight: '700' }}>Resume</Text>
                          </Pressable>
                          <Pressable
                            disabled={controllingKey === `${d.deviceId}:${d.id}`}
                            onPress={() => handleDriveControl(d, 'disconnect')}
                            style={[styles.ctrlPill, { borderColor: '#EF4444', backgroundColor: 'rgba(239,68,68,0.14)' }]}
                          >
                            <Text style={{ color: '#EF4444', fontSize: 11, fontWeight: '700' }}>Disconnect</Text>
                          </Pressable>
                        </>
                      ) : (
                        <Pressable
                          disabled={controllingKey === `${d.deviceId}:${d.id}`}
                          onPress={() => handleDriveControl(d, 'connect')}
                          style={[styles.ctrlPill, { borderColor: '#10B981', backgroundColor: 'rgba(16,185,129,0.14)' }]}
                        >
                          <Text style={{ color: '#10B981', fontSize: 11, fontWeight: '700' }}>Connect on PC</Text>
                        </Pressable>
                      )}
                    </View>
                  ) : null}
                </Pressable>
              );
            })}
          </>
        ) : null}

        {/* Synced Cloud Accounts (Offline Ready from SecureStore) */}
        {syncedAccounts.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>
              Synced Cloud Accounts (Offline Ready)
            </Text>
            {syncedAccounts.map((acc) => {
              const hasCapacity = Number.isFinite(acc.totalBytes) && acc.totalBytes > 0;
              return (
                <View
                  key={`${acc.sourceDeviceId ?? 'local'}:${acc.id}`}
                  style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}
                >
                  <View style={styles.row}>
                    <View style={styles.info}>
                      <View style={styles.titleWithBadge}>
                        <Image source={getProviderIconSource(acc.providerId)} style={styles.providerLogo} resizeMode="contain" />
                        <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground, flexShrink: 1 }]}>
                          {acc.displayName}
                        </Text>
                        <View style={[styles.providerBadge, { backgroundColor: c.secondary, borderColor: c.border }]}>
                          <Text style={[styles.providerBadgeText, { color: c.foreground }]}>
                            {acc.providerId.toUpperCase()}
                          </Text>
                        </View>
                      </View>
                      <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                        {hasCapacity
                          ? `${formatBytes(acc.usedBytes)} / ${formatBytes(acc.totalBytes)} · Keystore`
                          : 'Stored securely in phone Keystore'}
                      </Text>
                    </View>
                  </View>
                </View>
              );
            })}
          </>
        ) : null}

        {/* Bandwidth & Remote Cache Controls */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Bandwidth &amp; Remote Cache</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.bwRow}>
            <View style={styles.bwCell}>
              <Text style={[styles.bwLabel, { color: c.mutedForeground }]}>Uploaded</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{formatBytes(bandwidthSentBytes)}</Text>
            </View>
            <View style={styles.bwCell}>
              <Text style={[styles.bwLabel, { color: c.mutedForeground }]}>Downloaded</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{formatBytes(bandwidthReceivedBytes)}</Text>
            </View>
          </View>
          <View style={styles.cacheBtnRow}>
            {(['Mobile', 'PC', 'Server'] as const).map((scope) => {
              const busy = clearingScope === scope;
              return (
                <Pressable
                  key={scope}
                  disabled={Boolean(clearingScope)}
                  onPress={() => triggerRemoteCacheClear(scope)}
                  style={({ pressed }) => [
                    styles.chipBtn,
                    { backgroundColor: c.secondary, borderColor: c.border, borderRadius: 12 },
                    pressed && { transform: [{ scale: 0.95 }] },
                    clearingScope && !busy && { opacity: 0.55 },
                  ]}
                >
                  {busy ? (
                    <ActivityIndicator size="small" color={c.foreground} />
                  ) : (
                    <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>Clear {scope}</Text>
                  )}
                </Pressable>
              );
            })}
          </View>
        </View>
      </ScrollView>

      {/* Lazy Thumb (Fitts's Law) Floating Primary CTA above Tab Bar */}
      {(() => {
        const hasOnlinePc = pairedDevices.some((d) => deviceOnlineMap[d.id] === true);
        const ctaLabel = hasNothing
          ? 'Pair with PC (Recommended)'
          : hasOnlinePc
            ? 'Quick Back Up →'
            : '+ Add Direct Cloud';
        const onCta = () => {
          playSfx('tap');
          Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
          if (hasNothing) router.push('/pair');
          else if (hasOnlinePc) router.push('/(tabs)/backup');
          else setCloudInfoOpen(true);
        };
        return (
          <View
            pointerEvents="box-none"
            style={{
              position: 'absolute',
              left: 16,
              right: 16,
              bottom: Math.max(insets.bottom, 12) + 74,
            }}
          >
            <Pressable
              accessibilityRole="button"
              accessibilityLabel={ctaLabel}
              onPress={onCta}
              style={({ pressed }) => [
                {
                  minHeight: 52,
                  borderRadius: 16,
                  backgroundColor: c.primary,
                  alignItems: 'center',
                  justifyContent: 'center',
                  flexDirection: 'row',
                  gap: 8,
                  paddingHorizontal: 18,
                  shadowColor: '#000',
                  shadowOffset: { width: 0, height: 6 },
                  shadowOpacity: 0.18,
                  shadowRadius: 12,
                  elevation: 6,
                },
                pressed && { transform: [{ scale: 0.97 }] },
              ]}
            >
              <Text style={{ color: c.primaryForeground, fontSize: 14.5, fontWeight: '700' }}>
                {ctaLabel}
              </Text>
            </Pressable>
          </View>
        );
      })()}

      {/* Real Standalone Cloud Connection Modal (Google Drive + TeraBox, NO PC needed!) */}
      <StandaloneCloudModal
        visible={cloudInfoOpen}
        onClose={() => setCloudInfoOpen(false)}
        onConnected={(acc) => {
          addStandaloneAccount(acc);
          showNotice(`Connected ${acc.displayName} directly!`);
        }}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 16,
    paddingVertical: 12,
    gap: 10,
  },
  headerTextWrap: { flex: 1, minWidth: 0 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  subtitle: { fontSize: 12, marginTop: 1 },
  headerBtns: { flexDirection: 'row', gap: 8 },
  smBtn: { minHeight: 38, paddingHorizontal: 13, justifyContent: 'center', alignItems: 'center' },
  smBtnText: { fontSize: 13, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, paddingTop: 6, gap: 10 },
  notice: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 10 },
  emptyCard: { borderWidth: 1, padding: 20, gap: 10, alignItems: 'center' },
  emptyTitle: { fontSize: 16, fontWeight: '600' },
  emptySub: { fontSize: 13, textAlign: 'center', lineHeight: 19 },
  emptyActions: { flexDirection: 'row', gap: 10, marginTop: 4, width: '100%' },
  ctaBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 10 },
  ctaText: { fontSize: 13, fontWeight: '600' },
  sectionLabel: {
    fontSize: 12,
    fontWeight: '600',
    textTransform: 'uppercase',
    letterSpacing: 0.6,
    marginTop: 8,
    marginLeft: 4,
  },
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    marginTop: 8,
  },
  addCloudChip: {
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 10,
    paddingVertical: 5,
  },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10 },
  info: { flex: 1, minWidth: 0 },
  titleWithBadge: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  providerLogo: { width: 20, height: 20, borderRadius: 5 },
  cardTitle: { fontSize: 15, fontWeight: '600' },
  cardSub: { fontSize: 12, marginTop: 2, lineHeight: 17 },
  statusPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 8,
    paddingVertical: 2,
  },
  statusDot: { width: 6, height: 6, borderRadius: 3 },
  statusText: { fontSize: 11, fontWeight: '600' },
  providerBadge: {
    borderWidth: 1,
    borderRadius: 7,
    paddingHorizontal: 6,
    paddingVertical: 2,
  },
  providerBadgeText: { fontSize: 10, fontWeight: '700' },
  barTrack: { height: 6, borderRadius: 3, overflow: 'hidden' },
  barFill: { height: 6, borderRadius: 3 },
  revokeBtn: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 7 },
  ctrlPill: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 9, paddingVertical: 4 },
  bwRow: { flexDirection: 'row', gap: 12 },
  bwCell: { flex: 1 },
  bwLabel: { fontSize: 11.5 },
  bwVal: { fontSize: 19, fontWeight: '600', marginTop: 2 },
  cacheBtnRow: { flexDirection: 'row', gap: 8 },
  chipBtn: { flex: 1, borderWidth: 1, minHeight: 36, alignItems: 'center', justifyContent: 'center' },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.58)', justifyContent: 'center', padding: 18 },
  modalSheet: { padding: 18, gap: 12 },
  modalTitle: { fontSize: 18, fontWeight: '700' },
  modalBody: { fontSize: 13, lineHeight: 19 },
  infoStep: { borderWidth: 1, borderRadius: 14, padding: 12, gap: 4 },
  infoStepTitle: { fontSize: 13.5, fontWeight: '600' },
  modalActions: { flexDirection: 'row', gap: 10, marginTop: 4 },
  modalBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
});
