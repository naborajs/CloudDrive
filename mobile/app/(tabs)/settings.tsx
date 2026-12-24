import React, { useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import Constants from 'expo-constants';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { checkForAppUpdate } from '../../src/lib/updateChecker';

const APP_VERSION = Constants.expoConfig?.version ?? '3.0.0-alpha.1';

export default function SettingsScreen() {
  const { theme, themes, preference, setPreference } = useAppTheme();
  const insets = useSafeAreaInsets();
  const c = theme.colors;
  const [updateMsg, setUpdateMsg] = useState('Tap Check for Updates to verify latest GitHub Release (SHA-256).');

  const handleCheckUpdate = async () => {
    setUpdateMsg('Checking GitHub Releases...');
    try {
      const res = await checkForAppUpdate(APP_VERSION);
      setUpdateMsg(
        res.hasUpdate
          ? `Update available: v${res.latestVersion} (current v${res.currentVersion})`
          : `Up to date (latest v${res.latestVersion}).`
      );
    } catch (err) {
      setUpdateMsg(err instanceof Error ? err.message : 'Unable to reach GitHub Releases.');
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

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 100 }]}>
        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Theme Registry</Text>
        <View style={styles.themeGrid}>
          {themes.map((t) => {
            const active = preference === t.id;
            return (
              <Pressable
                key={t.id}
                onPress={() => {
                  Haptics.selectionAsync().catch(() => {});
                  setPreference(t.id);
                }}
                style={({ pressed }) => [
                  styles.themeCard,
                  {
                    backgroundColor: c.card,
                    borderColor: active ? c.primary : c.border,
                    borderRadius: theme.radius.card,
                  },
                  pressed && { transform: [{ scale: 0.97 }] },
                ]}
              >
                <View style={styles.swatches}>
                  <View style={[styles.swatch, { backgroundColor: t.colors.canvas }]} />
                  <View style={[styles.swatch, { backgroundColor: t.colors.primary }]} />
                  <View style={[styles.swatch, { backgroundColor: t.colors.chart[1] ?? t.colors.info }]} />
                </View>
                <Text style={[styles.themeName, { color: c.foreground }]}>{t.displayName}</Text>
                <Text style={[styles.themePol, { color: c.mutedForeground }]}>{t.polarity}</Text>
              </Pressable>
            );
          })}
          <Pressable
            onPress={() => {
              Haptics.selectionAsync().catch(() => {});
              setPreference('System');
            }}
            style={({ pressed }) => [
              styles.themeCard,
              {
                backgroundColor: c.card,
                borderColor: preference === 'System' ? c.primary : c.border,
                borderRadius: theme.radius.card,
              },
              pressed && { transform: [{ scale: 0.97 }] },
            ]}
          >
            <Text style={[styles.themeName, { color: c.foreground }]}>Match System</Text>
            <Text style={[styles.themePol, { color: c.mutedForeground }]}>Auto Graphite Mono L/D</Text>
          </Pressable>
        </View>

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>App Updates</Text>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.cardSub, { color: c.mutedForeground }]}>{updateMsg}</Text>
          <Pressable
            onPress={handleCheckUpdate}
            style={({ pressed }) => [
              styles.actionBtn,
              { backgroundColor: c.primary, borderRadius: theme.radius.button },
              pressed && { transform: [{ scale: 0.96 }] },
            ]}
          >
            <Text style={[styles.actionBtnText, { color: c.primaryForeground }]}>Check for Updates</Text>
          </Pressable>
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
  themeGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
  themeCard: { width: '48%', borderWidth: 2, padding: 12, gap: 6 },
  swatches: { flexDirection: 'row', gap: 6 },
  swatch: { width: 20, height: 20, borderRadius: 6, borderWidth: 1, borderColor: 'rgba(128,128,128,0.3)' },
  themeName: { fontSize: 13, fontWeight: '600' },
  themePol: { fontSize: 11, textTransform: 'capitalize' },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  cardSub: { fontSize: 12.5, lineHeight: 18 },
  actionBtn: { minHeight: 42, alignItems: 'center', justifyContent: 'center' },
  actionBtnText: { fontSize: 13.5, fontWeight: '600' },
});
