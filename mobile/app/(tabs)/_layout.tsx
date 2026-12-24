import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Tabs } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { playSfx } from '../../src/lib/sfx';

const TAB_LABELS: Record<string, string> = {
  index: 'Drives',
  files: 'Files',
  backup: 'Activity',
  settings: 'Settings',
};

const TAB_ICONS: Record<string, string> = {
  index: '◉',
  files: '▤',
  backup: '⇅',
  settings: '⚙',
};

function GlassTabBar({
  state,
  navigateToTab,
}: {
  state: { index: number; routes: Array<{ key: string; name: string }> };
  navigateToTab: (routeKey: string) => void;
}) {
  const { theme } = useAppTheme();
  const insets = useSafeAreaInsets();

  return (
    <View style={[styles.tabWrap, { bottom: Math.max(10, insets.bottom + 4) }]}>
      <LiquidGlassSurface theme={theme} borderRadius={30} isInteractive contentStyle={styles.tabRow}>
        {state.routes.map((route, idx) => {
          const active = state.index === idx;
          return (
            <Pressable
              key={route.key}
              accessibilityRole="tab"
              accessibilityState={{ selected: active }}
              onPress={() => {
                if (!active) {
                  playSfx('tap');
                  Haptics.selectionAsync().catch(() => {});
                  navigateToTab(route.key);
                }
              }}
              style={({ pressed }) => [
                styles.tabBtn,
                active && {
                  backgroundColor:
                    theme.polarity === 'light'
                      ? 'rgba(0,0,0,0.08)'
                      : 'rgba(255,255,255,0.16)',
                },
                pressed && { transform: [{ scale: 0.95 }] },
              ]}
            >
              <Text
                style={[
                  styles.tabIcon,
                  { color: active ? theme.colors.foreground : theme.colors.mutedForeground },
                ]}
              >
                {TAB_ICONS[route.name] ?? '•'}
              </Text>
              <Text
                style={[
                  styles.tabText,
                  { color: active ? theme.colors.foreground : theme.colors.mutedForeground },
                ]}
              >
                {TAB_LABELS[route.name] ?? route.name}
              </Text>
            </Pressable>
          );
        })}
      </LiquidGlassSurface>
    </View>
  );
}

export default function TabsLayout() {
  return (
    <Tabs
      screenOptions={{
        headerShown: false,
        animation: 'none',
      }}
      tabBar={(props) => <GlassTabBar state={props.state} navigateToTab={props.navigateToTab} />}
    >
      <Tabs.Screen name="index" options={{ title: 'Drives' }} />
      <Tabs.Screen name="files" options={{ title: 'Files' }} />
      <Tabs.Screen name="backup" options={{ title: 'Activity' }} />
      <Tabs.Screen name="settings" options={{ title: 'Settings' }} />
    </Tabs>
  );
}

const styles = StyleSheet.create({
  tabWrap: {
    position: 'absolute',
    left: 14,
    right: 14,
    alignItems: 'center',
  },
  tabRow: {
    flexDirection: 'row',
    padding: 6,
    gap: 4,
    width: '100%',
    maxWidth: 460,
  },
  tabBtn: {
    flex: 1,
    minHeight: 50,
    borderRadius: 24,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 2,
  },
  tabIcon: { fontSize: 15, lineHeight: 17 },
  tabText: { fontSize: 11, fontWeight: '600' },
});
