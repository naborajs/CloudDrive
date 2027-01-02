import React, { useEffect, useState } from 'react';
import {
  Image,
  KeyboardAvoidingView,
  Modal,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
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
import * as MediaLibrary from 'expo-media-library/legacy';
import { useCameraPermissions } from 'expo-camera';
import { useAppTheme } from '../src/theme/ThemeContext';
import { useAppState } from '../src/components/AppStateContext';
import { LiquidGlassSurface } from '../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../src/components/GlidingCaretInput';
import { LoopMascot } from '../src/components/LoopMascot';
import { playSfx } from '../src/lib/sfx';
import { requestNotificationPermission } from '../src/lib/notifications';

export default function OnboardingScreen() {
  const { theme } = useAppTheme();
  const {
    userName,
    setUserName,
    privacyAccepted,
    setPrivacyAccepted,
    setNotificationsEnabled,
    completeOnboarding,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [nameInput, setNameInput] = useState(userName);
  const [agreed, setAgreed] = useState(privacyAccepted);
  const [privacyOpen, setPrivacyOpen] = useState(false);
  const [agreeError, setAgreeError] = useState('');
  const [busy, setBusy] = useState(false);
  const [camPerm, requestCamPerm] = useCameraPermissions();
  const [mediaGranted, setMediaGranted] = useState(false);
  const [notifGranted, setNotifGranted] = useState(false);

  const logoScale = useSharedValue(0.8);
  const logoOpacity = useSharedValue(0);
  const haloScale = useSharedValue(0.96);
  const bodyY = useSharedValue(14);
  const bodyOpacity = useSharedValue(0);

  useEffect(() => {
    logoScale.set(withSpring(1, { duration: 600, dampingRatio: 0.8, reduceMotion: ReduceMotion.System }));
    logoOpacity.set(withTiming(1, { duration: 380, easing: Easing.bezier(0.23, 1, 0.32, 1) }));
    haloScale.set(
      withRepeat(
        withTiming(1.12, { duration: 2400, easing: Easing.inOut(Easing.ease), reduceMotion: ReduceMotion.System }),
        -1,
        true
      )
    );
    bodyY.set(withDelay(100, withSpring(0, { duration: 460, dampingRatio: 1, reduceMotion: ReduceMotion.System })));
    bodyOpacity.set(withDelay(100, withTiming(1, { duration: 380 })));
  }, [bodyOpacity, bodyY, haloScale, logoOpacity, logoScale]);

  const logoAnim = useAnimatedStyle(() => ({
    opacity: logoOpacity.get(),
    transform: [{ scale: logoScale.get() }],
  }));
  const haloAnim = useAnimatedStyle(() => ({
    transform: [{ scale: haloScale.get() }],
  }));
  const bodyAnim = useAnimatedStyle(() => ({
    opacity: bodyOpacity.get(),
    transform: [{ translateY: bodyY.get() }],
  }));

  const toggleAgree = () => {
    const next = !agreed;
    setAgreed(next);
    if (next) setAgreeError('');
    playSfx('tap');
    Haptics.selectionAsync().catch(() => {});
  };

  const finishSetup = async (openPair: boolean) => {
    if (busy) return;
    if (!agreed) {
      playSfx('error');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Warning).catch(() => {});
      setAgreeError('Please tick the box to agree to the Privacy Policy.');
      return;
    }
    setBusy(true);
    try {
      const cleanName = nameInput.trim();
      if (cleanName) setUserName(cleanName);
      setPrivacyAccepted(true);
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
      behavior={Platform.OS === 'ios' ? 'padding' : 'height'}
    >
      <ScrollView
        contentContainerStyle={[
          styles.content,
          {
            paddingTop: Math.max(18, insets.top + 14),
            paddingBottom: Math.max(20, insets.bottom + 18),
          },
        ]}
        keyboardShouldPersistTaps="handled"
        showsVerticalScrollIndicator={false}
      >
        {/* Top Block: Compact Logo + Heading */}
        <View style={styles.topBlock}>
          <View style={styles.logoStage}>
            <Animated.View style={[styles.halo, { borderColor: c.border }, haloAnim]} />
            <Animated.View style={[styles.circleLogoWrap, { borderColor: c.border }, logoAnim]}>
              <Image source={require('../assets/icon.png')} style={styles.logoImg} resizeMode="contain" />
            </Animated.View>
          </View>
          <Text style={[styles.headline, { color: c.foreground }]}>NS Cloud Drive</Text>
          <Text style={[styles.tagline, { color: c.mutedForeground }]}>
            PC, clouds, VPS, and phone in one fluid glass drive.
          </Text>
        </View>

        {/* Upper-Middle Block: Name Input (always above keyboard) + Centered Privacy Tick */}
        <Animated.View style={[styles.formBlock, bodyAnim]}>
          <View style={[styles.nameCard, { backgroundColor: c.card, borderColor: c.border }]}>
            <Text style={[styles.nameLabel, { color: c.mutedForeground }]}>Your name</Text>
            <GlidingCaretInput
              theme={theme}
              value={nameInput}
              onChangeText={setNameInput}
              placeholder="What should we call you?"
              autoCapitalize="words"
              returnKeyType="done"
              maxLength={40}
              mono={false}
            />
          </View>

          {/* Flowing Permissions Setup (clear reasons before prompting) */}
          <View style={[styles.nameCard, { backgroundColor: c.card, borderColor: c.border, gap: 10 }]}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
              <LoopMascot pose="welcome" size={44} />
              <View style={{ flex: 1 }}>
                <Text style={[styles.nameLabel, { color: c.mutedForeground }]}>Quick Permissions (Tap to Allow)</Text>
                <Text style={[styles.permDesc, { color: c.mutedForeground }]}>
                  Loop only asks for what each feature actually needs.
                </Text>
              </View>
            </View>
            <View style={styles.permRow}>
              <View style={{ flex: 1 }}>
                <Text style={[styles.permTitle, { color: c.foreground }]}>Notifications</Text>
                <Text style={[styles.permDesc, { color: c.mutedForeground }]}>
                  Update alerts, pairing approvals &amp; finished backups.
                </Text>
              </View>
              <Pressable
                onPress={async () => {
                  playSfx('tap');
                  const r = await requestNotificationPermission();
                  const ok = r === 'granted' || r === 'unsupported';
                  setNotifGranted(ok);
                  setNotificationsEnabled(ok);
                }}
                style={[styles.permPill, { backgroundColor: notifGranted ? '#10B981' : c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: notifGranted ? '#FFFFFF' : c.foreground, fontSize: 11.5, fontWeight: '700' }}>
                  {notifGranted ? 'Allowed' : 'Allow'}
                </Text>
              </Pressable>
            </View>
            <View style={[styles.permRow, { borderTopWidth: 1, borderTopColor: c.border, paddingTop: 8 }]}>
              <View style={{ flex: 1 }}>
                <Text style={[styles.permTitle, { color: c.foreground }]}>Photos, Videos &amp; Audio</Text>
                <Text style={[styles.permDesc, { color: c.mutedForeground }]}>
                  Browse, play, preview &amp; back up your phone media.
                </Text>
              </View>
              <Pressable
                onPress={async () => {
                  playSfx('tap');
                  const r = await MediaLibrary.requestPermissionsAsync();
                  setMediaGranted(Boolean(r.granted));
                }}
                style={[styles.permPill, { backgroundColor: mediaGranted ? '#10B981' : c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: mediaGranted ? '#FFFFFF' : c.foreground, fontSize: 11.5, fontWeight: '700' }}>
                  {mediaGranted ? 'Allowed' : 'Allow'}
                </Text>
              </Pressable>
            </View>
            <View style={[styles.permRow, { borderTopWidth: 1, borderTopColor: c.border, paddingTop: 8 }]}>
              <View style={{ flex: 1 }}>
                <Text style={[styles.permTitle, { color: c.foreground }]}>Camera (QR Pairing)</Text>
                <Text style={[styles.permDesc, { color: c.mutedForeground }]}>
                  Scan your PC QR code for instant PIN-free pairing.
                </Text>
              </View>
              <Pressable
                onPress={async () => {
                  playSfx('tap');
                  await requestCamPerm();
                }}
                style={[styles.permPill, { backgroundColor: camPerm?.granted ? '#10B981' : c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: camPerm?.granted ? '#FFFFFF' : c.foreground, fontSize: 11.5, fontWeight: '700' }}>
                  {camPerm?.granted ? 'Allowed' : 'Allow'}
                </Text>
              </Pressable>
            </View>
          </View>

          {/* Centered Privacy Policy Tick Button */}
          <View style={styles.privacyCenterWrap}>
            <Pressable
              accessibilityRole="checkbox"
              accessibilityLabel="Agree to Privacy Policy"
              accessibilityState={{ checked: agreed }}
              hitSlop={8}
              onPress={toggleAgree}
              style={({ pressed }) => [
                styles.agreePill,
                {
                  backgroundColor: c.card,
                  borderColor: agreeError ? c.destructive : agreed ? c.primary : c.border,
                  minHeight: 48,
                },
                pressed && { transform: [{ scale: 0.97 }] },
              ]}
            >
              <View
                style={[
                  styles.checkbox,
                  {
                    borderColor: agreed ? c.primary : c.mutedForeground,
                    backgroundColor: agreed ? c.primary : 'transparent',
                  },
                ]}
              >
                {agreed ? (
                  <Text style={[styles.checkMark, { color: c.primaryForeground }]}>✓</Text>
                ) : null}
              </View>
              <Text style={[styles.agreeText, { color: c.foreground }]}>
                I agree to the{' '}
                <Text
                  onPress={() => {
                    playSfx('tap');
                    setPrivacyOpen(true);
                  }}
                  style={[styles.privacyLink, { color: c.primary }]}
                >
                  Privacy Policy
                </Text>
              </Text>
            </Pressable>
            {agreeError ? (
              <Text style={[styles.agreeErr, { color: c.destructive }]}>{agreeError}</Text>
            ) : (
              <Text style={[styles.permHint, { color: c.subtleForeground }]}>
                Next, we&apos;ll ask permission for update &amp; backup notifications.
              </Text>
            )}
          </View>
        </Animated.View>

        {/* Bottom Block: Paved Path Primary Action (Hick's Law + Fitts's Law >= 58dp thumb zone) */}
        <Animated.View style={[styles.ctaWrap, bodyAnim]}>
          <Pressable
            disabled={busy}
            accessibilityRole="button"
            accessibilityLabel="Pair with PC (Recommended)"
            onPress={() => finishSetup(true)}
            style={({ pressed }) => [
              styles.primaryBtn,
              {
                backgroundColor: c.primary,
                borderRadius: 18,
                minHeight: 60,
                opacity: agreed ? 1 : 0.72,
              },
              pressed && { transform: [{ scale: 0.96 }] },
            ]}
          >
            <Text style={[styles.primaryText, { color: c.primaryForeground }]}>Pair with PC (Recommended)</Text>
            <Text style={[styles.btnHint, { color: c.primaryForeground, opacity: 0.82 }]}>
              Fastest setup · Scan QR or 8-letter code
            </Text>
          </Pressable>

          <Pressable
            disabled={busy}
            accessibilityRole="button"
            accessibilityLabel="Skip for now and connect a cloud directly"
            onPress={() => finishSetup(false)}
            style={({ pressed }) => [
              {
                minHeight: 48,
                justifyContent: 'center',
                alignItems: 'center',
                opacity: agreed ? 0.92 : 0.65,
              },
              pressed && { transform: [{ scale: 0.97 }] },
            ]}
          >
            <Text style={{ color: c.mutedForeground, fontSize: 13.5, fontWeight: '600' }}>
              Skip for now — connect a cloud directly →
            </Text>
          </Pressable>
        </Animated.View>
      </ScrollView>

      {/* In-App Privacy Policy Modal */}
      <Modal visible={privacyOpen} transparent animationType="fade" onRequestClose={() => setPrivacyOpen(false)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Privacy Policy</Text>
            <Text style={[styles.modalBody, { color: c.mutedForeground }]}>
              • Zero tracking of file names, paths, emails, tokens, or passwords.{'\n'}
              • 8-letter pairing codes &amp; QR sessions expire in 2 minutes and require active Desktop approval.{'\n'}
              • Personal Vault lock (preview) stores only a salted local password verifier and metadata index; full client-side AES-256-GCM file encryption &amp; cloud upload will arrive in a future update.{'\n'}
              • Camera is used only for QR scanning; biometrics unlock only your local Vault.{'\n'}
              • Notifications alert you only about app updates and backup status.{'\n'}
              • Anonymous usage counts are aggregate-only and opt-out in Settings.
            </Text>
            <Pressable
              onPress={() => {
                setPrivacyOpen(false);
                if (!agreed) toggleAgree();
              }}
              style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
            >
              <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Agree &amp; Close</Text>
            </Pressable>
          </LiquidGlassSurface>
        </View>
      </Modal>
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  content: {
    flexGrow: 1,
    paddingHorizontal: 22,
    alignItems: 'center',
    gap: 18,
  },
  topBlock: {
    alignItems: 'center',
    gap: 6,
    marginTop: 6,
  },
  logoStage: {
    width: 128,
    height: 128,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 4,
  },
  halo: {
    position: 'absolute',
    width: 126,
    height: 126,
    borderRadius: 63,
    borderWidth: 1,
    opacity: 0.55,
  },
  circleLogoWrap: {
    width: 98,
    height: 98,
    borderRadius: 49,
    borderWidth: 1.5,
    overflow: 'hidden',
    backgroundColor: '#101828',
    alignItems: 'center',
    justifyContent: 'center',
    padding: 6,
  },
  logoImg: { width: '100%', height: '100%' },
  headline: { fontSize: 25, fontWeight: '700', letterSpacing: -0.5 },
  tagline: { fontSize: 13.5, lineHeight: 19, textAlign: 'center', maxWidth: 300 },
  formBlock: {
    width: '100%',
    gap: 14,
  },
  nameCard: {
    borderWidth: 1,
    borderRadius: 16,
    padding: 12,
    gap: 6,
  },
  nameLabel: { fontSize: 12, fontWeight: '600', marginLeft: 2 },
  nameInput: {
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 14,
    paddingVertical: 11,
    fontSize: 16,
  },
  privacyCenterWrap: {
    alignItems: 'center',
    gap: 8,
    paddingVertical: 4,
  },
  agreePill: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 10,
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 18,
    paddingVertical: 11,
  },
  checkbox: {
    width: 22,
    height: 22,
    borderRadius: 7,
    borderWidth: 1.8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  checkMark: { fontSize: 13, fontWeight: '800', lineHeight: 15 },
  agreeText: { fontSize: 13.5, fontWeight: '500' },
  privacyLink: { fontWeight: '700', textDecorationLine: 'underline' },
  agreeErr: { fontSize: 12, fontWeight: '500', textAlign: 'center' },
  permHint: { fontSize: 11.5, textAlign: 'center' },
  permRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  permTitle: { fontSize: 13, fontWeight: '600' },
  permDesc: { fontSize: 11.5, lineHeight: 16, marginTop: 1 },
  permPill: { borderWidth: 1, borderRadius: 999, paddingHorizontal: 12, paddingVertical: 6 },
  ctaWrap: {
    width: '100%',
    gap: 10,
    marginTop: 'auto',
    paddingTop: 12,
  },
  primaryBtn: { paddingVertical: 14, paddingHorizontal: 20, alignItems: 'center', gap: 2 },
  primaryText: { fontSize: 15.5, fontWeight: '600' },
  secondaryBtn: { paddingVertical: 14, paddingHorizontal: 20, alignItems: 'center', gap: 2 },
  secondaryText: { fontSize: 15.5, fontWeight: '600' },
  btnHint: { fontSize: 12 },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.62)', justifyContent: 'center', padding: 20 },
  modalSheet: { padding: 18, gap: 12 },
  modalTitle: { fontSize: 17, fontWeight: '700' },
  modalBody: { fontSize: 13, lineHeight: 20 },
  modalBtn: { minHeight: 42, alignItems: 'center', justifyContent: 'center', marginTop: 4 },
});
