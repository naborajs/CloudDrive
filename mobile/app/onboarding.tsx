import React, { useEffect } from 'react';
import { Image, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import Animated, {
  Easing,
  ReduceMotion,
  useAnimatedStyle,
  useSharedValue,
  withDelay,
  withRepeat,
  withSpring,
  withTiming,
} from 'react-native-reanimated';
import * as Haptics from 'expo-haptics';
import { useAppTheme } from '../src/theme/ThemeContext';
import { useAppState } from '../src/components/AppStateContext';
import { LiquidGlassSurface } from '../src/components/LiquidGlassSurface';
import { playSfx } from '../src/lib/sfx';

export default function OnboardingScreen() {
  const { theme } = useAppTheme();
  const { completeOnboarding } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const logoScale = useSharedValue(0.72);
  const logoOpacity = useSharedValue(0);
  const haloScale = useSharedValue(0.95);
  const textY = useSharedValue(18);
  const textOpacity = useSharedValue(0);

  useEffect(() => {
    logoScale.set(withSpring(1, { duration: 680, dampingRatio: 0.78, reduceMotion: ReduceMotion.System }));
    logoOpacity.set(withTiming(1, { duration: 480, easing: Easing.bezier(0.23, 1, 0.32, 1) }));
    haloScale.set(
      withRepeat(
        withTiming(1.16, { duration: 2400, easing: Easing.inOut(Easing.ease), reduceMotion: ReduceMotion.System }),
        -1,
        true
      )
    );
    textY.set(withDelay(180, withSpring(0, { duration: 520, dampingRatio: 1, reduceMotion: ReduceMotion.System })));
    textOpacity.set(withDelay(180, withTiming(1, { duration: 440 })));
  }, [haloScale, logoOpacity, logoScale, textOpacity, textY]);

  const logoAnim = useAnimatedStyle(() => ({
    opacity: logoOpacity.get(),
    transform: [{ scale: logoScale.get() }],
  }));
  const haloAnim = useAnimatedStyle(() => ({
    transform: [{ scale: haloScale.get() }],
  }));
  const textAnim = useAnimatedStyle(() => ({
    opacity: textOpacity.get(),
    transform: [{ translateY: textY.get() }],
  }));

  const goPair = () => {
    playSfx('tap');
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
    completeOnboarding();
    router.replace('/(tabs)');
    setTimeout(() => router.push('/pair'), 120);
  };

  const goHome = () => {
    playSfx('success');
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
    completeOnboarding();
    router.replace('/(tabs)');
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientA }]} />
      <View pointerEvents="none" style={[styles.orbB, { backgroundColor: c.ambientB }]} />

      <View style={[styles.center, { paddingTop: insets.top + 32, paddingBottom: insets.bottom + 28 }]}>
        <View style={styles.logoStage}>
          <Animated.View style={[styles.halo, { borderColor: c.glassBorder, backgroundColor: c.ambientA }, haloAnim]} />
          <Animated.View style={[styles.circleLogoWrap, { borderColor: c.glassBorder }, logoAnim]}>
            <Image source={require('../assets/icon.png')} style={styles.logoImg} resizeMode="cover" />
          </Animated.View>
        </View>

        <Animated.View style={[styles.copyWrap, textAnim]}>
          <Text style={[styles.headline, { color: c.foreground }]}>NS Cloud Drive</Text>
          <Text style={[styles.tagline, { color: c.mutedForeground }]}>
            Solves storage across all your devices — PC, clouds, VPS, and phone in one fluid glass drive.
          </Text>
        </Animated.View>

        <Animated.View style={[styles.ctaWrap, textAnim]}>
          <Pressable
            onPress={goPair}
            style={({ pressed }) => [
              styles.primaryBtn,
              { backgroundColor: c.primary, borderRadius: 18 },
              pressed && { transform: [{ scale: 0.96 }] },
            ]}
          >
            <Text style={[styles.primaryText, { color: c.primaryForeground }]}>Pair with PC</Text>
            <Text style={[styles.btnHint, { color: c.primaryForeground, opacity: 0.78 }]}>
              Scan QR or enter 8-letter code
            </Text>
          </Pressable>

          <Pressable
            onPress={goHome}
            style={({ pressed }) => [pressed && { transform: [{ scale: 0.96 }] }]}
          >
            <LiquidGlassSurface theme={theme} borderRadius={18} isInteractive contentStyle={styles.secondaryBtn}>
              <Text style={[styles.secondaryText, { color: c.foreground }]}>Add Cloud Storage</Text>
              <Text style={[styles.btnHint, { color: c.mutedForeground }]}>
                Google Drive, TeraBox, VPS, S3, MEGA, Proton
              </Text>
            </LiquidGlassSurface>
          </Pressable>
        </Animated.View>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 340, height: 340, borderRadius: 170, top: -90, right: -80 },
  orbB: { position: 'absolute', width: 320, height: 320, borderRadius: 160, bottom: -80, left: -80 },
  center: { flex: 1, paddingHorizontal: 26, justifyContent: 'space-between', alignItems: 'center' },
  logoStage: { flex: 1, alignItems: 'center', justifyContent: 'center' },
  halo: { position: 'absolute', width: 204, height: 204, borderRadius: 102, borderWidth: 1, opacity: 0.5 },
  circleLogoWrap: {
    width: 148,
    height: 148,
    borderRadius: 74,
    borderWidth: 2,
    overflow: 'hidden',
    backgroundColor: '#0E0E10',
  },
  logoImg: { width: '100%', height: '100%' },
  copyWrap: { alignItems: 'center', gap: 10, marginBottom: 34 },
  headline: { fontSize: 30, fontWeight: '700', letterSpacing: -0.6 },
  tagline: { fontSize: 15, lineHeight: 22, textAlign: 'center', maxWidth: 320 },
  ctaWrap: { width: '100%', gap: 12 },
  primaryBtn: { paddingVertical: 16, paddingHorizontal: 20, alignItems: 'center', gap: 3 },
  primaryText: { fontSize: 16, fontWeight: '600' },
  secondaryBtn: { paddingVertical: 16, paddingHorizontal: 20, alignItems: 'center', gap: 3 },
  secondaryText: { fontSize: 16, fontWeight: '600' },
  btnHint: { fontSize: 12 },
});
