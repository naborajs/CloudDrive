import React, { useState } from 'react';
import { ScrollView, StyleSheet, Switch, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import {
  BackupConstraints,
  BackupFolderRule,
  DEFAULT_BACKUP_CONSTRAINTS,
  DEFAULT_BACKUP_RULES,
} from '../../src/lib/backupEngine';

export default function BackupScreen() {
  const { theme } = useAppTheme();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const [rules, setRules] = useState<BackupFolderRule[]>(DEFAULT_BACKUP_RULES);
  const [constraints, setConstraints] = useState<BackupConstraints>(DEFAULT_BACKUP_CONSTRAINTS);

  const toggleRule = (id: string) => {
    Haptics.selectionAsync().catch(() => {});
    setRules((prev) => prev.map((r) => (r.id === id ? { ...r, enabled: !r.enabled } : r)));
  };

  const toggleConstraint = (key: keyof BackupConstraints) => {
    Haptics.selectionAsync().catch(() => {});
    setConstraints((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Photos &amp; Auto-Backup</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            SHA-256 deduplicated · Per-folder cloud routing
          </Text>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 100 }]}>
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Folders &amp; Cloud Routing</Text>
        {rules.map((rule) => (
          <View key={rule.id} style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <View style={styles.row}>
              <View style={styles.info}>
                <Text style={[styles.cardTitle, { color: c.foreground }]}>{rule.label}</Text>
                <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                  {rule.localPath} → {rule.targetProvider.toUpperCase()}
                </Text>
              </View>
              <Switch
                value={rule.enabled}
                onValueChange={() => toggleRule(rule.id)}
                trackColor={{ false: c.muted, true: c.primary }}
              />
            </View>
          </View>
        ))}

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Rules &amp; Safety</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <View style={styles.row}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Wi-Fi Only</Text>
              <Text style={[styles.cardSub, { color: c.mutedForeground }]}>Pause uploads on cellular data</Text>
            </View>
            <Switch value={constraints.wifiOnly} onValueChange={() => toggleConstraint('wifiOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Charging Only</Text>
              <Text style={[styles.cardSub, { color: c.mutedForeground }]}>Save battery for large 4K backups</Text>
            </View>
            <Switch value={constraints.chargingOnly} onValueChange={() => toggleConstraint('chargingOnly')} trackColor={{ false: c.muted, true: c.primary }} />
          </View>
          <View style={[styles.row, styles.sep, { borderTopColor: c.border }]}>
            <View style={styles.info}>
              <Text style={[styles.cardTitle, { color: c.foreground }]}>Free Up Space (Verified Only)</Text>
              <Text style={[styles.cardSub, { color: c.mutedForeground }]}>Only removes local copies after remote SHA-256 confirmation</Text>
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
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerBody: { padding: 14 },
  title: { fontSize: 18, fontWeight: '600', letterSpacing: -0.3 },
  sub: { fontSize: 12, marginTop: 2 },
  scroll: { paddingHorizontal: 14, paddingTop: 4, gap: 10 },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  card: { borderWidth: 1, paddingHorizontal: 14, paddingVertical: 8 },
  row: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingVertical: 8, gap: 12 },
  sep: { borderTopWidth: 1 },
  info: { flex: 1 },
  cardTitle: { fontSize: 14.5, fontWeight: '600' },
  cardSub: { fontSize: 12, marginTop: 2 },
});
