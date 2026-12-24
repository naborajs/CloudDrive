import React from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { STANDALONE_PROVIDERS } from '../../src/lib/providers';

export default function DrivesScreen() {
  const { theme } = useAppTheme();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientA }]} />
      <View pointerEvents="none" style={[styles.orbB, { backgroundColor: c.ambientB }]} />

      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <View>
            <Text style={[styles.title, { color: c.foreground }]}>NS Cloud Drive</Text>
            <Text style={[styles.subtitle, { color: c.mutedForeground }]}>{theme.displayName}</Text>
          </View>
          <Pressable
            onPress={() => {
              Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
              router.push('/pair');
            }}
            style={({ pressed }) => [
              styles.pairBtn,
              { backgroundColor: c.primary, borderRadius: theme.radius.button },
              pressed && { transform: [{ scale: 0.96 }] },
            ]}
          >
            <Text style={[styles.pairBtnText, { color: c.primaryForeground }]}>Pair PC</Text>
          </Pressable>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 98 }]}>
        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.cardTitle, { color: c.foreground }]}>This PC (PC-Bridge)</Text>
          <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
            Zero cloud credentials leave your PC. Scan the Desktop QR code to browse allowlisted folders &amp; mounted drives.
          </Text>
        </View>

        <Text style={[styles.sectionLabel, { color: c.mutedForeground }]}>Standalone Cloud Providers</Text>
        {STANDALONE_PROVIDERS.map((p) => (
          <View
            key={p.id}
            style={[
              styles.card,
              { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
            ]}
          >
            <View style={styles.providerHead}>
              <View style={styles.providerInfo}>
                <Text style={[styles.cardTitle, { color: c.foreground }]}>{p.name}</Text>
                <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
                  {p.authFlow} · {p.defaultCapacityLabel}
                </Text>
              </View>
              <View style={[styles.badge, { backgroundColor: c.muted, borderColor: c.border }]}>
                <Text style={[styles.badgeText, { color: c.mutedForeground }]}>Keystore</Text>
              </View>
            </View>
          </View>
        ))}
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 280, height: 280, borderRadius: 140, top: -80, right: -60 },
  orbB: { position: 'absolute', width: 260, height: 260, borderRadius: 130, bottom: -60, left: -70 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingHorizontal: 16, paddingVertical: 12 },
  title: { fontSize: 18, fontWeight: '600', letterSpacing: -0.3 },
  subtitle: { fontSize: 12, marginTop: 1 },
  pairBtn: { minHeight: 44, paddingHorizontal: 14, justifyContent: 'center' },
  pairBtnText: { fontSize: 13, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, paddingTop: 6, gap: 10 },
  sectionLabel: { fontSize: 12, fontWeight: '600', textTransform: 'uppercase', letterSpacing: 0.6, marginTop: 8, marginLeft: 4 },
  card: { borderWidth: 1, padding: 14 },
  cardTitle: { fontSize: 15, fontWeight: '600' },
  cardSub: { fontSize: 12.5, marginTop: 3, lineHeight: 18 },
  providerHead: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10 },
  providerInfo: { flex: 1 },
  badge: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 10, paddingVertical: 4 },
  badgeText: { fontSize: 11, fontWeight: '600' },
});
