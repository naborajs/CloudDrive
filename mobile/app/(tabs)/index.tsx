import React, { useState } from 'react';
import {
  ActivityIndicator,
  Modal,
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
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import { CompanionApiClient } from '../../src/lib/companionClient';
import { getDeviceToken } from '../../src/lib/secureTokens';
import { downloadAndInstallApkUpdate } from '../../src/lib/apkInstaller';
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
    notificationsEnabled,
    availableUpdate,
    dismissedUpdateVersion,
    dismissUpdateBanner,
    pairedDevices,
    revokePairedDevice,
    deviceOnlineMap,
    remoteDrives,
    drivesRefreshing,
    drivesError,
    refreshRemoteDrives,
    syncedAccounts,
    bandwidthSentBytes,
    bandwidthReceivedBytes,
    clearMobileCache,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [cloudInfoOpen, setCloudInfoOpen] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [revokingId, setRevokingId] = useState<string | null>(null);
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

  const hasNothing = pairedDevices.length === 0 && syncedAccounts.length === 0;
  const driveSummary =
    `${pairedDevices.length} PC · ${remoteDrives.length} drive${remoteDrives.length === 1 ? '' : 's'}` +
    (syncedAccounts.length > 0 ? ` · ${syncedAccounts.length} synced` : '');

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
        contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}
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
        {notice ? (
          <View style={[styles.notice, { backgroundColor: c.card, borderColor: c.border, borderRadius: 14 }]}>
            <Text style={{ color: c.foreground, fontSize: 12.5, lineHeight: 18 }}>{notice}</Text>
          </View>
        ) : null}

        {drivesError ? (
          <View style={[styles.notice, { backgroundColor: c.card, borderColor: c.warning, borderRadius: 14 }]}>
            <Text style={{ color: c.warning, fontSize: 12.5, lineHeight: 18 }}>{drivesError}</Text>
          </View>
        ) : null}

        {notificationsEnabled &&
        availableUpdate?.hasUpdate &&
        dismissedUpdateVersion !== availableUpdate.latestVersion ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.primary, borderRadius: theme.radius.card }]}>
            <View style={styles.row}>
              <View style={styles.info}>
                <Text style={[styles.cardTitle, { color: c.foreground }]}>
                  Update ready: v{availableUpdate.latestVersion}
                </Text>
                <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                  Install verified update right from the app.
                </Text>
              </View>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  showNotice(`Preparing v${availableUpdate.latestVersion}...`);
                  downloadAndInstallApkUpdate(availableUpdate, (p) => showNotice(p.message)).catch(() => {});
                }}
                style={[styles.smBtn, { backgroundColor: c.primary, borderRadius: 10 }]}
              >
                <Text style={[styles.smBtnText, { color: c.primaryForeground }]}>Install</Text>
              </Pressable>
              <Pressable
                onPress={() => dismissUpdateBanner(availableUpdate.latestVersion)}
                style={[styles.revokeBtn, { borderColor: c.border, borderRadius: 10 }]}
              >
                <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>Dismiss</Text>
              </Pressable>
            </View>
          </View>
        ) : null}

        {/* Honest empty state when nothing is paired or synced */}
        {hasNothing ? (
          <View style={[styles.emptyCard, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.emptyTitle, { color: c.foreground }]}>No PCs or clouds connected</Text>
            <Text style={[styles.emptySub, { color: c.mutedForeground }]}>
              Pair your Windows PC with a QR scan or 8-letter code to browse real drives, or view how direct cloud login works.
            </Text>
            <View style={styles.emptyActions}>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  router.push('/pair');
                }}
                style={({ pressed }) => [
                  styles.ctaBtn,
                  { backgroundColor: c.primary, borderRadius: 14 },
                  pressed && { transform: [{ scale: 0.96 }] },
                ]}
              >
                <Text style={[styles.ctaText, { color: c.primaryForeground }]}>Pair with PC</Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  setCloudInfoOpen(true);
                }}
                style={({ pressed }) => [
                  styles.ctaBtn,
                  { backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, borderRadius: 14 },
                  pressed && { transform: [{ scale: 0.96 }] },
                ]}
              >
                <Text style={[styles.ctaText, { color: c.foreground }]}>Direct Cloud Info</Text>
              </Pressable>
            </View>
          </View>
        ) : null}

        {/* Connected PCs */}
        {pairedDevices.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Connected PCs</Text>
            {pairedDevices.map((d) => {
              const knownOnline = deviceOnlineMap[d.id];
              const isChecking = drivesRefreshing && knownOnline === undefined;
              const isOnline = knownOnline === true;
              const statusColor = isChecking ? c.mutedForeground : isOnline ? c.success : c.destructive;
              const statusLabel = isChecking ? 'Checking' : isOnline ? 'Online' : 'Offline';

              return (
                <View
                  key={d.id}
                  style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}
                >
                  <View style={styles.row}>
                    <View style={styles.info}>
                      <View style={styles.titleWithBadge}>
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
                        <Text numberOfLines={1} style={[styles.cardTitle, { color: c.foreground, flexShrink: 1 }]}>
                          {d.name}
                        </Text>
                        <View style={[styles.providerBadge, { backgroundColor: c.secondary, borderColor: c.border }]}>
                          <Text style={[styles.providerBadgeText, { color: c.foreground }]}>
                            {d.provider.toUpperCase()}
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

      {/* Honest Direct Cloud Info Modal (no fake logins) */}
      <Modal visible={cloudInfoOpen} transparent animationType="fade" onRequestClose={() => setCloudInfoOpen(false)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Connecting Cloud Accounts</Text>
            <Text style={[styles.modalBody, { color: c.mutedForeground }]}>
              NS Cloud Drive never adds placeholder or fake cloud logins. To use Google Drive, TeraBox, VPS, or S3 right now:
            </Text>
            <View style={[styles.infoStep, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.infoStepTitle, { color: c.foreground }]}>1. Pair PC with "PC + Sync Keys"</Text>
              <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                Scan the QR code or enter your 8-letter code on Windows with Sync Keys enabled to securely transfer your existing PC cloud accounts into your phone's Keystore (end-to-end encrypted).
              </Text>
            </View>
            <View style={[styles.infoStep, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.infoStepTitle, { color: c.foreground }]}>2. Direct Mobile OAuth (Coming Soon)</Text>
              <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                Standalone sign-in flows for Google Drive, TeraBox, SFTP, and S3 directly on Android without a PC are not enabled yet.
              </Text>
            </View>
            <View style={styles.modalActions}>
              <Pressable
                onPress={() => setCloudInfoOpen(false)}
                style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '600' }}>Close</Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  setCloudInfoOpen(false);
                  playSfx('tap');
                  router.push('/pair');
                }}
                style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Pair with PC</Text>
              </Pressable>
            </View>
          </LiquidGlassSurface>
        </View>
      </Modal>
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
  card: { borderWidth: 1, padding: 14, gap: 10 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10 },
  info: { flex: 1, minWidth: 0 },
  titleWithBadge: { flexDirection: 'row', alignItems: 'center', gap: 8 },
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
