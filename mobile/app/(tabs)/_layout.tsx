import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Tabs } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState } from '../../src/components/AppStateContext';
import { playSfx } from '../../src/lib/sfx';

const TAB_LABELS: Record<string, string> = {
  index: 'Drives',
  files: 'Files',
  backup: 'Backup',
  settings: 'Settings',
};

function GlassTabBar({
  state,
  navigateToTab,
}: {
  state: { index: number; routes: Array<{ key: string; name: string }> };
  navigateToTab: (routeKey: string) => void;
}) {
  const { theme } = useAppTheme();
  const { availableUpdate, dismissedUpdateVersion, notificationsEnabled } = useAppState();
  const insets = useSafeAreaInsets();
  const hasUpdateDot =
    notificationsEnabled &&
    Boolean(availableUpdate?.hasUpdate) &&
    dismissedUpdateVersion !== availableUpdate?.latestVersion;

  return (
    <View pointerEvents="box-none" style={[styles.tabWrap, { bottom: Math.max(10, insets.bottom + 4) }]}>
      <LiquidGlassSurface
        theme={theme}
        borderRadius={28}
        isInteractive
        style={styles.tabGlass}
        contentStyle={styles.tabRow}
      >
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
                active && { backgroundColor: theme.colors.accentSurface },
                pressed && { transform: [{ scale: 0.96 }] },
              ]}
            >
              <View style={styles.tabLabelWrap}>
                <Text
                  numberOfLines={1}
                  style={[
                    styles.tabText,
                    { color: active ? theme.colors.foreground : theme.colors.mutedForeground },
                  ]}
                >
                  {TAB_LABELS[route.name] ?? route.name}
                </Text>
                {route.name === 'settings' && hasUpdateDot ? (
                  <View style={[styles.dot, { backgroundColor: theme.colors.primary }]} />
                ) : null}
              </View>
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
      <Tabs.Screen name="backup" options={{ title: 'Backup' }} />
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
  tabGlass: {
    width: '100%',
    maxWidth: 460,
  },
  tabRow: {
    flexDirection: 'row',
    padding: 6,
    gap: 4,
    width: '100%',
  },
  tabBtn: {
    flex: 1,
    minHeight: 48,
    borderRadius: 22,
    alignItems: 'center',
    justifyContent: 'center',
  },
  tabLabelWrap: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
  },
  dot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  tabText: {
    fontSize: 12,
    fontWeight: '600',
  },
});
