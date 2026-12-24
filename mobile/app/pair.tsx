import React, { useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import { CameraView, useCameraPermissions } from 'expo-camera';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../src/components/GlidingCaretInput';
import { useAppTheme } from '../src/theme/ThemeContext';
import { isValidConfirmationPin, PairingMode, validateQrPairingPayload } from '../src/lib/pairing';

export default function PairScreen() {
  const { theme } = useAppTheme();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [permission, requestPermission] = useCameraPermissions();
  const [scannedRaw, setScannedRaw] = useState('');
  const [pin, setPin] = useState('');
  const [mode, setMode] = useState<PairingMode>('pc-bridge');
  const [status, setStatus] = useState('Scan the QR code shown in Desktop > Pair Phone.');

  const handleValidate = () => {
    try {
      const payload = validateQrPairingPayload(scannedRaw);
      if (!isValidConfirmationPin(pin)) {
        throw new Error('Enter the 6-digit PIN shown on your Desktop screen.');
      }
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setStatus(`Verified QR (${mode}) for ${payload.endpoints[0]}. Ready for X25519 handshake.`);
    } catch (err) {
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Error).catch(() => {});
      setStatus(err instanceof Error ? err.message : 'Invalid QR payload.');
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(12, insets.top + 8) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <Text style={[styles.title, { color: c.foreground }]}>Pair Desktop PC</Text>
          <Pressable onPress={() => router.back()} style={styles.closeBtn}>
            <Text style={[styles.closeText, { color: c.mutedForeground }]}>Close</Text>
          </Pressable>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 24 }]}>
        {permission?.granted ? (
          <View style={[styles.camBox, { borderColor: c.border, borderRadius: theme.radius.card }]}>
            <CameraView
              style={StyleSheet.absoluteFill}
              barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
              onBarcodeScanned={({ data }) => {
                if (!scannedRaw) {
                  setScannedRaw(data);
                  Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
                  setStatus('QR captured! Enter the 6-digit PIN from your Desktop screen.');
                }
              }}
            />
          </View>
        ) : (
          <Pressable
            onPress={() => requestPermission()}
            style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}
          >
            <Text style={[styles.cardTitle, { color: c.foreground }]}>Enable Camera for QR Scan</Text>
            <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
              Tap to grant camera access. Zero tokens, cookies, or PINs are stored in QR codes.
            </Text>
          </Pressable>
        )}

        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.label, { color: c.mutedForeground }]}>6-Digit Confirmation PIN</Text>
          <GlidingCaretInput
            theme={theme}
            value={pin}
            onChangeText={(txt) => setPin(txt.replace(/[^0-9]/g, '').slice(0, 6))}
            keyboardType="number-pad"
            maxLength={6}
            mono
            placeholder="000000"
          />

          <View style={styles.modeRow}>
            {(['pc-bridge', 'e2ee-sync'] as PairingMode[]).map((m) => (
              <Pressable
                key={m}
                onPress={() => setMode(m)}
                style={[
                  styles.modePill,
                  {
                    backgroundColor: mode === m ? c.primary : c.muted,
                    borderColor: c.border,
                    borderRadius: theme.radius.button,
                  },
                ]}
              >
                <Text style={{ color: mode === m ? c.primaryForeground : c.foreground, fontSize: 12.5, fontWeight: '600' }}>
                  {m === 'pc-bridge' ? 'PC-Bridge' : 'E2EE Sync'}
                </Text>
              </Pressable>
            ))}
          </View>

          <Text style={[styles.cardSub, { color: c.mutedForeground }]}>{status}</Text>
          {scannedRaw ? (
            <Pressable
              onPress={() => {
                setScannedRaw('');
                setStatus('Ready to scan a new Desktop QR code.');
              }}
              style={[styles.modePill, { backgroundColor: c.muted, borderColor: c.border, borderRadius: theme.radius.button }]}
            >
              <Text style={{ color: c.foreground, fontSize: 13, fontWeight: '600' }}>Rescan QR</Text>
            </Pressable>
          ) : null}
          <Pressable
            onPress={handleValidate}
            style={({ pressed }) => [
              styles.submitBtn,
              { backgroundColor: c.primary, borderRadius: theme.radius.button },
              pressed && { transform: [{ scale: 0.96 }] },
            ]}
          >
            <Text style={{ color: c.primaryForeground, fontSize: 14, fontWeight: '600' }}>Validate &amp; Pair</Text>
          </Pressable>
        </View>
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', padding: 14 },
  title: { fontSize: 18, fontWeight: '600' },
  closeBtn: { minHeight: 44, paddingHorizontal: 12, justifyContent: 'center' },
  closeText: { fontSize: 14, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, gap: 12 },
  camBox: { height: 240, overflow: 'hidden', borderWidth: 1 },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  cardTitle: { fontSize: 15, fontWeight: '600' },
  cardSub: { fontSize: 12.5, lineHeight: 18 },
  label: { fontSize: 12, fontWeight: '600' },
  modeRow: { flexDirection: 'row', gap: 8 },
  modePill: { flex: 1, minHeight: 38, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  submitBtn: { minHeight: 44, alignItems: 'center', justifyContent: 'center' },
});
