import React, { useMemo, useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Switch, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as DocumentPicker from 'expo-document-picker';
import { File as ExpoFile } from 'expo-file-system';
import * as Crypto from 'expo-crypto';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import { BackupConstraints } from '../../src/lib/backupEngine';
import { CompanionApiClient } from '../../src/lib/companionClient';
import { getDeviceToken } from '../../src/lib/secureTokens';
import { getProviderBadge } from '../../src/lib/sourceBadges';
import { playSfx } from '../../src/lib/sfx';

const UPLOAD_CHUNK_BYTES = 512 * 1024;

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

function bytesToHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export default function BackupScreen() {
  const { theme } = useAppTheme();
  const {
    shares,
    revokeShare,
    bandwidthSentBytes,
    bandwidthReceivedBytes,
    remoteDrives,
    standaloneAccounts,
    backupRules,
    setBackupRules,
    backupConstraints,
    setBackupConstraints,
    recordBandwidth,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const isDark = theme.polarity === 'dark';

  const [selectedDriveKey, setSelectedDriveKey] = useState<string>('');
  const [busyMsg, setBusyMsg] = useState<string | null>(null);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);

  const destinationDrives = useMemo(
    () => remoteDrives.map((d) => ({ key: `${d.deviceId}:${d.id}`, drive: d })),
    [remoteDrives]
  );

  const activeDest = useMemo(() => {
    if (destinationDrives.length === 0) return null;
    return destinationDrives.find((x) => x.key === selectedDriveKey)?.drive ?? destinationDrives[0].drive;
  }, [destinationDrives, selectedDriveKey]);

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
      let totalBytes = 0;

      for (const asset of res.assets) {
        setBusyMsg(`Backing up ${asset.name} (${uploadedCount + 1}/${res.assets.length})...`);
        const fileBytes = await new ExpoFile(asset.uri).bytes();
        const sha = bytesToHex(await Crypto.digest(Crypto.CryptoDigestAlgorithm.SHA256, fileBytes));
        const destPath = `MobileBackups/${asset.name}`;
        const { uploadId } = await client.initUpload(activeDest.id, destPath, fileBytes.byteLength, sha);
        let offset = 0;
        while (offset < fileBytes.byteLength) {
          const end = Math.min(offset + UPLOAD_CHUNK_BYTES, fileBytes.byteLength);
          await client.uploadChunk(uploadId, offset, fileBytes.subarray(offset, end));
          offset = end;
        }
        await client.completeUpload(uploadId);
        recordBandwidth(fileBytes.byteLength, 0);
        uploadedCount += 1;
        totalBytes += fileBytes.byteLength;
      }
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setStatusMsg(`Backed up ${uploadedCount} file(s) (${formatBytes(totalBytes)}) to ${activeDest.name}/MobileBackups.`);
    } catch (err) {
      playSfx('error');
      setStatusMsg(err instanceof Error ? err.message : 'Backup failed.');
    } finally {
      setBusyMsg(null);
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Photos &amp; Auto-Backup</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            SHA-256 deduplicated · Route backups to any PC or cloud drive
          </Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.bwRow}>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Uploaded</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{formatBytes(bandwidthSentBytes)}</Text>
            </View>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Downloaded</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{formatBytes(bandwidthReceivedBytes)}</Text>
            </View>
            <View style={styles.bwCell}>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Targets</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>
                {remoteDrives.length + standaloneAccounts.length}
              </Text>
            </View>
          </View>
        </View>

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Backup Destination</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card, gap: 10 }]}>
          {destinationDrives.length === 0 ? (
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              Pair your PC to pick a live destination (Google Drive, TeraBox, VPS, or Local PC).
            </Text>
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
          <Pressable
            disabled={Boolean(busyMsg)}
            onPress={handleBackupNow}
            style={[styles.ctaBtn, { backgroundColor: c.primary, opacity: activeDest ? 1 : 0.6 }]}
          >
            {busyMsg ? (
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
                <ActivityIndicator size="small" color={c.primaryForeground} />
                <Text style={{ color: c.primaryForeground, fontWeight: '600', fontSize: 13 }}>{busyMsg}</Text>
              </View>
            ) : (
              <Text style={{ color: c.primaryForeground, fontWeight: '700', fontSize: 13.5 }}>
                Pick Files &amp; Back Up Now
              </Text>
            )}
          </Pressable>
          {statusMsg ? (
            <Text style={{ color: c.mutedForeground, fontSize: 12, lineHeight: 17 }}>{statusMsg}</Text>
          ) : null}
        </View>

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
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              No active share links yet.
            </Text>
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
  card: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 12 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingVertical: 4, gap: 10 },
  sep: { borderTopWidth: 1, marginTop: 4, paddingTop: 10 },
  info: { flex: 1 },
  cardTitle: { fontSize: 14.5, fontWeight: '600' },
  bwRow: { flexDirection: 'row', gap: 10 },
  bwCell: { flex: 1 },
  bwVal: { fontSize: 18, fontWeight: '700', marginTop: 2 },
  destChip: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 12, paddingVertical: 7 },
  ctaBtn: { minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
  targetPill: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 8, paddingVertical: 4 },
  revokeBtn: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 6 },
});
