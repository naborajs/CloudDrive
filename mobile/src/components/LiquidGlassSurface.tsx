import React from 'react';
import { Platform, StyleProp, StyleSheet, View, ViewStyle } from 'react-native';
import { BlurView } from 'expo-blur';
import { LinearGradient } from 'expo-linear-gradient';
import { GlassView, isLiquidGlassAvailable } from 'expo-glass-effect';
import { ThemeDefinition } from '../theme/registry';

export interface LiquidGlassSurfaceProps {
  theme: ThemeDefinition;
  children: React.ReactNode;
  style?: StyleProp<ViewStyle>;
  contentStyle?: StyleProp<ViewStyle>;
  borderRadius?: number;
  isInteractive?: boolean;
  reduceTransparency?: boolean;
}

/**
 * 4-Layer Glossy Translucent Liquid-Glass Surface.
 * - iOS 26+: native `expo-glass-effect` GlassView.
 * - Android / older iOS: static `expo-blur` + diagonal gloss sheen + 1px rim hairline.
 * - Budget rule: mount on floating chrome ONLY (never inside 40+ scrolling list rows).
 * - Never animate BlurView intensity.
 */
export function LiquidGlassSurface({
  theme,
  children,
  style,
  contentStyle,
  borderRadius = 20,
  isInteractive = false,
  reduceTransparency = false,
}: LiquidGlassSurfaceProps) {
  const c = theme.colors;
  const useNativeIosGlass =
    Platform.OS === 'ios' &&
    !reduceTransparency &&
    (() => {
      try {
        return isLiquidGlassAvailable();
      } catch {
        return false;
      }
    })();

  if (reduceTransparency) {
    return (
      <View
        style={[
          styles.base,
          {
            borderRadius,
            backgroundColor: c.card,
            borderColor: c.border,
          },
          style,
        ]}
      >
        <View style={[styles.content, contentStyle]}>{children}</View>
      </View>
    );
  }

  if (useNativeIosGlass) {
    return (
      <GlassView
        isInteractive={isInteractive}
        style={[
          styles.base,
          {
            borderRadius,
            borderColor: c.glassBorder,
          },
          style,
        ]}
      >
        <View style={[styles.content, contentStyle]}>{children}</View>
      </GlassView>
    );
  }

  return (
    <View
      style={[
        styles.base,
        {
          borderRadius,
          borderColor: c.glassBorder,
          backgroundColor: c.glassTint,
        },
        style,
      ]}
    >
      {/* Layer 1: Static Backdrop Blur (intensity never animated) */}
      <BlurView
        intensity={c.blurIntensity}
        tint={theme.polarity === 'light' ? 'light' : 'dark'}
        style={StyleSheet.absoluteFill}
      />
      {/* Layer 2: Theme Translucent Tint */}
      <View
        pointerEvents="none"
        style={[StyleSheet.absoluteFill, { backgroundColor: c.glassTint, opacity: 0.72 }]}
      />
      {/* Layer 3: Glossy Specular Sheen (top 46%) */}
      <LinearGradient
        pointerEvents="none"
        colors={[c.glassSheenTop, c.glassSheenEnd]}
        start={{ x: 0, y: 0 }}
        end={{ x: 0.6, y: 1 }}
        style={styles.sheen}
      />
      {/* Layer 4: Crisp Foreground Content */}
      <View style={[styles.content, contentStyle]}>{children}</View>
    </View>
  );
}

const styles = StyleSheet.create({
  base: {
    overflow: 'hidden',
    borderWidth: StyleSheet.hairlineWidth * 1.5,
  },
  sheen: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    height: '46%',
    opacity: 0.34,
  },
  content: {
    position: 'relative',
    zIndex: 1,
  },
});
