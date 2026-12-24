import React, { useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Switch, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import {
  BackupConstraints,
  BackupFolderRule,
  DEFAULT_BACKUP_CONSTRAINTS,
  DEFAULT_BACKUP_RULES,
} from '../../src/lib/backupEngine';
import { playSfx } from '../../src/lib/sfx';

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

export default function ActivityScreen() {
  const { theme } = useAppTheme();
  const { shares, revokeShare, bandwidthSentBytes, bandwidthReceivedBytes, files } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const [rules, setRules] = useState<BackupFolderRule[]>(DEFAULT_BACKUP_RULES);
  const [constraints, setConstraints] = useState<BackupConstraints>(DEFAULT_BACKUP_CONSTRAINTS);

  const toggleRule = (id: string) => {
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setRules((prev) => prev.map((r) => (r.id === id ? { ...r, enabled: !r.enabled } : r)));
  };

  const toggleConstraint = (key: keyof BackupConstraints) => {
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
    setConstraints((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientB }]} />

      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Activity</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            Transfers, bandwidth, auto-backup &amp; shared links
          </Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 104 }]}>
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Bandwidth &amp; Transfers</Text>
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
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Files</Text>
              <Text style={[styles.bwVal, { color: c.foreground }]}>{files.length}</Text>
            </View>
          </View>
        </View>

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Monitored Share Links</Text>
        {shares.length === 0 ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              No active share links. Share a file from the Files tab to create a monitored, revocable link.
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

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Auto-Backup Rules</Text>
        {rules.map((rule) => (
          <View key={rule.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <View style={styles.row}>
              <View style={styles.info}>
                <Text style={[styles.cardTitle, { color: c.foreground }]}>{rule.label}</Text>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {rule.localPath} → {rule.targetProvider.toUpperCase()}
                </Text>
              </View>
              <Switch value={rule.enabled} onValueChange={() => toggleRule(rule.id)} trackColor={{ false: c.muted, true: c.primary }} />
            </View>
          </View>
        ))}

        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Wi-Fi Only</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Pause backups on cellular</Text>
            </View>
            <Switch value={constraints.wifiOnly} onValueChange={() => toggleConstraint('wifiOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Charging Only</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Save battery for large uploads</Text>
            </View>
            <Switch value={constraints.chargingOnly} onValueChange={() => toggleConstraint('chargingOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Free Up Space (Verified Only)</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>Deletes local copy only after remote SHA-256 confirmation</Text>
            </View>
            <Switch
              value={constraints.freeUpAfterVerifiedUpload}
              onValueChange={() => toggleConstraint('freeUpAfterVerifiedUpload')}
              trackColor={{ false: c.muted, true: c.primary }}
            />
          </View>
        </View>
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 280, height: 280, borderRadius: 140, top: -80, right: -80 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerBody: { padding: 14 },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  sub: { fontSize: 12, marginTop: 2 },
  scroll: { paddingHorizontal: 14, paddingTop: 4, gap: 10 },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  card: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 10 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingVertical: 6, gap: 12 },
  sep: { borderTopWidth: 1, marginTop: 4, paddingTop: 10 },
  info: { flex: 1 },
  cardTitle: { fontSize: 14.5, fontWeight: '600' },
  bwRow: { flexDirection: 'row', gap: 10 },
  bwCell: { flex: 1 },
  bwVal: { fontSize: 18, fontWeight: '700', marginTop: 2 },
  revokeBtn: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 6 },
});
