import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  StyleSheet,
  TextInput,
  TextInputProps,
  TextInputSelectionChangeEvent,
  View,
} from 'react-native';
import Animated, {
  ReduceMotion,
  useAnimatedStyle,
  useReducedMotion,
  useSharedValue,
  withRepeat,
  withSpring,
  withTiming,
} from 'react-native-reanimated';
import { getPlatformFontFamily, ThemeDefinition } from '../theme/registry';

export interface GlidingCaretInputProps extends Omit<TextInputProps, 'value' | 'onChangeText'> {
  theme: ThemeDefinition;
  value: string;
  onChangeText: (text: string) => void;
  charWidth?: number;
  mono?: boolean;
}

/**
 * Word-Style Smooth Gliding Caret Input (zero typing lag).
 * - Text capture stays 100% synchronous on native TextInput.
 * - Caret glides strictly on the UI thread via Reanimated withSpring.
 * - Pauses blink while gliding; respects ReduceMotion.System.
 */
export function GlidingCaretInput({
  theme,
  value,
  onChangeText,
  charWidth = 9.6,
  mono = false,
  style,
  onFocus,
  onBlur,
  onSelectionChange,
  ...rest
}: GlidingCaretInputProps) {
  const reduced = useReducedMotion();
  const [focused, setFocused] = useState(false);
  const [cursorIndex, setCursorIndex] = useState(value.length);
  const [innerWidth, setInnerWidth] = useState(0);
  const blinkTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Use custom gliding caret on monospace inputs (exact metric match); keep native cursor on proportional inputs.
  const useCustomCaret = mono;

  const cursorX = useSharedValue(0);
  const caretOpacity = useSharedValue(0);

  const updateCaret = useCallback(
    (index: number) => {
      if (!useCustomCaret) return;
      const maxOffset = innerWidth > 4 ? innerWidth - 2 : Number.MAX_SAFE_INTEGER;
      const targetX = Math.max(0, Math.min(maxOffset, index * charWidth));
      if (reduced) {
        cursorX.set(targetX);
      } else {
        cursorX.set(
          withSpring(targetX, {
            duration: 110,
            dampingRatio: 0.88,
            reduceMotion: ReduceMotion.System,
          })
        );
      }
      caretOpacity.set(1);
      if (blinkTimer.current) clearTimeout(blinkTimer.current);
      if (!reduced) {
        blinkTimer.current = setTimeout(() => {
          caretOpacity.set(withRepeat(withTiming(0.15, { duration: 500, reduceMotion: ReduceMotion.System }), -1, true));
        }, 260);
      }
    },
    [caretOpacity, charWidth, cursorX, innerWidth, reduced, useCustomCaret]
  );

  useEffect(() => {
    if (focused && useCustomCaret) {
      updateCaret(Math.min(cursorIndex, value.length));
    }
  }, [cursorIndex, focused, updateCaret, useCustomCaret, value.length]);

  useEffect(() => {
    return () => {
      if (blinkTimer.current) clearTimeout(blinkTimer.current);
    };
  }, []);

  const caretStyle = useAnimatedStyle(() => ({
    opacity: focused && useCustomCaret ? caretOpacity.get() : 0,
    transform: [{ translateX: cursorX.get() }],
  }));

  const handleSelection = (e: TextInputSelectionChangeEvent) => {
    setCursorIndex(e.nativeEvent.selection.start);
    onSelectionChange?.(e);
  };

  return (
    <View
      style={[
        styles.wrap,
        {
          backgroundColor: theme.colors.input,
          borderColor: focused ? theme.colors.ring : theme.colors.border,
          borderRadius: theme.radius.button,
        },
      ]}
    >
      <View
        style={styles.inner}
        onLayout={(e) => setInnerWidth(e.nativeEvent.layout.width)}
      >
        <TextInput
          {...rest}
          value={value}
          onChangeText={onChangeText}
          onFocus={(e) => {
            setFocused(true);
            updateCaret(Math.min(cursorIndex, value.length));
            onFocus?.(e);
          }}
          onBlur={(e) => {
            setFocused(false);
            if (blinkTimer.current) clearTimeout(blinkTimer.current);
            caretOpacity.set(0);
            onBlur?.(e);
          }}
          onSelectionChange={handleSelection}
          selectionColor={useCustomCaret ? 'transparent' : theme.colors.primary}
          cursorColor={useCustomCaret ? 'transparent' : theme.colors.primary}
          placeholderTextColor={theme.colors.subtleForeground}
          style={[
            styles.input,
            {
              color: theme.colors.foreground,
              fontFamily: getPlatformFontFamily(theme, mono),
            },
            style,
          ]}
        />
        {useCustomCaret ? (
          <Animated.View
            pointerEvents="none"
            style={[
              styles.caret,
              { backgroundColor: theme.colors.primary },
              caretStyle,
            ]}
          />
        ) : null}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: {
    minHeight: 44,
    borderWidth: 1,
    paddingHorizontal: 12,
    justifyContent: 'center',
    overflow: 'hidden',
  },
  inner: {
    position: 'relative',
    justifyContent: 'center',
  },
  input: {
    fontSize: 16,
    paddingVertical: 10,
    margin: 0,
  },
  caret: {
    position: 'absolute',
    left: 0,
    top: '50%',
    marginTop: -10,
    width: 2,
    height: 20,
    borderRadius: 2,
  },
});
