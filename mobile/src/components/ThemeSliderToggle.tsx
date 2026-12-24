import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  Animated,
  LayoutChangeEvent,
  PanResponder,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import * as Haptics from 'expo-haptics';
import { ThemeDefinition } from '../theme/registry';

export interface ToggleOption {
  id: string;
  label: string;
}

interface ThemeSliderToggleProps {
  theme: ThemeDefinition;
  options: ToggleOption[];
  selectedId: string;
  onSelect: (id: string) => void;
  accessibilityLabel?: string;
}

const PAD = 4;

/**
 * Compact draggable & tappable segmented pill toggle.
 * Users can either drag the active pill smoothly across options or tap any name directly.
 */
export function ThemeSliderToggle({
  theme,
  options,
  selectedId,
  onSelect,
  accessibilityLabel,
}: ThemeSliderToggleProps) {
  const c = theme.colors;
  const count = Math.max(1, options.length);
  const activeIndex = Math.max(
    0,
    options.findIndex((o) => o.id === selectedId)
  );

  const [trackWidth, setTrackWidth] = useState(0);
  const segWidth = trackWidth > PAD * 2 ? (trackWidth - PAD * 2) / count : 0;

  const translateX = useRef(new Animated.Value(0)).current;
  const dragStartX = useRef(0);
  const lastCrossedIdx = useRef(activeIndex);
  const segWidthRef = useRef(segWidth);
  const countRef = useRef(count);
  const optionsRef = useRef(options);
  const onSelectRef = useRef(onSelect);
  const activeIndexRef = useRef(activeIndex);

  segWidthRef.current = segWidth;
  countRef.current = count;
  optionsRef.current = options;
  onSelectRef.current = onSelect;
  activeIndexRef.current = activeIndex;

  useEffect(() => {
    if (segWidth <= 0) return;
    lastCrossedIdx.current = activeIndex;
    Animated.spring(translateX, {
      toValue: activeIndex * segWidth,
      useNativeDriver: true,
      damping: 22,
      stiffness: 260,
      mass: 0.7,
    }).start();
  }, [activeIndex, segWidth, translateX]);

  const panResponder = useMemo(
    () =>
      PanResponder.create({
        onMoveShouldSetPanResponder: (_, gs) => Math.abs(gs.dx) > 6 && Math.abs(gs.dx) > Math.abs(gs.dy),
        onPanResponderGrant: () => {
          dragStartX.current = activeIndexRef.current * segWidthRef.current;
          lastCrossedIdx.current = activeIndexRef.current;
        },
        onPanResponderMove: (_, gs) => {
          const sw = segWidthRef.current;
          const cnt = countRef.current;
          if (sw <= 0 || cnt <= 1) return;
          const maxOffset = sw * (cnt - 1);
          const next = Math.max(0, Math.min(maxOffset, dragStartX.current + gs.dx));
          translateX.setValue(next);
          const hoveredIdx = Math.max(0, Math.min(cnt - 1, Math.round(next / sw)));
          if (hoveredIdx !== lastCrossedIdx.current) {
            lastCrossedIdx.current = hoveredIdx;
            Haptics.selectionAsync().catch(() => {});
          }
        },
        onPanResponderRelease: (_, gs) => {
          const sw = segWidthRef.current;
          const cnt = countRef.current;
          if (sw <= 0 || cnt <= 0) return;
          const raw = dragStartX.current + gs.dx;
          const targetIdx = Math.max(0, Math.min(cnt - 1, Math.round(raw / sw)));
          const chosen = optionsRef.current[targetIdx];
          Animated.spring(translateX, {
            toValue: targetIdx * sw,
            useNativeDriver: true,
            damping: 22,
            stiffness: 260,
            mass: 0.7,
          }).start();
          if (chosen && chosen.id !== optionsRef.current[activeIndexRef.current]?.id) {
            Haptics.selectionAsync().catch(() => {});
            onSelectRef.current(chosen.id);
          }
        },
        onPanResponderTerminate: () => {
          const sw = segWidthRef.current;
          Animated.spring(translateX, {
            toValue: activeIndexRef.current * sw,
            useNativeDriver: true,
            damping: 22,
            stiffness: 260,
            mass: 0.7,
          }).start();
        },
      }),
    [translateX]
  );

  const onLayout = (e: LayoutChangeEvent) => {
    const w = e.nativeEvent.layout.width;
    if (Math.abs(w - trackWidth) > 0.5) {
      setTrackWidth(w);
    }
  };

  // Automatically switch to a horizontal scrollable pill strip when > 3 options exist
  // so adding future themes to registry.json never squeezes or clips labels.
  if (options.length > 3) {
    return (
      <ScrollView
        horizontal
        showsHorizontalScrollIndicator={false}
        accessibilityRole="radiogroup"
        accessibilityLabel={accessibilityLabel}
        contentContainerStyle={[
          styles.scrollTrack,
          {
            backgroundColor: c.muted,
            borderColor: c.border,
            borderRadius: theme.radius.button + 4,
          },
        ]}
      >
        {options.map((opt) => {
          const active = opt.id === selectedId;
          return (
            <Pressable
              key={opt.id}
              accessibilityRole="radio"
              accessibilityState={{ checked: active }}
              onPress={() => {
                if (!active) {
                  Haptics.selectionAsync().catch(() => {});
                  onSelect(opt.id);
                }
              }}
              style={[
                styles.scrollChip,
                {
                  borderRadius: theme.radius.button,
                  backgroundColor: active ? c.card : 'transparent',
                  borderColor: active ? c.border : 'transparent',
                },
              ]}
            >
              <Text
                numberOfLines={1}
                style={[
                  styles.label,
                  {
                    color: active ? c.foreground : c.mutedForeground,
                    fontWeight: active ? '600' : '500',
                  },
                ]}
              >
                {opt.label}
              </Text>
            </Pressable>
          );
        })}
      </ScrollView>
    );
  }

  return (
    <View
      accessibilityRole="radiogroup"
      accessibilityLabel={accessibilityLabel}
      onLayout={onLayout}
      style={[
        styles.track,
        {
          backgroundColor: c.muted,
          borderColor: c.border,
          borderRadius: theme.radius.button + 4,
        },
      ]}
      {...panResponder.panHandlers}
    >
      {segWidth > 0 ? (
        <Animated.View
          pointerEvents="none"
          style={[
            styles.thumb,
            {
              width: segWidth,
              backgroundColor: c.card,
              borderColor: c.border,
              borderRadius: theme.radius.button,
              transform: [{ translateX }],
            },
          ]}
        />
      ) : null}
      {options.map((opt) => {
        const active = opt.id === selectedId;
        return (
          <Pressable
            key={opt.id}
            accessibilityRole="radio"
            accessibilityState={{ checked: active }}
            onPress={() => {
              if (!active) {
                Haptics.selectionAsync().catch(() => {});
                onSelect(opt.id);
              }
            }}
            style={styles.segment}
          >
            <Text
              numberOfLines={1}
              style={[
                styles.label,
                {
                  color: active ? c.foreground : c.mutedForeground,
                  fontWeight: active ? '600' : '500',
                },
              ]}
            >
              {opt.label}
            </Text>
          </Pressable>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  track: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: PAD,
    borderWidth: 1,
    minHeight: 44,
    position: 'relative',
  },
  thumb: {
    position: 'absolute',
    top: PAD,
    bottom: PAD,
    left: PAD,
    borderWidth: StyleSheet.hairlineWidth,
  },
  segment: {
    flex: 1,
    minHeight: 36,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 6,
    zIndex: 1,
  },
  label: {
    fontSize: 12.5,
  },
  scrollTrack: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: PAD,
    gap: 4,
    borderWidth: 1,
    minHeight: 44,
  },
  scrollChip: {
    minHeight: 36,
    paddingHorizontal: 14,
    borderWidth: StyleSheet.hairlineWidth,
    alignItems: 'center',
    justifyContent: 'center',
  },
});
