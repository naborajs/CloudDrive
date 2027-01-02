import React, { useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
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
import { CameraView, useCameraPermissions } from 'expo-camera';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../src/components/GlidingCaretInput';
import { LoopMascot } from '../src/components/LoopMascot';
import { LoopStatusBanner } from '../src/components/LoopStatusBanner';
import { useAppTheme } from '../src/theme/ThemeContext';
import { useAppState } from '../src/components/AppStateContext';
import {
  formatEightLetterCode,
  isValidConfirmationPin,
  isValidEightLetterCode,
  normalizeEndpoint,
  PairingMode,
  QrPairingPayload,
  validateQrPairingPayload,
} from '../src/lib/pairing';
import {
  CompanionApiClient,
  findReachableEndpoint,
  resolvePairingCodeViaRelay,
} from '../src/lib/companionClient';
import {
  decryptEnvelope,
  deriveSessionKey,
  generateClientX25519KeyPair,
} from '../src/lib/pairingCrypto';
import { playSfx } from '../src/lib/sfx';

interface DecryptedGrant {
  deviceId: string;
  token: string;
  mode: PairingMode;
  pairedAt: string;
}

export default function PairScreen() {
  const { theme } = useAppTheme();
  const { userName, pairedDevices, completeRealPairing, revokePairedDevice } = useAppState();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const c = theme.colors;

  const [permission, requestPermission] = useCameraPermissions();
  const [tab, setTab] = useState<'camera' | 'code'>('camera');
  const [torch, setTorch] = useState(false);
  const [mode, setMode] = useState<PairingMode>('e2ee-sync');
  const [codeInput, setCodeInput] = useState('');
  const [scannedPayload, setScannedPayload] = useState<QrPairingPayload | null>(null);
  const [pinInput, setPinInput] = useState('');
  const [manualEndpoint, setManualEndpoint] = useState('');
  const [showManual, setShowManual] = useState(false);
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState('Open Pair Phone on your PC, then scan the QR code or enter the 8-letter code.');
  const [statusKind, setStatusKind] = useState<'info' | 'ok' | 'err'>('info');
  const cancelledRef = useRef(false);
  const scanLockRef = useRef(false);

  useEffect(() => {
    cancelledRef.current = false;
    return () => {
      cancelledRef.current = true;
    };
  }, []);

  const deviceLabel = userName ? `${userName}'s Phone` : Platform.OS === 'ios' ? 'iPhone' : 'Android Phone';

  const setErr = (msg: string) => {
    setStatusKind('err');
    setStatus(msg);
    playSfx('error');
    Haptics.notificationAsync(Haptics.NotificationFeedbackType.Error).catch(() => {});
  };

  const setInfo = (msg: string) => {
    setStatusKind('info');
    setStatus(msg);
  };

  const pollUntilApproved = async (
    endpoint: string,
    pcName: string,
    pairingId: string,
    sessionKey: Uint8Array,
    chosenMode: PairingMode
  ) => {
    const client = new CompanionApiClient({ endpoint, timeoutMs: 8000 });
    const deadline = Date.now() + 120_000;
    while (!cancelledRef.current && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 1400));
      if (cancelledRef.current) return;
      const st = await client.pairingStatus(pairingId);
      if (st.status === 'approved' && st.envelope) {
        const grant = decryptEnvelope<DecryptedGrant>(sessionKey, st.envelope, 'grant');
        const authed = new CompanionApiClient({ endpoint, bearerToken: grant.token, timeoutMs: 10000 });
        const drivesRes = await authed.listDrives();
        let syncedJson: string | undefined;
        if (chosenMode === 'e2ee-sync') {
          try {
            const syncRes = await authed.syncAccounts();
            const bundle = decryptEnvelope<{ accounts?: unknown[] }>(sessionKey, syncRes.envelope, 'sync');
            syncedJson = JSON.stringify(bundle.accounts ?? []);
          } catch {
            // PC-bridge still succeeds if sync bundle unavailable
          }
        }
        const healthInfo = await authed.health().catch(() => null);
        const allEndpoints = Array.from(
          new Set([endpoint, ...(healthInfo?.endpoints ?? [])].filter((u) => /^https?:\/\//i.test(u)))
        );
        await completeRealPairing(
          {
            id: grant.deviceId,
            name: pcName,
            mode: grant.mode,
            endpoint,
            endpoints: allEndpoints,
            pairedAtUtc: grant.pairedAt || new Date().toISOString(),
          },
          grant.token,
          drivesRes.drives ?? [],
          syncedJson
        );
        setStatusKind('ok');
        setStatus(`Connected to ${pcName}! Loaded ${(drivesRes.drives ?? []).length} drive(s).`);
        playSfx('success');
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
        setScannedPayload(null);
        setPinInput('');
        setCodeInput('');
        setTimeout(() => {
          if (!cancelledRef.current) router.back();
        }, 900);
        return;
      }
      if (st.status === 'denied') {
        throw new Error(`Pairing request was denied on ${pcName}.`);
      }
      if (st.status === 'expired') {
        throw new Error('Pairing session expired. Click Start Pairing again on your PC.');
      }
    }
    if (cancelledRef.current) return;
    throw new Error(`Timed out waiting for approval on ${pcName}.`);
  };

  const handleQrScanned = (raw: string) => {
    if (scanLockRef.current || scannedPayload || busy) return;
    try {
      const payload = validateQrPairingPayload(raw);
      scanLockRef.current = true;
      setScannedPayload(payload);
      playSfx('tap');
      Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {});
      if (payload.qrChallenge) {
        // Direct PIN-free QR handshake! Desktop Allow/Deny still gates access.
        runQrHandshake(payload, '').catch(() => {});
      } else {
        setInfo(`QR detected for ${payload.pcName || 'Desktop PC'}. Enter the 6-digit PIN shown on your PC and tap Connect.`);
      }
    } catch (err) {
      scanLockRef.current = false;
      setErr(err instanceof Error ? err.message : 'Invalid QR code.');
    }
  };

  const runQrHandshake = async (payload: QrPairingPayload, pinValue: string) => {
    setBusy(true);
    try {
      const targets = manualEndpoint.trim()
        ? [normalizeEndpoint(manualEndpoint.trim()), ...payload.endpoints]
        : payload.endpoints;
      setInfo(`QR verified for ${payload.pcName || 'Desktop PC'}. Connecting...`);
      const reachable = await findReachableEndpoint(targets);
      const kp = generateClientX25519KeyPair();
      const sessionKey = deriveSessionKey(kp.privateKey, payload.serverPubKey, payload.pairingId);
      const client = new CompanionApiClient({ endpoint: reachable.endpoint, timeoutMs: 10000 });
      await client.handshake({
        pairingId: payload.pairingId,
        clientPubKey: kp.publicKeyB64u,
        ...(payload.qrChallenge ? { qrChallenge: payload.qrChallenge } : { pin: pinValue.trim() }),
        deviceName: deviceLabel,
        mode,
      });
      setInfo(`Waiting for you to click Allow on ${reachable.pcName}...`);
      await pollUntilApproved(reachable.endpoint, reachable.pcName, payload.pairingId, sessionKey, mode);
    } catch (err) {
      setErr(err instanceof Error ? err.message : 'Pairing failed.');
    } finally {
      setBusy(false);
    }
  };

  const handleQrHandshake = async () => {
    if (!scannedPayload || busy) return;
    if (!scannedPayload.qrChallenge && !isValidConfirmationPin(pinInput)) {
      setErr('Enter the exact 6-digit PIN shown on your PC.');
      return;
    }
    await runQrHandshake(scannedPayload, pinInput);
  };

  const handleCodePair = async () => {
    if (busy) return;
    if (!isValidEightLetterCode(codeInput)) {
      setErr('Enter a valid 8-letter code (letters A–Z, excluding I and O).');
      return;
    }
    setBusy(true);
    try {
      const formatted = formatEightLetterCode(codeInput);
      setInfo(`Looking up pairing code ${formatted}...`);
      const resolved = await resolvePairingCodeViaRelay(codeInput);
      const targets = manualEndpoint.trim()
        ? [normalizeEndpoint(manualEndpoint.trim()), ...resolved.endpoints]
        : resolved.endpoints;
      setInfo(`Reaching ${resolved.pcName} on your network...`);
      const reachable = await findReachableEndpoint(targets);
      const kp = generateClientX25519KeyPair();
      const client = new CompanionApiClient({ endpoint: reachable.endpoint, timeoutMs: 10000 });
      const hs = await client.handshakeByCode({
        pairingCode: codeInput,
        clientPubKey: kp.publicKeyB64u,
        deviceName: deviceLabel,
        mode,
      });
      const sessionKey = deriveSessionKey(kp.privateKey, hs.serverPubKey, hs.pairingId);
      setInfo(`Waiting for you to click Allow on ${reachable.pcName}...`);
      await pollUntilApproved(reachable.endpoint, reachable.pcName, hs.pairingId, sessionKey, mode);
    } catch (err) {
      setErr(err instanceof Error ? err.message : 'Could not pair with that code.');
    } finally {
      setBusy(false);
    }
  };

  const statusColor = statusKind === 'err' ? c.destructive : statusKind === 'ok' ? c.success : c.foreground;

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(12, insets.top + 8) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerRow}>
          <Text style={[styles.title, { color: c.foreground }]}>Pair with PC</Text>
          <Pressable onPress={() => router.back()} style={styles.closeBtn}>
            <Text style={[styles.closeText, { color: c.mutedForeground }]}>Close</Text>
          </Pressable>
        </LiquidGlassSurface>
      </View>

      <ScrollView
        contentContainerStyle={[styles.scroll, { paddingBottom: insets.bottom + 28 }]}
        keyboardShouldPersistTaps="handled"
      >
        <View style={[styles.segRow, { backgroundColor: c.muted, borderColor: c.border }]}>
          <Pressable
            onPress={() => {
              playSfx('tap');
              setTab('camera');
            }}
            style={[styles.segBtn, tab === 'camera' && { backgroundColor: c.card }]}
          >
            <Text style={{ color: tab === 'camera' ? c.foreground : c.mutedForeground, fontWeight: '600', fontSize: 13 }}>
              Scan QR
            </Text>
          </Pressable>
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
        </View>

        <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
          <Text style={[styles.label, { color: c.mutedForeground }]}>Connection Mode</Text>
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
                    backgroundColor: mode === m ? c.primary : c.muted,
                    borderColor: c.border,
                    borderRadius: 12,
                  },
                ]}
              >
                <Text style={{ color: mode === m ? c.primaryForeground : c.foreground, fontSize: 12.5, fontWeight: '600' }}>
                  {m === 'pc-bridge' ? 'PC-Bridge' : 'PC + Sync Keys'}
                </Text>
              </Pressable>
            ))}
          </View>
          <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>
            {mode === 'pc-bridge'
              ? 'Live access to your PC & mounted clouds. Zero keys leave the PC.'
              : 'Also syncs encrypted cloud accounts into phone Keystore for PC-off access.'}
          </Text>
        </View>

        {tab === 'camera' ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            {!scannedPayload ? (
              permission?.granted ? (
                <View style={[styles.camBox, { borderColor: c.border }]}>
                  <CameraView
                    style={StyleSheet.absoluteFill}
                    enableTorch={torch}
                    barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
                    onBarcodeScanned={({ data }) => handleQrScanned(data)}
                  />
                  {/* Crisp Viewfinder Reticle Overlay */}
                  <View pointerEvents="none" style={styles.reticleWrap}>
                    <View style={styles.reticle}>
                      <View style={[styles.corner, styles.cTL]} />
                      <View style={[styles.corner, styles.cTR]} />
                      <View style={[styles.corner, styles.cBL]} />
                      <View style={[styles.corner, styles.cBR]} />
                    </View>
                  </View>
                  <Pressable
                    onPress={() => setTorch((t) => !t)}
                    style={styles.torchBtn}
                  >
                    <Text style={{ color: '#fff', fontSize: 12, fontWeight: '600' }}>
                      {torch ? 'Flash On' : 'Flash'}
                    </Text>
                  </Pressable>
                </View>
              ) : (
                <Pressable
                  onPress={() => requestPermission()}
                  style={[styles.submitBtn, { backgroundColor: c.primary, borderRadius: 14 }]}
                >
                  <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>Allow Camera Access</Text>
                </Pressable>
              )
            ) : (
              <>
                <Text style={{ color: c.foreground, fontSize: 14, fontWeight: '600' }}>
                  PC: {scannedPayload.pcName || 'Desktop PC'}
                </Text>
                <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
                  {scannedPayload.endpoints[0]}
                </Text>
                {scannedPayload.qrChallenge ? (
                  <Text style={{ color: busy ? c.primary : c.mutedForeground, fontSize: 12.5, lineHeight: 18, marginTop: 4 }}>
                    {busy
                      ? 'QR verified - click Allow on your PC to finish pairing.'
                      : 'No PIN needed for QR scan. Tap Retry or Rescan if needed.'}
                  </Text>
                ) : (
                  <>
                    <Text style={[styles.label, { color: c.mutedForeground, marginTop: 4 }]}>6-Digit PIN from PC (legacy QR)</Text>
                    <GlidingCaretInput
                      theme={theme}
                      value={pinInput}
                      onChangeText={(txt) => setPinInput(txt.replace(/[^0-9]/g, '').slice(0, 6))}
                      keyboardType="number-pad"
                      maxLength={6}
                      mono
                      placeholder="000000"
                    />
                  </>
                )}
                <View style={{ flexDirection: 'row', gap: 8 }}>
                  <Pressable
                    disabled={busy}
                    onPress={() => {
                      scanLockRef.current = false;
                      setScannedPayload(null);
                      setPinInput('');
                      setInfo('Ready to scan a new QR code.');
                    }}
                    style={[styles.submitBtn, { flex: 1, backgroundColor: c.secondary, borderRadius: 12 }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600' }}>Rescan</Text>
                  </Pressable>
                  <Pressable
                    disabled={busy}
                    onPress={handleQrHandshake}
                    style={[styles.submitBtn, { flex: 2, backgroundColor: c.primary, borderRadius: 12 }]}
                  >
                    {busy ? (
                      <ActivityIndicator color={c.primaryForeground} />
                    ) : (
                      <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>
                        {scannedPayload.qrChallenge ? 'Retry' : 'Connect to PC'}
                      </Text>
                    )}
                  </Pressable>
                </View>
              </>
            )}
          </View>
        ) : (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.label, { color: c.mutedForeground }]}>Enter 8-Letter Code</Text>
            <GlidingCaretInput
              theme={theme}
              value={codeInput}
              onChangeText={(txt) => {
                const raw = txt.replace(/[^A-Za-z]/g, '').toUpperCase().slice(0, 8);
                setCodeInput(raw.length > 4 ? `${raw.slice(0, 4)}-${raw.slice(4)}` : raw);
              }}
              placeholder="ABCD-EFGH"
              autoCapitalize="characters"
              autoCorrect={false}
              maxLength={9}
              mono
            />
            <Pressable
              disabled={busy}
              accessibilityRole="button"
              accessibilityLabel="Connect to PC"
              onPress={handleCodePair}
              style={({ pressed }) => [
                styles.submitBtn,
                { backgroundColor: c.primary, borderRadius: 14, minHeight: 52 },
                pressed && { transform: [{ scale: 0.96 }] },
              ]}
            >
              <Text style={{ color: c.primaryForeground, fontSize: 15, fontWeight: '700' }}>
                {busy ? 'Connecting...' : 'Connect to PC'}
              </Text>
            </Pressable>
          </View>
        )}

        <Pressable onPress={() => setShowManual((s) => !s)} style={{ paddingHorizontal: 4 }}>
          <Text style={{ color: c.mutedForeground, fontSize: 12, fontWeight: '600' }}>
            {showManual ? '▾ Hide custom PC URL override' : '▸ Optional: custom LAN / Tailscale URL'}
          </Text>
        </Pressable>
        {showManual ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <TextInput
              value={manualEndpoint}
              onChangeText={setManualEndpoint}
              placeholder="http://192.168.1.10:54321"
              placeholderTextColor={c.subtleForeground}
              autoCapitalize="none"
              autoCorrect={false}
              style={[styles.rawInput, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
            />
          </View>
        ) : null}

        {busy ? (
          <LoopStatusBanner
            pose="upload"
            message={status}
            tone="primary"
          />
        ) : (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: statusKind === 'err' ? c.destructive : statusKind === 'ok' ? c.success : c.border, borderRadius: theme.radius.card, flexDirection: 'row', alignItems: 'center', gap: 10 }]}>
            <LoopMascot
              pose={statusKind === 'err' ? 'oops' : statusKind === 'ok' ? 'thank-you' : 'point-right'}
              size={34}
            />
            <Text style={[styles.cardSub, { color: statusColor, flex: 1 }]}>{status}</Text>
          </View>
        )}

        {pairedDevices.length > 0 ? (
          <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.label, { color: c.mutedForeground }]}>Connected PCs</Text>
            {pairedDevices.map((d) => (
              <View key={d.id} style={styles.devRow}>
                <View style={{ flex: 1 }}>
                  <Text style={{ color: c.foreground, fontSize: 14, fontWeight: '600' }}>{d.name}</Text>
                  <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>{d.mode} · {d.endpoint}</Text>
                </View>
                <Pressable
                  onPress={async () => {
                    playSfx('lock');
                    const res = await revokePairedDevice(d.id);
                    setInfo(res.message);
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
  headerWrap: { paddingHorizontal: 14, paddingBottom: 8 },
  headerRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', padding: 14 },
  title: { fontSize: 18, fontWeight: '700' },
  closeBtn: { minHeight: 44, paddingHorizontal: 12, justifyContent: 'center' },
  closeText: { fontSize: 14, fontWeight: '600' },
  scroll: { paddingHorizontal: 14, gap: 12 },
  segRow: { flexDirection: 'row', borderWidth: 1, borderRadius: 14, padding: 3, gap: 4 },
  segBtn: { flex: 1, minHeight: 40, borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  camBox: { height: 280, borderRadius: 14, overflow: 'hidden', borderWidth: 1, position: 'relative' },
  reticleWrap: { position: 'absolute', top: 0, right: 0, bottom: 0, left: 0, alignItems: 'center', justifyContent: 'center' },
  reticle: { width: 196, height: 196, position: 'relative' },
  corner: { position: 'absolute', width: 28, height: 28, borderColor: '#FFFFFF' },
  cTL: { top: 0, left: 0, borderTopWidth: 3.5, borderLeftWidth: 3.5, borderTopLeftRadius: 8 },
  cTR: { top: 0, right: 0, borderTopWidth: 3.5, borderRightWidth: 3.5, borderTopRightRadius: 8 },
  cBL: { bottom: 0, left: 0, borderBottomWidth: 3.5, borderLeftWidth: 3.5, borderBottomLeftRadius: 8 },
  cBR: { bottom: 0, right: 0, borderBottomWidth: 3.5, borderRightWidth: 3.5, borderBottomRightRadius: 8 },
  torchBtn: {
    position: 'absolute',
    bottom: 12,
    right: 12,
    backgroundColor: 'rgba(0,0,0,0.62)',
    paddingHorizontal: 12,
    paddingVertical: 7,
    borderRadius: 999,
  },
  rawInput: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  cardSub: { fontSize: 12.5, lineHeight: 18 },
  label: { fontSize: 12, fontWeight: '600' },
  modeRow: { flexDirection: 'row', gap: 8 },
  modePill: { flex: 1, minHeight: 38, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  submitBtn: { minHeight: 44, alignItems: 'center', justifyContent: 'center' },
  devRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 10, paddingVertical: 4 },
  revokeBtn: { borderWidth: 1, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 6 },
});
