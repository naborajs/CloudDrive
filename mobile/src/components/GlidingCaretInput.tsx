import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  LayoutChangeEvent,
  StyleSheet,
  Text,
  TextInput,
  TextInputProps,
  TextInputSelectionChangeEvent,
  TextStyle,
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
  /** @deprecated Caret position is now measured directly from rendered text metrics. */
  charWidth?: number;
  mono?: boolean;
}

/**
 * Word-Style Smooth Gliding Caret Input (zero typing lag).
 * - Text capture stays 100% synchronous on native TextInput.
 * - Measures exact prefix width via a hidden single-line Text mirror styled identically.
 * - Caret glides strictly on the UI thread via Reanimated withSpring.
 * - Pauses blink while gliding; respects ReduceMotion.System.
 */
export function GlidingCaretInput({
  theme,
  value,
  onChangeText,
  mono = false,
  style,
  onFocus,
  onBlur,
  onSelectionChange,
  multiline,
  secureTextEntry,
  allowFontScaling,
  ...rest
}: GlidingCaretInputProps) {
  const reduced = useReducedMotion();
  const [focused, setFocused] = useState(false);
  const [cursorIndex, setCursorIndex] = useState(value.length);
  const [innerWidth, setInnerWidth] = useState(0);
  const [measuredPrefixWidth, setMeasuredPrefixWidth] = useState(0);
  const blinkTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  // Enable exact gliding caret for both proportional and monospace single-line inputs.
  const useCustomCaret = !multiline && !secureTextEntry;

  const cursorX = useSharedValue(0);
  const caretOpacity = useSharedValue(0);

  const flatInputStyle = useMemo<TextStyle>(() => {
    return (
      StyleSheet.flatten([
        styles.input,
        {
          color: theme.colors.foreground,
          fontFamily: getPlatformFontFamily(theme, mono),
        },
        style,
      ]) ?? {}
    );
  }, [mono, style, theme]);

  const paddingLeftOffset = useMemo(() => {
    if (typeof flatInputStyle.paddingLeft === 'number') return flatInputStyle.paddingLeft;
    if (typeof flatInputStyle.paddingHorizontal === 'number') return flatInputStyle.paddingHorizontal;
    if (typeof flatInputStyle.padding === 'number') return flatInputStyle.padding;
    return 0;
  }, [flatInputStyle]);

  const mirrorTextStyle = useMemo<TextStyle>(() => {
    return {
      fontSize: flatInputStyle.fontSize ?? 16,
      fontFamily: flatInputStyle.fontFamily,
      fontWeight: flatInputStyle.fontWeight,
      fontStyle: flatInputStyle.fontStyle,
      letterSpacing: flatInputStyle.letterSpacing,
      fontVariant: flatInputStyle.fontVariant,
      lineHeight: flatInputStyle.lineHeight,
      padding: 0,
      paddingHorizontal: 0,
      paddingVertical: 0,
      margin: 0,
      includeFontPadding: false,
    };
  }, [flatInputStyle]);

  const safeCursorIdx = Math.max(0, Math.min(cursorIndex, value.length));
  // Replace normal spaces with NBSP so Text layout preserves trailing whitespace width.
  const mirrorPrefix = useMemo(
    () => value.slice(0, safeCursorIdx).replace(/ /g, '\u00A0'),
    [safeCursorIdx, value]
  );

  const moveCaretToX = useCallback(
    (rawX: number) => {
      if (!useCustomCaret) return;
      const maxOffset = innerWidth > 4 ? innerWidth - 2 : Number.MAX_SAFE_INTEGER;
      const targetX = Math.max(0, Math.min(maxOffset, paddingLeftOffset + rawX));
      if (reduced) {
        cursorX.set(targetX);
      } else {
        cursorX.set(
          withSpring(targetX, {
            duration: 95,
            dampingRatio: 0.92,
            reduceMotion: ReduceMotion.System,
          })
        );
      }
      caretOpacity.set(1);
      if (blinkTimer.current) clearTimeout(blinkTimer.current);
      if (!reduced) {
        blinkTimer.current = setTimeout(() => {
          caretOpacity.set(
            withRepeat(
              withTiming(0.15, { duration: 500, reduceMotion: ReduceMotion.System }),
              -1,
              true
            )
          );
        }, 260);
      }
    },
    [caretOpacity, cursorX, innerWidth, paddingLeftOffset, reduced, useCustomCaret]
  );

  useEffect(() => {
    if (focused && useCustomCaret) {
      moveCaretToX(mirrorPrefix.length === 0 ? 0 : measuredPrefixWidth);
    }
  }, [focused, measuredPrefixWidth, mirrorPrefix.length, moveCaretToX, useCustomCaret]);

  useEffect(() => {
    if (value === '') {
      setCursorIndex(0);
    }
  }, [value]);

  useEffect(() => {
    return () => {
      if (blinkTimer.current) clearTimeout(blinkTimer.current);
    };
  }, []);

  const caretStyle = useAnimatedStyle(() => ({
    opacity: focused && useCustomCaret ? caretOpacity.get() : 0,
    transform: [{ translateX: cursorX.get() }],
  }));

  const handleChangeText = (nextText: string) => {
    // Sync cursorIndex eagerly on keystroke so fast typing never lags a frame behind selection events.
    const delta = nextText.length - value.length;
    const predicted =
      safeCursorIdx >= value.length ? nextText.length : Math.max(0, Math.min(nextText.length, safeCursorIdx + delta));
    setCursorIndex(predicted);
    onChangeText(nextText);
  };

  const handleSelection = (e: TextInputSelectionChangeEvent) => {
    setCursorIndex(e.nativeEvent.selection.start);
    onSelectionChange?.(e);
  };

  const handleMirrorLayout = (e: LayoutChangeEvent) => {
    const nextWidth = e.nativeEvent.layout.width;
    setMeasuredPrefixWidth(nextWidth);
    if (focused && useCustomCaret) {
      moveCaretToX(mirrorPrefix.length === 0 ? 0 : nextWidth);
    }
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
          multiline={multiline}
          secureTextEntry={secureTextEntry}
          allowFontScaling={allowFontScaling}
          value={value}
          onChangeText={handleChangeText}
          onFocus={(e) => {
            setFocused(true);
            moveCaretToX(mirrorPrefix.length === 0 ? 0 : measuredPrefixWidth);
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
            flatInputStyle,
            useCustomCaret ? styles.singleLineNoPad : null,
          ]}
        />
        {useCustomCaret ? (
          <>
            <View pointerEvents="none" accessible={false} style={styles.mirrorHost}>
              <Text
                numberOfLines={1}
                ellipsizeMode="clip"
                allowFontScaling={allowFontScaling}
                onLayout={handleMirrorLayout}
                style={mirrorTextStyle}
              >
                {mirrorPrefix}
              </Text>
            </View>
            <Animated.View
              pointerEvents="none"
              style={[
                styles.caret,
                { backgroundColor: theme.colors.primary },
                caretStyle,
              ]}
            />
          </>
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
  singleLineNoPad: {
    includeFontPadding: false,
  },
  mirrorHost: {
    position: 'absolute',
    left: 0,
    top: 0,
    width: 10000,
    flexDirection: 'row',
    opacity: 0,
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
