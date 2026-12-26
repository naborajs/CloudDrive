import React, { useEffect, useState } from 'react';
import { Linking, Modal, Pressable, ScrollView, StyleSheet, Switch, Text, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Constants from 'expo-constants';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { ThemeSliderToggle } from '../../src/components/ThemeSliderToggle';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { ThemeModePreference } from '../../src/theme/registry';
import { useAppState } from '../../src/components/AppStateContext';
import { checkForAppUpdate, UpdateCheckResult } from '../../src/lib/updateChecker';
import {
  downloadAndInstallApkUpdate,
  isUpdateDownloadInFlight,
  subscribeUpdateProgress,
} from '../../src/lib/apkInstaller';
import { requestNotificationPermission } from '../../src/lib/notifications';
import { CACHE_BUDGET_OPTIONS } from '../../src/lib/cacheManager';
import {
  isIgnoringBatteryOptimizations,
  requestBatteryOptimizationExemption,
} from '../../src/lib/backgroundTransfer';
import { playSfx } from '../../src/lib/sfx';
import { ClientSecurityReport, inspectClientSecurity } from '../../src/lib/securityHardening';
import { CompanionApiClient, CompanionSecurityStatus } from '../../src/lib/companionClient';
import { getDeviceToken } from '../../src/lib/secureTokens';

const APP_VERSION = Constants.expoConfig?.version ?? '2.2.10';

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

export default function SettingsScreen() {
  const { theme, families, familyId, setFamilyId, mode, setMode } = useAppTheme();
  const {
    userName,
    setUserName,
    notificationsEnabled,
    setNotificationsEnabled,
    availableUpdate,
    readyApk,
    refreshReadyApk,
    soundEnabled,
    setSoundEnabled,
    telemetryEnabled,
    setTelemetryEnabled,
    cacheFolderLabel,
    setCacheFolderLabel,
    tempCacheBytes,
    maxCacheBytes,
    setMaxCacheBytes,
    clearMobileCache,
    pairedDevices,
    deviceOnlineMap,
    revokePairedDevice,
    remoteDrives,
    syncedAccounts,
    starPromptDismissed,
    dismissStarPrompt,
    publicStats,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;

  const [nameDraft, setNameDraft] = useState(userName);
  const [nameSavedMsg, setNameSavedMsg] = useState('');
  const [privacyOpen, setPrivacyOpen] = useState(false);
  const [updateMsg, setUpdateMsg] = useState(`v${APP_VERSION}`);
  const [pendingUpdate, setPendingUpdate] = useState<UpdateCheckResult | null>(null);
  const [downloadingUpdate, setDownloadingUpdate] = useState(false);
  const [updatePercent, setUpdatePercent] = useState(0);
  const [batteryExempt, setBatteryExempt] = useState(false);
  const [secReport, setSecReport] = useState<ClientSecurityReport | null>(null);
  const [pcSec, setPcSec] = useState<CompanionSecurityStatus | null>(null);

  useEffect(() => {
    let cancelled = false;
    isIgnoringBatteryOptimizations()
      .then((ok) => {
        if (!cancelled) setBatteryExempt(ok);
      })
      .catch(() => {});
    inspectClientSecurity()
      .then((r) => {
        if (!cancelled) setSecReport(r);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    const dev = pairedDevices.find((d) => deviceOnlineMap[d.id] === true) ?? pairedDevices[0];
    if (!dev) {
      setPcSec(null);
      return;
    }
    let cancelled = false;
    getDeviceToken(dev.id)
      .then((tok) => {
        if (!tok) return null;
        return new CompanionApiClient({ endpoint: dev.endpoint, bearerToken: tok, timeoutMs: 5000 }).securityStatus();
      })
      .then((st) => {
        if (!cancelled) setPcSec(st);
      })
      .catch(() => {
        if (!cancelled) setPcSec(null);
      });
    return () => {
      cancelled = true;
    };
  }, [deviceOnlineMap, pairedDevices]);

  useEffect(() => {
    setNameDraft(userName);
  }, [userName]);

  useEffect(() => {
    if (availableUpdate?.hasUpdate) {
      setPendingUpdate(availableUpdate);
      setUpdateMsg(
        readyApk
          ? `v${availableUpdate.latestVersion} downloaded & ready to install`
          : isUpdateDownloadInFlight(availableUpdate.latestVersion)
            ? `Downloading v${availableUpdate.latestVersion}...`
            : `v${availableUpdate.latestVersion} available`
      );
    }
  }, [availableUpdate, readyApk]);

  useEffect(() => {
    return subscribeUpdateProgress((p) => {
      setUpdateMsg(p.message);
      setUpdatePercent(p.percent || 0);
      if (p.stage === 'downloading' || p.stage === 'verifying') {
        setDownloadingUpdate(true);
      } else {
        setDownloadingUpdate(false);
        if (p.stage === 'ready') refreshReadyApk().catch(() => {});
      }
    });
  }, [refreshReadyApk]);

  const totalConfiguredBytes = remoteDrives.reduce((s, a) => s + a.totalBytes, 0) + syncedAccounts.reduce((s, a) => s + a.totalBytes, 0);
  const usedConfiguredBytes = remoteDrives.reduce((s, a) => s + a.usedBytes, 0) + syncedAccounts.reduce((s, a) => s + a.usedBytes, 0);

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
    if (!pendingUpdate) return;
    if (downloadingUpdate && !readyApk) return;
    playSfx('tap');
    if (!readyApk) setDownloadingUpdate(true);
    try {
      const res = await downloadAndInstallApkUpdate(pendingUpdate);
      await refreshReadyApk();
      if (res.ok) playSfx('success');
      else playSfx('error');
    } finally {
      setDownloadingUpdate(false);
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Settings</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>Themes, updates &amp; privacy</Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}>
        {/* Profile Name */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Profile</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <TextInput
              value={nameDraft}
              onChangeText={(t) => {
                setNameDraft(t);
                if (nameSavedMsg) setNameSavedMsg('');
              }}
              placeholder="Your display name"
              placeholderTextColor={c.subtleForeground}
              autoCapitalize="words"
              maxLength={40}
              style={[
                styles.nameInput,
                { color: c.foreground, backgroundColor: c.input, borderColor: c.border },
              ]}
            />
            <Pressable
              onPress={() => {
                playSfx('success');
                setUserName(nameDraft);
                setNameSavedMsg('Saved');
                setTimeout(() => setNameSavedMsg(''), 1800);
              }}
              style={[styles.smBtn, { backgroundColor: c.primary, borderColor: 'transparent' }]}
            >
              <Text style={{ color: c.primaryForeground, fontSize: 12, fontWeight: '600' }}>
                {nameSavedMsg || 'Save'}
              </Text>
            </Pressable>
          </View>
        </View>

        {/* Draggable Theme Name Toggle + Light/Dark/System Toggle */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Theme</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>Drag or tap to switch theme</Text>
          <ThemeSliderToggle
            theme={theme}
            accessibilityLabel="Color theme"
            options={families.map((fam) => ({
              id: fam.familyId,
              label: fam.familyName.replace('Graphite Mono', 'Graphite').replace('Signal Ember', 'Signal'),
            }))}
            selectedId={familyId}
            onSelect={(id) => {
              playSfx('tap');
              setFamilyId(id);
            }}
          />
          <ThemeSliderToggle
            theme={theme}
            accessibilityLabel="Appearance mode"
            options={(['light', 'dark', 'system'] as ThemeModePreference[]).map((m) => ({
              id: m,
              label: m.charAt(0).toUpperCase() + m.slice(1),
            }))}
            selectedId={mode}
            onSelect={(id) => {
              playSfx('tap');
              setMode(id as ThemeModePreference);
            }}
          />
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
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Update Notifications</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Alert when a new release or backup completes</Text>
            </View>
            <Switch
              value={notificationsEnabled}
              onValueChange={async (v) => {
                playSfx('tap');
                if (v) {
                  const res = await requestNotificationPermission();
                  setNotificationsEnabled(res === 'granted' || res === 'unsupported');
                } else {
                  setNotificationsEnabled(false);
                }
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
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                {formatBytes(tempCacheBytes)} / {formatBytes(maxCacheBytes)} (auto LRU cleanup)
              </Text>
            </View>
            <Pressable
              onPress={() => {
                playSfx('lock');
                clearMobileCache();
              }}
              style={[styles.smBtn, { backgroundColor: c.secondary, borderColor: c.destructive }]}
            >
              <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '700' }}>Clear</Text>
            </Pressable>
          </View>
          <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6, paddingTop: 2 }}>
            {CACHE_BUDGET_OPTIONS.map((opt) => {
              const active = maxCacheBytes === opt.bytes;
              return (
                <Pressable
                  key={opt.label}
                  onPress={() => {
                    playSfx('tap');
                    setMaxCacheBytes(opt.bytes);
                  }}
                  style={[
                    styles.smBtn,
                    {
                      backgroundColor: active ? c.primary : c.secondary,
                      borderColor: active ? 'transparent' : c.border,
                      paddingHorizontal: 10,
                      paddingVertical: 5,
                    },
                  ]}
                >
                  <Text style={{ color: active ? c.primaryForeground : c.foreground, fontSize: 11.5, fontWeight: '600' }}>
                    {opt.label}
                  </Text>
                </Pressable>
              );
            })}
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Background Uploads &amp; Downloads</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                {batteryExempt
                  ? 'Unrestricted — large transfers keep running when minimized'
                  : 'Allow unrestricted background mode for 100 GB transfers'}
              </Text>
            </View>
            <Pressable
              onPress={async () => {
                playSfx('tap');
                await requestBatteryOptimizationExemption();
                const ok = await isIgnoringBatteryOptimizations();
                setBatteryExempt(ok);
              }}
              style={[
                styles.smBtn,
                {
                  backgroundColor: batteryExempt ? 'rgba(16,185,129,0.14)' : c.primary,
                  borderColor: batteryExempt ? '#10B981' : 'transparent',
                },
              ]}
            >
              <Text style={{ color: batteryExempt ? '#10B981' : c.primaryForeground, fontSize: 11.5, fontWeight: '700' }}>
                {batteryExempt ? 'Active' : 'Allow'}
              </Text>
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
                  onPress={async () => {
                    playSfx('lock');
                    const res = await revokePairedDevice(d.id);
                    setUpdateMsg(res.message);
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
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Active 30d</Text>
            </View>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.desktopInstalls ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Desktop</Text>
            </View>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.mobileInstalls ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Mobile</Text>
            </View>
            <View style={styles.statCell}>
              <Text style={[styles.statVal, { color: c.foreground }]}>{publicStats.githubDownloads ?? '—'}</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Downloads</Text>
            </View>
          </View>
        </View>

        {/* Security & Anti-Tamper Protection */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Security &amp; Protection</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          {(secReport?.checks ?? []).map((chk, idx) => (
            <View
              key={chk.id}
              style={[styles.row, idx > 0 ? [styles.sep, { borderTopColor: c.border }] : null]}
            >
              <View style={{ flex: 1 }}>
                <Text style={[styles.rowTitle, { color: c.foreground }]}>{chk.label}</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>{chk.detail}</Text>
              </View>
              <Text style={{ color: chk.ok ? '#10B981' : '#F59E0B', fontSize: 12, fontWeight: '700' }}>
                {chk.ok ? 'OK' : 'WARN'}
              </Text>
            </View>
          ))}
          {pcSec ? (
            <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
              <View style={{ flex: 1 }}>
                <Text style={[styles.rowTitle, { color: c.foreground }]}>PC Canary Tripwire</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {pcSec.canaryHits} decoy hit(s) · {pcSec.activeBlockedIps} blocked IP(s) · Rate limit active
                </Text>
              </View>
              <Text style={{ color: '#10B981', fontSize: 12, fontWeight: '700' }}>LIVE</Text>
            </View>
          ) : null}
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
                  disabled={downloadingUpdate && !readyApk}
                  style={[styles.smBtn, { backgroundColor: readyApk ? '#10B981' : '#2563EB', borderColor: 'transparent' }]}
                >
                  <Text style={{ color: '#FFFFFF', fontSize: 12, fontWeight: '700' }}>
                    {readyApk ? 'Install Now' : downloadingUpdate ? `${updatePercent}%` : 'Download'}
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
          {downloadingUpdate && !readyApk ? (
            <View style={{ height: 6, borderRadius: 3, backgroundColor: c.muted, overflow: 'hidden', marginTop: 4 }}>
              <View style={{ height: 6, borderRadius: 3, width: `${Math.max(2, Math.min(100, updatePercent))}%`, backgroundColor: '#2563EB' }} />
            </View>
          ) : null}
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.rowTitle, { color: c.foreground }]}>Update Data Protection</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Connections, theme &amp; settings persist across updates.</Text>
            </View>
          </View>
        </View>

        {/* GitHub Links & Subtle Star Prompt */}
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>GitHub &amp; Open Source</Text>
        {!starPromptDismissed ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: '#F59E0B', borderRadius: theme.radius.card }]}>
            <View style={styles.row}>
              <View style={{ flex: 1 }}>
                <Text style={[styles.rowTitle, { color: c.foreground }]}>Enjoying NS Cloud Drive?</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  A quick star on GitHub helps others discover this open-source project.
                </Text>
              </View>
            </View>
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <Pressable
                onPress={() => {
                  playSfx('success');
                  Linking.openURL('https://github.com/naborajs/CloudDrive').catch(() => {});
                }}
                style={[styles.smBtn, { backgroundColor: '#F59E0B', borderColor: 'transparent' }]}
              >
                <Text style={{ color: '#111827', fontSize: 12, fontWeight: '700' }}>★ Star on GitHub</Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  dismissStarPrompt();
                }}
                style={[styles.smBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>Dismiss</Text>
              </Pressable>
            </View>
          </View>
        ) : null}
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Pressable
            onPress={() => Linking.openURL('https://github.com/naborajs/CloudDrive').catch(() => {})}
            style={styles.row}
          >
            <Text style={[styles.rowTitle, { color: c.foreground }]}>GitHub Repository</Text>
            <Text style={{ color: c.mutedForeground }}>Open ›</Text>
          </Pressable>
          <Pressable
            onPress={() => Linking.openURL('https://github.com/naborajs/CloudDrive/releases').catch(() => {})}
            style={[styles.row, styles.sep, { borderTopColor: c.border }]}
          >
            <Text style={[styles.rowTitle, { color: c.foreground }]}>Releases &amp; Changelog</Text>
            <Text style={{ color: c.mutedForeground }}>View ›</Text>
          </Pressable>
          <Pressable
            onPress={() => Linking.openURL('https://github.com/naborajs/CloudDrive/issues').catch(() => {})}
            style={[styles.row, styles.sep, { borderTopColor: c.border }]}
          >
            <Text style={[styles.rowTitle, { color: c.foreground }]}>Report Bug / Feature Request</Text>
            <Text style={{ color: c.mutedForeground }}>Open ›</Text>
          </Pressable>
        </View>
      </ScrollView>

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
  nameInput: { flex: 1, borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 8, fontSize: 15 },
  statsRow: { flexDirection: 'row', gap: 8, paddingVertical: 4 },
  statCell: { flex: 1, alignItems: 'center' },
  statVal: { fontSize: 20, fontWeight: '700' },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.6)', justifyContent: 'center', padding: 20 },
  dropdownSheet: { padding: 16, gap: 6 },
  modalTitle: { fontSize: 17, fontWeight: '700', marginBottom: 4 },
  dropdownOption: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', paddingVertical: 12, paddingHorizontal: 12, borderRadius: 10 },
  closeBtn: { minHeight: 42, alignItems: 'center', justifyContent: 'center', marginTop: 10 },
});
