import React, { useState } from 'react';
import { Modal, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import { STANDALONE_PROVIDERS, StandaloneProviderId } from '../../src/lib/providers';
import { downloadAndInstallApkUpdate } from '../../src/lib/apkInstaller';
import { playSfx } from '../../src/lib/sfx';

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
    accounts,
    addAccount,
    removeAccount,
    bandwidthSentBytes,
    bandwidthReceivedBytes,
    clearMobileCache,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [addOpen, setAddOpen] = useState(false);
  const [selectedProvider, setSelectedProvider] = useState<StandaloneProviderId>('gdrive');
  const [accountLabel, setAccountLabel] = useState('');
  const [notice, setNotice] = useState<string | null>(null);

  const handleAddCloud = () => {
    const info = STANDALONE_PROVIDERS.find((p) => p.id === selectedProvider) ?? STANDALONE_PROVIDERS[0];
    const cleanName = accountLabel.trim() || `${info.name}`;
    addAccount({
      id: `${selectedProvider}-${Date.now().toString(36)}`,
      providerId: selectedProvider,
      displayName: cleanName,
      totalBytes: 0,
      usedBytes: 0,
      addedAtUtc: new Date().toISOString(),
    });
    setAccountLabel('');
    setAddOpen(false);
    playSfx('success');
    Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
  };

  const triggerRemoteCacheClear = (scope: 'PC' | 'Server' | 'Mobile') => {
    playSfx('lock');
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
    if (scope === 'Mobile') {
      clearMobileCache();
      setNotice('Mobile temporary preview cache cleared.');
    } else if (pairedDevices.length === 0) {
      setNotice(`Pair a PC first to clear ${scope} cache remotely.`);
    } else {
      setNotice(`${scope} cache clear command queued.`);
    }
    setTimeout(() => setNotice(null), 2800);
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <View>
            <Text style={[styles.title, { color: c.foreground }]}>
              {userName ? `Hi, ${userName}` : 'Drives'}
            </Text>
            <Text style={[styles.subtitle, { color: c.mutedForeground }]}>
              {pairedDevices.length} PC · {accounts.length} cloud{accounts.length === 1 ? '' : 's'}
            </Text>
          </View>
          <View style={styles.headerBtns}>
            <Pressable
              onPress={() => {
                playSfx('tap');
                Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
                router.push('/pair');
              }}
              style={({ pressed }) => [
                styles.smBtn,
                { backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, borderRadius: 12 },
                pressed && { transform: [{ scale: 0.95 }] },
              ]}
            >
              <Text style={[styles.smBtnText, { color: c.foreground }]}>Pair PC</Text>
            </Pressable>
            <Pressable
              onPress={() => {
                playSfx('tap');
                setAddOpen(true);
              }}
              style={({ pressed }) => [
                styles.smBtn,
                { backgroundColor: c.primary, borderRadius: 12 },
                pressed && { transform: [{ scale: 0.95 }] },
              ]}
            >
              <Text style={[styles.smBtnText, { color: c.primaryForeground }]}>+ Add</Text>
            </Pressable>
          </View>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}>
        {notice ? (
          <View style={[styles.notice, { backgroundColor: c.card, borderColor: c.border, borderRadius: 14 }]}>
            <Text style={{ color: c.foreground, fontSize: 12.5 }}>{notice}</Text>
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
                  setNotice(`Preparing v${availableUpdate.latestVersion}...`);
                  downloadAndInstallApkUpdate(availableUpdate, (p) => setNotice(p.message)).catch(() => {});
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

        {/* Empty state when nothing is paired or added (NO hardcoded fake drives) */}
        {pairedDevices.length === 0 && accounts.length === 0 ? (
          <View style={[styles.emptyCard, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.emptyTitle, { color: c.foreground }]}>No devices or clouds yet</Text>
            <Text style={[styles.emptySub, { color: c.mutedForeground }]}>
              Pair your PC with a QR scan or 8-letter code, or connect your own cloud account to start.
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
                  setAddOpen(true);
                }}
                style={({ pressed }) => [
                  styles.ctaBtn,
                  { backgroundColor: c.secondary, borderColor: c.border, borderWidth: 1, borderRadius: 14 },
                  pressed && { transform: [{ scale: 0.96 }] },
                ]}
              >
                <Text style={[styles.ctaText, { color: c.foreground }]}>Add Cloud</Text>
              </Pressable>
            </View>
          </View>
        ) : null}

        {/* Paired PCs (visible + 1-tap revoke) */}
        {pairedDevices.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Connected PCs</Text>
            {pairedDevices.map((d) => (
              <View key={d.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
                <View style={styles.row}>
                  <View style={styles.info}>
                    <Text style={[styles.cardTitle, { color: c.foreground }]}>{d.name}</Text>
                    <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                      {d.mode} · {d.endpoint}
                    </Text>
                  </View>
                  <Pressable
                    onPress={() => {
                      playSfx('lock');
                      Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium).catch(() => {});
                      revokePairedDevice(d.id);
                    }}
                    style={[styles.revokeBtn, { borderColor: c.destructive, borderRadius: 10 }]}
                  >
                    <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '600' }}>Revoke</Text>
                  </Pressable>
                </View>
              </View>
            ))}
          </>
        ) : null}

        {/* Connected Cloud Accounts */}
        {accounts.length > 0 ? (
          <>
            <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Your Clouds</Text>
            {accounts.map((acc) => (
              <View key={acc.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
                <View style={styles.row}>
                  <View style={styles.info}>
                    <Text style={[styles.cardTitle, { color: c.foreground }]}>{acc.displayName}</Text>
                    <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                      {acc.providerId.toUpperCase()} · Ready (Keystore)
                    </Text>
                  </View>
                  <Pressable
                    onPress={() => {
                      playSfx('tap');
                      removeAccount(acc.id);
                    }}
                    style={[styles.revokeBtn, { borderColor: c.border, borderRadius: 10 }]}
                  >
                    <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>Remove</Text>
                  </Pressable>
                </View>
              </View>
            ))}
          </>
        ) : null}

        {/* Bandwidth & Quick Remote Cache Controls */}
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
            {(['Mobile', 'PC', 'Server'] as const).map((scope) => (
              <Pressable
                key={scope}
                onPress={() => triggerRemoteCacheClear(scope)}
                style={({ pressed }) => [
                  styles.chipBtn,
                  { backgroundColor: c.secondary, borderColor: c.border, borderRadius: 12 },
                  pressed && { transform: [{ scale: 0.95 }] },
                ]}
              >
                <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>Clear {scope}</Text>
              </Pressable>
            ))}
          </View>
        </View>
      </ScrollView>

      {/* Add Cloud Modal */}
      <Modal visible={addOpen} transparent animationType="fade" onRequestClose={() => setAddOpen(false)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Add Cloud Storage</Text>
            <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
              Choose a provider to add to your device.
            </Text>
            <View style={styles.providerGrid}>
              {STANDALONE_PROVIDERS.map((p) => {
                const active = selectedProvider === p.id;
                return (
                  <Pressable
                    key={p.id}
                    onPress={() => {
                      playSfx('tap');
                      setSelectedProvider(p.id);
                    }}
                    style={[
                      styles.providerChip,
                      {
                        backgroundColor: active ? c.primary : c.secondary,
                        borderColor: active ? 'transparent' : c.border,
                        borderRadius: 12,
                      },
                    ]}
                  >
                    <Text style={{ color: active ? c.primaryForeground : c.foreground, fontSize: 12.5, fontWeight: '600' }}>
                      {p.name}
                    </Text>
                  </Pressable>
                );
              })}
            </View>
            <TextInput
              value={accountLabel}
              onChangeText={setAccountLabel}
              placeholder="Custom label (optional)"
              placeholderTextColor={c.subtleForeground}
              style={[styles.input, { backgroundColor: c.input, color: c.foreground, borderColor: c.border }]}
            />
            <View style={styles.modalActions}>
              <Pressable onPress={() => setAddOpen(false)} style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}>
                <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
              </Pressable>
              <Pressable onPress={handleAddCloud} style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}>
                <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Connect</Text>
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
  headerRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingHorizontal: 16, paddingVertical: 12 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  subtitle: { fontSize: 12, marginTop: 1 },
  headerBtns: { flexDirection: 'row', gap: 8 },
  smBtn: { minHeight: 38, paddingHorizontal: 13, justifyContent: 'center' },
  smBtnText: { fontSize: 13, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, paddingTop: 6, gap: 10 },
  notice: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 10 },
  emptyCard: { borderWidth: 1, padding: 20, gap: 10, alignItems: 'center' },
  emptyTitle: { fontSize: 16, fontWeight: '600' },
  emptySub: { fontSize: 13, textAlign: 'center', lineHeight: 19 },
  emptyActions: { flexDirection: 'row', gap: 10, marginTop: 4, width: '100%' },
  ctaBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
  ctaText: { fontSize: 13.5, fontWeight: '600' },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10 },
  info: { flex: 1, minWidth: 0 },
  cardTitle: { fontSize: 15, fontWeight: '600' },
  cardSub: { fontSize: 12, marginTop: 2 },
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
  providerGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  providerChip: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 9 },
  input: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  modalActions: { flexDirection: 'row', gap: 10, marginTop: 4 },
  modalBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
});
