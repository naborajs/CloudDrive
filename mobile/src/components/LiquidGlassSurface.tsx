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
 * 4-Layer Ultra-Glossy Translucent Liquid-Glass Surface.
 * - iOS 26+: native `expo-glass-effect` GlassView.
 * - Android / older iOS: static `expo-blur` + luminous tint + diagonal specular sheen + crisp rim.
 * - Budget rule: mount on floating chrome ONLY (never inside 40+ scrolling list rows).
 * - Never animate BlurView intensity.
 */
export function LiquidGlassSurface({
  theme,
  children,
  style,
  contentStyle,
  borderRadius = 22,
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
          { borderRadius, backgroundColor: c.card, borderColor: c.border },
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
        style={[styles.base, { borderRadius, borderColor: c.glassBorder }, style]}
      >
        <View style={[styles.content, contentStyle]}>{children}</View>
      </GlassView>
    );
  }

  const isLight = theme.polarity === 'light';
  return (
    <View
      style={[
        styles.base,
        {
          borderRadius,
          borderColor: isLight ? 'rgba(255,255,255,0.88)' : 'rgba(255,255,255,0.28)',
          backgroundColor: isLight ? 'rgba(255,255,255,0.52)' : 'rgba(18,20,26,0.52)',
        },
        style,
      ]}
    >
      {/* Layer 1: Static Backdrop Blur (intensity never animated) */}
      <BlurView
        intensity={Math.min(40, (c.blurIntensity || 24) + 10)}
        tint={isLight ? 'light' : 'dark'}
        style={StyleSheet.absoluteFill}
      />
      {/* Layer 2: Translucent Theme Tint (more airy & glassy) */}
      <View
        pointerEvents="none"
        style={[
          StyleSheet.absoluteFill,
          { backgroundColor: c.glassTint, opacity: isLight ? 0.56 : 0.48 },
        ]}
      />
      {/* Layer 3: Glossy Specular Sheen (top diagonal highlight) */}
      <LinearGradient
        pointerEvents="none"
        colors={[
          isLight ? 'rgba(255,255,255,0.78)' : 'rgba(255,255,255,0.34)',
          c.glassSheenEnd,
        ]}
        start={{ x: 0.08, y: 0 }}
        end={{ x: 0.65, y: 1 }}
        style={styles.sheen}
      />
      {/* Layer 4: Inner Bottom Specular Rim */}
      <View
        pointerEvents="none"
        style={[
          styles.innerRim,
          {
            borderRadius,
            borderColor: isLight ? 'rgba(255,255,255,0.55)' : 'rgba(255,255,255,0.14)',
          },
        ]}
      />
      <View style={[styles.content, contentStyle]}>{children}</View>
    </View>
  );
}

const styles = StyleSheet.create({
  base: {
    overflow: 'hidden',
    borderWidth: 1,
  },
  sheen: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    height: '52%',
    opacity: 0.48,
  },
  innerRim: {
    position: 'absolute',
    top: 1,
    left: 1,
    right: 1,
    bottom: 1,
    borderWidth: StyleSheet.hairlineWidth,
  },
  content: {
    position: 'relative',
    zIndex: 1,
  },
});
