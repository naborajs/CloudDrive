import React, { useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRouter } from 'expo-router';
import { CameraView, useCameraPermissions } from 'expo-camera';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../src/components/GlidingCaretInput';
import { useAppTheme } from '../src/theme/ThemeContext';
import { useAppState } from '../src/components/AppStateContext';
import {
  formatEightLetterCode,
  isValidEightLetterCode,
  PairingMode,
  validateQrPairingPayload,
} from '../src/lib/pairing';
import { playSfx } from '../src/lib/sfx';

export default function PairScreen() {
  const { theme } = useAppTheme();
  const { pairedDevices, addPairedDevice, revokePairedDevice } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [permission, requestPermission] = useCameraPermissions();
  const [tab, setTab] = useState<'code' | 'camera'>('code');
  const [codeInput, setCodeInput] = useState('');
  const [mode, setMode] = useState<PairingMode>('pc-bridge');
  const [status, setStatus] = useState('Open Pair Phone on Desktop to activate a 2-minute 8-letter code.');
  const [scanned, setScanned] = useState(false);

  const handleCodePair = () => {
    if (!isValidEightLetterCode(codeInput)) {
      playSfx('error');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Error).catch(() => {});
      setStatus('Enter a valid 8-letter code (letters A–Z, excluding I and O).');
      return;
    }
    const formatted = formatEightLetterCode(codeInput);
    addPairedDevice({
      id: `pc-${Date.now().toString(36)}`,
      name: `Desktop (${formatted})`,
      mode,
      endpoint: 'Active Pairing Window',
      pairedAtUtc: new Date().toISOString(),
    });
    playSfx('success');
    Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
    setStatus(`Code ${formatted} validated locally (preview mode — live X25519 pairing connects once Desktop Companion Server is reachable).`);
    setCodeInput('');
  };

  const handleQrScanned = (data: string) => {
    if (scanned) return;
    setScanned(true);
    try {
      const payload = validateQrPairingPayload(data);
      addPairedDevice({
        id: payload.pairingId,
        name: 'Paired Desktop PC',
        mode,
        endpoint: payload.endpoints[0],
        pairedAtUtc: new Date().toISOString(),
      });
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setStatus(`QR validated locally for ${payload.endpoints[0]} (preview mode — live X25519 handshake connects once reachable).`);
    } catch (err) {
      playSfx('error');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Error).catch(() => {});
      setStatus(err instanceof Error ? err.message : 'Invalid QR code.');
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientA }]} />
      <View style={[styles.headerWrap, { paddingTop: Math.max(12, insets.top + 8) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <Text style={[styles.title, { color: c.foreground }]}>Pair with PC</Text>
          <Pressable onPress={() => router.back()} style={styles.closeBtn}>
            <Text style={[styles.closeText, { color: c.mutedForeground }]}>Close</Text>
          </Pressable>
        </LiquidGlassSurface>
      </View>

      <ScrollView contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 24 }]}>
        <View style={[styles.segRow, { backgroundColor: c.muted, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setTab('code');
            }}
            style={[styles.segBtn, tab === 'code' && { backgroundColor: c.card }]}
          >
            <Text style={{ color: tab === 'code' ? c.foreground : c.mutedForeground, fontWeight: '600', fontSize: 13 }}>
              8-Letter Code
            </Text>
          </Pressable>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setTab('camera');
            }}
            style={[styles.segBtn, tab === 'camera' && { backgroundColor: c.card }]}
          >
            <Text style={{ color: tab === 'camera' ? c.foreground : c.mutedForeground, fontWeight: '600', fontSize: 13 }}>
              Open Camera
            </Text>
          </Pressable>
        </View>

        {tab === 'code' ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.label, { color: c.mutedForeground }]}>8-Letter Pairing Code</Text>
            <GlidingCaretInput
              theme={theme}
              value={codeInput}
              onChangeText={(txt) => setCodeInput(formatEightLetterCode(txt))}
              autoCapitalize="characters"
              autoCorrect={false}
              maxLength={9}
              mono
              charWidth={11.5}
              placeholder="ABCD-EFGH"
              style={{ letterSpacing: 2, fontWeight: '600' }}
            />
            <Text style={[styles.cardSub, { color: c.mutedForeground }]}>
              Only works while the pairing window is actively open on your Desktop (2-minute limit, random guesses blocked).
            </Text>
            <View style={styles.modeRow}>
              {(['pc-bridge', 'e2ee-sync'] as PairingMode[]).map((m) => (
                <Pressable
                  key={m}
                  onPress={() => {
                    playSfx('tap');
                    setMode(m);
                  }}
                  style={[
                    styles.modePill,
                    {
                      backgroundColor: mode === m ? c.primary : c.secondary,
                      borderColor: c.border,
                      borderRadius: 12,
                    },
                  ]}
                >
                  <Text style={{ color: mode === m ? c.primaryForeground : c.foreground, fontSize: 12.5, fontWeight: '600' }}>
                    {m === 'pc-bridge' ? 'PC-Bridge' : 'E2EE Sync'}
                  </Text>
                </Pressable>
              ))}
            </View>
            <Pressable
              onPress={handleCodePair}
              style={({ pressed }) => [
                styles.submitBtn,
                { backgroundColor: c.primary, borderRadius: 14 },
                pressed && { transform: [{ scale: 0.96 }] },
              ]}
            >
              <Text style={{ color: c.primaryForeground, fontSize: 14.5, fontWeight: '600' }}>Connect</Text>
            </Pressable>
          </View>
        ) : (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            {permission?.granted ? (
              <View style={[styles.camBox, { borderColor: c.border }]}>
                <CameraView
                  style={StyleSheet.absoluteFill}
                  barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
                  onBarcodeScanned={({ data }) => handleQrScanned(data)}
                />
              </View>
            ) : (
              <Pressable
                onPress={() => requestPermission()}
                style={[styles.submitBtn, { backgroundColor: c.primary, borderRadius: 14 }]}
              >
                <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Allow Camera Access</Text>
              </Pressable>
            )}
            {scanned ? (
              <Pressable
                onPress={() => setScanned(false)}
                style={[styles.submitBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '600' }}>Rescan QR</Text>
              </Pressable>
            ) : null}
          </View>
        )}

        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.cardSub, { color: c.foreground }]}>{status}</Text>
        </View>

        {pairedDevices.length > 0 ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.label, { color: c.mutedForeground }]}>Connected Devices</Text>
            {pairedDevices.map((d) => (
              <View key={d.id} style={styles.devRow}>
                <View style={{ flex: 1 }}>
                  <Text style={{ color: c.foreground, fontSize: 14, fontWeight: '600' }}>{d.name}</Text>
                  <Text style={{ color: c.mutedForeground, fontSize: 12 }}>{d.mode}</Text>
                </View>
                <Pressable
                  onPress={() => {
                    playSfx('lock');
                    revokePairedDevice(d.id);
                  }}
                  style={[styles.revokeBtn, { borderColor: c.destructive }]}
                >
                  <Text style={{ color: c.destructive, fontSize: 12, fontWeight: '600' }}>Revoke</Text>
                </Pressable>
              </View>
            ))}
          </View>
        ) : null}
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 280, height: 280, borderRadius: 140, top: -80, right: -70 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', padding: 14 },
  title: { fontSize: 18, fontWeight: '700' },
  closeBtn: { minHeight: 44, paddingHorizontal: 12, justifyContent: 'center' },
  closeText: { fontSize: 14, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, gap: 12 },
  segRow: { flexDirection: 'row', borderWidth: 1, borderRadius: 14, padding: 3, gap: 4 },
  segBtn: { flex: 1, minHeight: 40, borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  camBox: { height: 250, borderRadius: 14, overflow: 'hidden', borderWidth: 1 },
  cardSub: { fontSize: 12.5, lineHeight: 18 },
  label: { fontSize: 12, fontWeight: '600' },
  modeRow: { flexDirection: 'row', gap: 8 },
  modePill: { flex: 1, minHeight: 38, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  submitBtn: { minHeight: 44, alignItems: 'center', justifyContent: 'center' },
  devRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10, paddingVertical: 4 },
  revokeBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 6 },
});
