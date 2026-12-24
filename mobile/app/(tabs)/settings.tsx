import React, { useState } from 'react';
import { Linking, Modal, Pressable, ScrollView, StyleSheet, Switch, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Constants from 'expo-constants';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { ThemeModePreference } from '../../src/theme/registry';
import { useAppState } from '../../src/components/AppStateContext';
import { checkForAppUpdate, UpdateCheckResult } from '../../src/lib/updateChecker';
import { downloadAndInstallApkUpdate } from '../../src/lib/apkInstaller';
import { playSfx } from '../../src/lib/sfx';

const APP_VERSION = Constants.expoConfig?.version ?? '2.2.0';

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

export default function SettingsScreen() {
  const { theme, families, familyId, setFamilyId, mode, setMode } = useAppTheme();
  const {
    soundEnabled,
    setSoundEnabled,
    telemetryEnabled,
    setTelemetryEnabled,
    cacheFolderLabel,
    setCacheFolderLabel,
    tempCacheBytes,
    clearMobileCache,
    pairedDevices,
    revokePairedDevice,
    accounts,
    publicStats,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;

  const [themeDropdownOpen, setThemeDropdownOpen] = useState(false);
  const [privacyOpen, setPrivacyOpen] = useState(false);
  const [updateMsg, setUpdateMsg] = useState(`v${APP_VERSION}`);
  const [pendingUpdate, setPendingUpdate] = useState<UpdateCheckResult | null>(null);
  const [downloadingUpdate, setDownloadingUpdate] = useState(false);

  const currentFamilyName = families.find((f) => f.familyId === familyId)?.familyName ?? 'Graphite Mono';
  const totalConfiguredBytes = accounts.reduce((s, a) => s + a.totalBytes, 0);
  const usedConfiguredBytes = accounts.reduce((s, a) => s + a.usedBytes, 0);

  const handleCheckUpdate = async () => {
    playSfx('tap');
    setUpdateMsg('Checking...');
    try {
      const res = await checkForAppUpdate(APP_VERSION);
      playSfx('success');
      if (res.hasUpdate) {
        setPendingUpdate(res);
        setUpdateMsg(`v${res.latestVersion} ready`);
      } else {
        setPendingUpdate(null);
        setUpdateMsg(`Up to date (v${res.latestVersion})`);
      }
    } catch {
      playSfx('error');
      setUpdateMsg('Could not check updates');
    }
  };

  const handleInstallUpdate = async () => {
    if (!pendingUpdate || downloadingUpdate) return;
    playSfx('tap');
    setDownloadingUpdate(true);
    try {
      const res = await downloadAndInstallApkUpdate(pendingUpdate, (p) => setUpdateMsg(p.message));
      if (res.ok) playSfx('success');
      else playSfx('error');
    } finally {
      setDownloadingUpdate(false);
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientA }]} />

      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Settings</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>Compact controls for theme, cache &amp; privacy</Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}>
        {/* Compact Theme Name Dropdown + Light/Dark/System toggle */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Appearance</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <Text style={[styles.rowTitle, { color: c.foreground }]}>Color Theme</Text>
            <Pressable
              onPress={() => {
                playSfx('tap');
                setThemeDropdownOpen(true);
              }}
              style={[styles.dropdownBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>
                {currentFamilyName} ▾
              </Text>
            </Pressable>
          </View>
          <View style={[styles.segRow, { backgroundColor: c.muted, borderColor: c.border }]}>
            {(['light', 'dark', 'system'] as ThemeModePreference[]).map((m) => {
              const active = mode === m;
              return (
                <Pressable
                  key={m}
                  onPress={() => {
                    playSfx('tap');
                    Haptics.selectionAsync().catch(() => {});
                    setMode(m);
                  }}
                  style={[
                    styles.segBtn,
                    active && { backgroundColor: c.card },
                  ]}
                >
                  <Text style={{ color: active ? c.foreground : c.mutedForeground, fontSize: 12.5, fontWeight: '600', textTransform: 'capitalize' }}>
                    {m}
                  </Text>
                </Pressable>
              );
            })}
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <Text style={[styles.rowTitle, { color: c.foreground }]}>Sound Effects</Text>
            <Switch
              value={soundEnabled}
              onValueChange={(v) => {
                setSoundEnabled(v);
                if (v) playSfx('tap');
              }}
              trackColor={{ false: c.muted, true: c.primary }}
            />
          </View>
        </View>

        {/* Storage & Mobile Cache (with SD Card option) */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Storage &amp; Cache</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Total / Available</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                {totalConfiguredBytes > 0
                  ? `${formatBytes(totalConfiguredBytes - usedConfiguredBytes)} free of ${formatBytes(totalConfiguredBytes)}`
                  : 'Connect a cloud drive to sync quota'}
              </Text>
            </View>
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Cache Location</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>{cacheFolderLabel}</Text>
            </View>
            <Pressable
              onPress={() => {
                playSfx('tap');
                setCacheFolderLabel(
                  cacheFolderLabel === 'Internal App Cache'
                    ? 'MicroSD Card / NSCloudCache'
                    : 'Internal App Cache'
                );
              }}
              style={[styles.smBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>Switch</Text>
            </Pressable>
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Temporary Preview Cache</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>{formatBytes(tempCacheBytes)}</Text>
            </View>
            <Pressable
              onPress={() => {
                playSfx('lock');
                clearMobileCache();
              }}
              style={[styles.smBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>Clear</Text>
            </Pressable>
          </View>
        </View>

        {/* Connected Devices (Revoke from mobile) */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Connected Devices</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          {pairedDevices.length === 0 ? (
            <Text style={[styles.sub, { color: c.mutedForeground }]}>No PC paired.</Text>
          ) : (
            pairedDevices.map((d) => (
              <View key={d.id} style={styles.row}>
                <View style={{ flex: 1 }}>
                  <Text style={[styles.rowTitle, { color: c.foreground }]}>{d.name}</Text>
                  <Text style={[styles.sub, { color: c.mutedForeground }]}>{d.mode}</Text>
                </View>
                <Pressable
                  onPress={() => {
                    playSfx('lock');
                    revokePairedDevice(d.id);
                  }}
                  style={[styles.smBtn, { borderColor: c.destructive }]}
                >
                  <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '600' }}>Revoke</Text>
                </Pressable>
              </View>
            ))
          )}
        </View>

        {/* Live App Stats (Active Users & Total Downloads) */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Community Stats</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.statsRow}>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.active30d ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Active Users</Text>
            </View>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.totalInstalls ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Installs</Text>
            </View>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.githubDownloads ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Downloads</Text>
            </View>
          </View>
        </View>

        {/* Privacy & Updates */}
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Anonymous Usage Count</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Aggregate only; never files or tokens</Text>
            </View>
            <Switch
              value={telemetryEnabled}
              onValueChange={(v) => {
                playSfx('tap');
                setTelemetryEnabled(v);
              }}
              trackColor={{ false: c.muted, true: c.primary }}
            />
          </View>
          <Pressable onPress={() => setPrivacyOpen(true)} style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <Text style={[styles.rowTitle, { color: c.foreground }]}>Privacy Policy</Text>
            <Text style={{ color: c.mutedForeground }}>View ›</Text>
          </Pressable>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>App Updates</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>{updateMsg}</Text>
            </View>
            {pendingUpdate ? (
              <View style={{ flexDirection: 'row', gap: 6 }}>
                <Pressable
                  onPress={handleInstallUpdate}
                  disabled={downloadingUpdate}
                  style={[styles.smBtn, { backgroundColor: c.primary, borderColor: 'transparent' }]}
                >
                  <Text style={{ color: c.primaryForeground, fontSize: 12, fontWeight: '600' }}>
                    {downloadingUpdate ? 'Updating...' : 'Install'}
                  </Text>
                </Pressable>
                <Pressable
                  onPress={() => Linking.openURL(pendingUpdate.releaseUrl).catch(() => {})}
                  style={[styles.smBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
                >
                  <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>GitHub</Text>
                </Pressable>
              </View>
            ) : (
              <Pressable onPress={handleCheckUpdate} style={[styles.smBtn, { backgroundColor: c.primary, borderColor: 'transparent' }]}>
                <Text style={{ color: c.primaryForeground, fontSize: 12, fontWeight: '600' }}>Check</Text>
              </Pressable>
            )}
          </View>
        </View>
      </ScrollView>

      {/* Simple Name-Only Theme Dropdown Modal */}
      <Modal visible={themeDropdownOpen} transparent animationType="fade" onRequestClose={() => setThemeDropdownOpen(false)}>
        <Pressable style={styles.modalBackdrop} onPress={() => setThemeDropdownOpen(false)}>
          <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.dropdownSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Select Color Theme</Text>
            {families.map((fam) => {
              const active = fam.familyId === familyId;
              return (
                <Pressable
                  key={fam.familyId}
                  onPress={() => {
                    playSfx('tap');
                    Haptics.selectionAsync().catch(() => {});
                    setFamilyId(fam.familyId);
                    setThemeDropdownOpen(false);
                  }}
                  style={[
                    styles.dropdownOption,
                    active && { backgroundColor: c.secondary },
                  ]}
                >
                  <Text style={{ color: c.foreground, fontSize: 15, fontWeight: active ? '700' : '500' }}>
                    {fam.familyName}
                  </Text>
                  {active ? <Text style={{ color: c.primary, fontWeight: '700' }}>✓</Text> : null}
                </Pressable>
              );
            })}
          </LiquidGlassSurface>
        </Pressable>
      </Modal>

      {/* Privacy Policy Modal */}
      <Modal visible={privacyOpen} transparent animationType="fade" onRequestClose={() => setPrivacyOpen(false)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={24} contentStyle={styles.dropdownSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Privacy Policy</Text>
            <Text style={[styles.sub, { color: c.mutedForeground, lineHeight: 19 }]}>
              • Zero tracking of file names, paths, emails, tokens, or passwords.{'\n'}
              • 8-letter pairing codes &amp; QR sessions expire in 2 minutes and require active Desktop approval.{'\n'}
              • Personal Vault lock (preview) stores only a salted local password verifier and metadata index; full client-side AES-256-GCM file encryption &amp; cloud upload will arrive in a future update.{'\n'}
              • Camera is used only for QR scanning; biometrics unlock only your local Vault.{'\n'}
              • Anonymous usage counts are aggregate-only and opt-out.
            </Text>
            <Pressable
              onPress={() => setPrivacyOpen(false)}
              style={[styles.closeBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
            >
              <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Close</Text>
            </Pressable>
          </LiquidGlassSurface>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 260, height: 260, borderRadius: 130, top: -70, right: -60 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerBody: { padding: 14 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  sub: { fontSize: 12, marginTop: 2 },
  scroll: { paddingHorizontal: 14, paddingTop: 4, gap: 10 },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  card: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 10, gap: 8 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10, paddingVertical: 4 },
  sep: { borderTopWidth: 1, paddingTop: 10 },
  rowTitle: { fontSize: 14.5, fontWeight: '500' },
  dropdownBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 8 },
  segRow: { flexDirection: 'row', borderWidth: 1, borderRadius: 12, padding: 3, gap: 3 },
  segBtn: { flex: 1, minHeight: 34, borderRadius: 9, alignItems: 'center', justifyContent: 'center' },
  smBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 7 },
  statsRow: { flexDirection: 'row', gap: 8, paddingVertical: 4 },
  statCell: { flex: 1, alignItems: 'center' },
  statVal: { fontSize: 20, fontWeight: '700' },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.6)', justifyContent: 'center', padding: 20 },
  dropdownSheet: { padding: 16, gap: 6 },
  modalTitle: { fontSize: 17, fontWeight: '700', marginBottom: 4 },
  dropdownOption: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingVertical: 12, paddingHorizontal: 12, borderRadius: 10 },
  closeBtn: { minHeight: 42, alignItems: 'center', justifyContent: 'center', marginTop: 10 },
});
