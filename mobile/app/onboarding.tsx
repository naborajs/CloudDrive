import React, { useEffect, useState } from 'react';
import {
  Image,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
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
import { requestNotificationPermission } from '../src/lib/notifications';

export default function OnboardingScreen() {
  const { theme } = useAppTheme();
  const { userName, setUserName, setNotificationsEnabled, completeOnboarding } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [nameInput, setNameInput] = useState(userName);
  const [busy, setBusy] = useState(false);

  const logoScale = useSharedValue(0.76);
  const logoOpacity = useSharedValue(0);
  const haloScale = useSharedValue(0.96);
  const textY = useSharedValue(18);
  const textOpacity = useSharedValue(0);

  useEffect(() => {
    logoScale.set(withSpring(1, { duration: 640, dampingRatio: 0.78, reduceMotion: ReduceMotion.System }));
    logoOpacity.set(withTiming(1, { duration: 420, easing: Easing.bezier(0.23, 1, 0.32, 1) }));
    haloScale.set(
      withRepeat(
        withTiming(1.12, { duration: 2400, easing: Easing.inOut(Easing.ease), reduceMotion: ReduceMotion.System }),
        -1,
        true
      )
    );
    textY.set(withDelay(140, withSpring(0, { duration: 500, dampingRatio: 1, reduceMotion: ReduceMotion.System })));
    textOpacity.set(withDelay(140, withTiming(1, { duration: 420 })));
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

  const finishSetup = async (openPair: boolean) => {
    if (busy) return;
    setBusy(true);
    try {
      const cleanName = nameInput.trim();
      if (cleanName) setUserName(cleanName);
      const perm = await requestNotificationPermission();
      setNotificationsEnabled(perm === 'granted' || perm === 'unsupported');
      completeOnboarding();
      if (openPair) {
        playSfx('tap');
        Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
        router.replace('/(tabs)');
        setTimeout(() => router.push('/pair'), 120);
      } else {
        playSfx('success');
        Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
        router.replace('/(tabs)');
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <KeyboardAvoidingView
      style={[styles.screen, { backgroundColor: c.canvas }]}
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}
    >
      <ScrollView
        contentContainerStyle={[
          styles.center,
          { paddingTop: Math.max(24, insets.top + 20), paddingBottom: Math.max(20, insets.bottom + 18) },
        ]}
        keyboardShouldPersistTaps="handled"
      >
        <View style={styles.logoStage}>
          <Animated.View style={[styles.halo, { borderColor: c.border }, haloAnim]} />
          <Animated.View style={[styles.circleLogoWrap, { borderColor: c.border }, logoAnim]}>
            <Image source={require('../assets/icon.png')} style={styles.logoImg} resizeMode="contain" />
          </Animated.View>
        </View>

        <Animated.View style={[styles.copyWrap, textAnim]}>
          <Text style={[styles.headline, { color: c.foreground }]}>NS Cloud Drive</Text>
          <Text style={[styles.tagline, { color: c.mutedForeground }]}>
            Solves storage across all your devices — PC, clouds, VPS, and phone in one fluid glass drive.
          </Text>
        </Animated.View>

        <Animated.View style={[styles.ctaWrap, textAnim]}>
          <View style={[styles.nameCard, { backgroundColor: c.card, borderColor: c.border }]}>
            <Text style={[styles.nameLabel, { color: c.mutedForeground }]}>Your name</Text>
            <TextInput
              value={nameInput}
              onChangeText={setNameInput}
              placeholder="What should we call you?"
              placeholderTextColor={c.subtleForeground}
              autoCapitalize="words"
              returnKeyType="done"
              maxLength={40}
              style={[
                styles.nameInput,
                {
                  color: c.foreground,
                  backgroundColor: c.input,
                  borderColor: c.border,
                },
              ]}
            />
            <Text style={[styles.permHint, { color: c.subtleForeground }]}>
              Next, we&apos;ll ask to allow update &amp; backup notifications.
            </Text>
          </View>

          <Pressable
            disabled={busy}
            onPress={() => finishSetup(true)}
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
            disabled={busy}
            onPress={() => finishSetup(false)}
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
      </ScrollView>
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  center: {
    flexGrow: 1,
    paddingHorizontal: 24,
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  logoStage: { minHeight: 220, flex: 1, alignItems: 'center', justifyContent: 'center' },
  halo: { position: 'absolute', width: 196, height: 196, borderRadius: 98, borderWidth: 1, opacity: 0.55 },
  circleLogoWrap: {
    width: 148,
    height: 148,
    borderRadius: 74,
    borderWidth: 1.5,
    overflow: 'hidden',
    backgroundColor: '#101828',
    alignItems: 'center',
    justifyContent: 'center',
    padding: 8,
  },
  logoImg: { width: '100%', height: '100%' },
  copyWrap: { alignItems: 'center', gap: 8, marginBottom: 22 },
  headline: { fontSize: 28, fontWeight: '700', letterSpacing: -0.6 },
  tagline: { fontSize: 14.5, lineHeight: 21, textAlign: 'center', maxWidth: 320 },
  ctaWrap: { width: '100%', gap: 12 },
  nameCard: { borderWidth: 1, borderRadius: 16, padding: 12, gap: 6 },
  nameLabel: { fontSize: 12, fontWeight: '600', marginLeft: 2 },
  nameInput: {
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 14,
    paddingVertical: 11,
    fontSize: 16,
  },
  permHint: { fontSize: 11.5, marginLeft: 2 },
  primaryBtn: { paddingVertical: 15, paddingHorizontal: 20, alignItems: 'center', gap: 2 },
  primaryText: { fontSize: 15.5, fontWeight: '600' },
  secondaryBtn: { paddingVertical: 15, paddingHorizontal: 20, alignItems: 'center', gap: 2 },
  secondaryText: { fontSize: 15.5, fontWeight: '600' },
  btnHint: { fontSize: 12 },
});
