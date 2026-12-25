import React, { useEffect } from 'react';
import { LayoutChangeEvent, Pressable, StyleSheet, Text, View } from 'react-native';
import { Tabs } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import * as Haptics from 'expo-haptics';
import Animated, {
  useAnimatedStyle,
  useReducedMotion,
  useSharedValue,
  withSpring,
} from 'react-native-reanimated';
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

const PILL_SPRING = { duration: 290, dampingRatio: 0.86, overshootClamping: true };

function GlassTabBar({
  state,
  navigateToTab,
}: {
  state: { index: number; routes: Array<{ key: string; name: string }> };
  navigateToTab: (routeKey: string) => void;
}) {
  const { theme } = useAppTheme();
  const { availableUpdate, dismissedUpdateVersion } = useAppState();
  const insets = useSafeAreaInsets();
  const reducedMotion = useReducedMotion();
  const hasUpdateDot =
    Boolean(availableUpdate?.hasUpdate) &&
    dismissedUpdateVersion !== availableUpdate?.latestVersion;

  const rowWidth = useSharedValue(0);
  const activeX = useSharedValue(0);
  const count = Math.max(1, state.routes.length);

  const onRowLayout = (e: LayoutChangeEvent) => {
    const inner = Math.max(0, e.nativeEvent.layout.width - 12); // padding: 6 * 2
    rowWidth.value = inner;
    const slotW = inner / count;
    activeX.value = slotW * state.index;
  };

  useEffect(() => {
    if (rowWidth.value <= 0) return;
    const target = (rowWidth.value / count) * state.index;
    activeX.value = reducedMotion ? target : withSpring(target, PILL_SPRING);
  }, [activeX, count, reducedMotion, rowWidth, state.index]);

  const pillStyle = useAnimatedStyle(() => {
    const w = rowWidth.value > 0 ? rowWidth.value / count - 2 : 0;
    return {
      width: w,
      opacity: rowWidth.value > 0 ? 1 : 0,
      transform: [{ translateX: activeX.value + 1 }],
    };
  });

  return (
    <View pointerEvents="box-none" style={[styles.tabWrap, { bottom: Math.max(10, insets.bottom + 4) }]}>
      <LiquidGlassSurface
        theme={theme}
        borderRadius={28}
        isInteractive
        style={styles.tabGlass}
        contentStyle={styles.tabRow}
      >
        <View onLayout={onRowLayout} style={styles.tabRowInner}>
          {/* UI-thread gliding liquid-glass pill indicator (120Hz composite-only) */}
          <Animated.View
            pointerEvents="none"
            style={[
              styles.activePill,
              {
                backgroundColor: theme.colors.accentSurface,
                borderColor: theme.colors.border,
              },
              pillStyle,
            ]}
          />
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
                  pressed && { transform: [{ scale: 0.96 }] },
                ]}
              >
                <View style={styles.tabLabelWrap}>
                  <Text
                    numberOfLines={1}
                    style={[
                      styles.tabText,
                      {
                        color: active ? theme.colors.foreground : theme.colors.mutedForeground,
                        fontWeight: active ? '700' : '600',
                      },
                    ]}
                  >
                    {TAB_LABELS[route.name] ?? route.name}
                  </Text>
                  {route.name === 'settings' && hasUpdateDot ? (
                    <View style={[styles.dot, { backgroundColor: '#2563EB' }]} />
                  ) : null}
                </View>
              </Pressable>
            );
          })}
        </View>
      </LiquidGlassSurface>
    </View>
  );
}

export default function TabsLayout() {
  const { theme } = useAppTheme();
  return (
    <Tabs
      screenOptions={{
        headerShown: false,
        // Eliminates the white background flash completely during tab swaps!
        sceneStyle: { backgroundColor: theme.colors.canvas },
        // Horizontal directional swap transition between Drives, Files, Backup, Settings.
        animation: 'shift',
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
    width: '100%',
    padding: 0,
  },
  tabRowInner: {
    flexDirection: 'row',
    padding: 6,
    width: '100%',
    position: 'relative',
    alignItems: 'center',
  },
  activePill: {
    position: 'absolute',
    left: 6,
    top: 6,
    bottom: 6,
    borderRadius: 22,
    borderWidth: StyleSheet.hairlineWidth,
  },
  tabBtn: {
    flex: 1,
    minHeight: 48,
    borderRadius: 22,
    alignItems: 'center',
    justifyContent: 'center',
    zIndex: 1,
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
  },
});
