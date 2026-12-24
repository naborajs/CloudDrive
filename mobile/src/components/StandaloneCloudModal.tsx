import React, { useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Linking,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import * as Clipboard from 'expo-clipboard';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from './LiquidGlassSurface';
import { useAppTheme } from '../theme/ThemeContext';
import { playSfx } from '../lib/sfx';
import {
  buildGoogleOAuthUrl,
  derivePkceChallenge,
  exchangeGoogleOAuthCode,
  formatTeraBoxCookieHeader,
  generateOAuthState,
  generatePkceVerifier,
  GOOGLE_OAUTH_REDIRECT_URI,
  StandaloneGoogleSecret,
  StandaloneTeraBoxSecret,
  TERABOX_DEFAULT_BASE_URL,
  verifyGoogleDriveToken,
  verifyTeraBoxSession,
} from '../lib/standaloneClouds';
import { saveStandaloneCredential } from '../lib/secureTokens';
import { ConnectedCloudAccount } from './AppStateContext';

interface StandaloneCloudModalProps {
  visible: boolean;
  onClose: () => void;
  onConnected: (account: ConnectedCloudAccount) => void;
}

type ProviderTab = 'gdrive' | 'terabox' | 'vps';

export function StandaloneCloudModal({ visible, onClose, onConnected }: StandaloneCloudModalProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;

  const [tab, setTab] = useState<ProviderTab>('gdrive');
  const [gdMode, setGdMode] = useState<'oauth' | 'token'>('oauth');
  const [gdClientId, setGdClientId] = useState('');
  const [gdToken, setGdToken] = useState('');
  const [tbCookie, setTbCookie] = useState('');
  const [tbJsToken, setTbJsToken] = useState('');
  const [vpsLabel, setVpsLabel] = useState('');
  const [vpsHost, setVpsHost] = useState('');
  const [vpsPort, setVpsPort] = useState('22');
  const [vpsUser, setVpsUser] = useState('ubuntu');
  const [vpsKeyOrPass, setVpsKeyOrPass] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');
  const [msgKind, setMsgKind] = useState<'info' | 'err' | 'ok'>('info');

  const pendingOAuthRef = useRef<{ state: string; verifier: string; clientId: string } | null>(null);
  const closeTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const onCloseRef = useRef(onClose);
  const onConnectedRef = useRef(onConnected);
  onCloseRef.current = onClose;
  onConnectedRef.current = onConnected;

  const scheduleClose = () => {
    if (closeTimerRef.current) clearTimeout(closeTimerRef.current);
    closeTimerRef.current = setTimeout(() => {
      closeTimerRef.current = null;
      onCloseRef.current();
    }, 650);
  };

  useEffect(() => {
    return () => {
      if (closeTimerRef.current) clearTimeout(closeTimerRef.current);
    };
  }, []);

  useEffect(() => {
    if (!visible) {
      if (closeTimerRef.current) {
        clearTimeout(closeTimerRef.current);
        closeTimerRef.current = null;
      }
      return;
    }
    const sub = Linking.addEventListener('url', async ({ url }) => {
      if (!url.startsWith(GOOGLE_OAUTH_REDIRECT_URI) || !pendingOAuthRef.current) return;
      const pending = pendingOAuthRef.current;
      pendingOAuthRef.current = null;
      setBusy(true);
      setMsgKind('info');
      setMsg('Completing Google sign-in...');
      try {
        const parsed = new URL(url);
        const err = parsed.searchParams.get('error');
        if (err) throw new Error(`Google sign-in cancelled: ${err}`);
        const state = parsed.searchParams.get('state') || '';
        const code = parsed.searchParams.get('code') || '';
        if (!state || state !== pending.state) {
          throw new Error('OAuth state mismatch. Please try again.');
        }
        if (!code) throw new Error('Missing authorization code from Google.');

        const secret = await exchangeGoogleOAuthCode({
          clientId: pending.clientId,
          code,
          codeVerifier: pending.verifier,
          redirectUri: GOOGLE_OAUTH_REDIRECT_URI,
        });
        const profile = await verifyGoogleDriveToken(secret.accessToken);
        const id = `gd_${Date.now().toString(36)}`;
        await saveStandaloneCredential(id, JSON.stringify(secret));
        onConnectedRef.current({
          id,
          providerId: 'gdrive',
          displayName: profile.displayName,
          totalBytes: profile.totalBytes,
          usedBytes: profile.usedBytes,
          addedAtUtc: new Date().toISOString(),
          isStandalone: true,
        });
        playSfx('success');
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
        setMsgKind('ok');
        setMsg(`Connected Google Drive: ${profile.displayName}`);
        scheduleClose();
      } catch (err) {
        playSfx('error');
        setMsgKind('err');
        setMsg(err instanceof Error ? err.message : 'Google sign-in failed.');
      } finally {
        setBusy(false);
      }
    });
    return () => sub.remove();
  }, [visible]);

  const handleStartGoogleOAuth = async () => {
    if (busy) return;
    if (!gdClientId.trim()) {
      setMsgKind('err');
      setMsg('Enter your Google OAuth Client ID (Android/Web) to sign in.');
      return;
    }
    try {
      const state = generateOAuthState();
      const verifier = generatePkceVerifier();
      const challenge = derivePkceChallenge(verifier);
      pendingOAuthRef.current = { state, verifier, clientId: gdClientId.trim() };
      const authUrl = buildGoogleOAuthUrl({
        clientId: gdClientId.trim(),
        state,
        codeChallenge: challenge,
      });
      setMsgKind('info');
      setMsg('Opening Google sign-in in your browser...');
      playSfx('tap');
      await Linking.openURL(authUrl);
    } catch (err) {
      pendingOAuthRef.current = null;
      playSfx('error');
      setMsgKind('err');
      setMsg(err instanceof Error ? err.message : 'Could not open Google sign-in.');
    }
  };

  const handleVerifyGoogleToken = async () => {
    if (busy) return;
    if (!gdToken.trim()) {
      setMsgKind('err');
      setMsg('Paste a valid Google Drive access token first.');
      return;
    }
    setBusy(true);
    setMsgKind('info');
    setMsg('Verifying token with Google Drive...');
    try {
      const profile = await verifyGoogleDriveToken(gdToken.trim());
      const id = `gd_${Date.now().toString(36)}`;
      const secret: StandaloneGoogleSecret = {
        kind: 'gdrive',
        accessToken: gdToken.trim(),
      };
      await saveStandaloneCredential(id, JSON.stringify(secret));
      onConnected({
        id,
        providerId: 'gdrive',
        displayName: profile.displayName,
        totalBytes: profile.totalBytes,
        usedBytes: profile.usedBytes,
        addedAtUtc: new Date().toISOString(),
        isStandalone: true,
      });
      setGdToken('');
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setMsgKind('ok');
      setMsg(`Connected ${profile.displayName}!`);
      scheduleClose();
    } catch (err) {
      playSfx('error');
      setMsgKind('err');
      setMsg(err instanceof Error ? err.message : 'Token verification failed.');
    } finally {
      setBusy(false);
    }
  };

  const handleConnectTeraBox = async () => {
    if (busy) return;
    const cookie = formatTeraBoxCookieHeader(tbCookie);
    if (!cookie) {
      setMsgKind('err');
      setMsg('Paste your TeraBox ndus cookie first.');
      return;
    }
    setBusy(true);
    setMsgKind('info');
    setMsg('Verifying session with TeraBox...');
    try {
      const profile = await verifyTeraBoxSession(cookie, tbJsToken.trim(), TERABOX_DEFAULT_BASE_URL);
      const id = `tb_${Date.now().toString(36)}`;
      const secret: StandaloneTeraBoxSecret = {
        kind: 'terabox',
        cookie,
        ...(tbJsToken.trim() ? { jsToken: tbJsToken.trim() } : {}),
        baseUrl: profile.resolvedBaseUrl || TERABOX_DEFAULT_BASE_URL,
      };
      await saveStandaloneCredential(id, JSON.stringify(secret));
      onConnected({
        id,
        providerId: 'terabox',
        displayName: profile.displayName,
        totalBytes: profile.totalBytes,
        usedBytes: profile.usedBytes,
        addedAtUtc: new Date().toISOString(),
        isStandalone: true,
      });
      setTbCookie('');
      setTbJsToken('');
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setMsgKind('ok');
      setMsg(`Connected TeraBox: ${profile.displayName}!`);
      scheduleClose();
    } catch (err) {
      playSfx('error');
      setMsgKind('err');
      setMsg(err instanceof Error ? err.message : 'TeraBox verification failed.');
    } finally {
      setBusy(false);
    }
  };

  const handleConnectVps = async () => {
    if (busy) return;
    const host = vpsHost.trim();
    const user = vpsUser.trim();
    const portNum = parseInt(vpsPort.trim() || '22', 10);
    if (!host || !user) {
      setMsgKind('err');
      setMsg('Enter VPS host/IP and SSH username.');
      return;
    }
    if (!Number.isFinite(portNum) || portNum < 1 || portNum > 65535) {
      setMsgKind('err');
      setMsg('Enter a valid SSH port (1-65535).');
      return;
    }
    if (!vpsKeyOrPass.trim()) {
      setMsgKind('err');
      setMsg('Paste your SSH private key or password (stored encrypted in Android Keystore).');
      return;
    }
    setBusy(true);
    try {
      const id = `vps_${Date.now().toString(36)}`;
      await saveStandaloneCredential(
        id,
        JSON.stringify({
          kind: 'vps',
          host,
          port: portNum,
          username: user,
          secret: vpsKeyOrPass.trim(),
        })
      );
      onConnected({
        id,
        providerId: 'vps',
        displayName: vpsLabel.trim() || `${user}@${host}`,
        totalBytes: 0,
        usedBytes: 0,
        addedAtUtc: new Date().toISOString(),
        isStandalone: true,
      });
      setVpsKeyOrPass('');
      setVpsHost('');
      setVpsLabel('');
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      setMsgKind('ok');
      setMsg(`Saved VPS profile ${user}@${host}:${portNum} in Keystore!`);
      scheduleClose();
    } catch (err) {
      playSfx('error');
      setMsgKind('err');
      setMsg(err instanceof Error ? err.message : 'Could not save VPS profile.');
    } finally {
      setBusy(false);
    }
  };

  const msgColor = msgKind === 'err' ? c.destructive : msgKind === 'ok' ? c.success : c.mutedForeground;

  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onClose}>
      <View style={styles.backdrop}>
        <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.sheet}>
          <View style={styles.header}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.title, { color: c.foreground }]}>Add Cloud Storage</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                Connect directly with no PC needed. Verified live &amp; stored in Android Keystore.
              </Text>
            </View>
            <Pressable onPress={onClose} style={styles.closeTap}>
              <Text style={{ color: c.mutedForeground, fontWeight: '600' }}>Close</Text>
            </Pressable>
          </View>

          <View style={[styles.tabs, { backgroundColor: c.muted, borderColor: c.border }]}>
            {([
              { id: 'gdrive', label: 'Google', color: '#10B981' },
              { id: 'terabox', label: 'TeraBox', color: '#3B82F6' },
              { id: 'vps', label: 'VPS SSH', color: '#F59E0B' },
            ] as const).map((t) => {
              const active = tab === t.id;
              return (
                <Pressable
                  key={t.id}
                  onPress={() => {
                    playSfx('tap');
                    setTab(t.id);
                    setMsg('');
                  }}
                  style={[styles.tabBtn, active && { backgroundColor: c.card }]}
                >
                  <View style={[styles.dot, { backgroundColor: t.color }]} />
                  <Text style={{ color: active ? c.foreground : c.mutedForeground, fontWeight: '600', fontSize: 13 }}>
                    {t.label}
                  </Text>
                </Pressable>
              );
            })}
          </View>

          <ScrollView keyboardShouldPersistTaps="handled" style={{ maxHeight: 380 }}>
            {tab === 'vps' ? (
              <View style={styles.body}>
                <Text style={[styles.hint, { color: c.mutedForeground }]}>
                  Save your Linux VPS SSH/SFTP profile securely in Android Keystore. For live browsing right now, mount your VPS on Desktop/Linux and access it via PC Bridge.
                </Text>
                <TextInput
                  value={vpsLabel}
                  onChangeText={setVpsLabel}
                  placeholder="Label (e.g. Main VPS)"
                  placeholderTextColor={c.subtleForeground}
                  style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                />
                <View style={{ flexDirection: 'row', gap: 8 }}>
                  <TextInput
                    value={vpsHost}
                    onChangeText={setVpsHost}
                    placeholder="Host / IP (e.g. 130.210.x.x)"
                    placeholderTextColor={c.subtleForeground}
                    autoCapitalize="none"
                    autoCorrect={false}
                    style={[styles.input, { flex: 1, color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                  />
                  <TextInput
                    value={vpsPort}
                    onChangeText={setVpsPort}
                    placeholder="22"
                    keyboardType="number-pad"
                    placeholderTextColor={c.subtleForeground}
                    style={[styles.input, { width: 72, color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                  />
                </View>
                <TextInput
                  value={vpsUser}
                  onChangeText={setVpsUser}
                  placeholder="Username (e.g. ubuntu)"
                  placeholderTextColor={c.subtleForeground}
                  autoCapitalize="none"
                  autoCorrect={false}
                  style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                />
                <TextInput
                  value={vpsKeyOrPass}
                  onChangeText={setVpsKeyOrPass}
                  placeholder="SSH Private Key or Password (encrypted)"
                  placeholderTextColor={c.subtleForeground}
                  autoCapitalize="none"
                  autoCorrect={false}
                  secureTextEntry
                  multiline
                  style={[styles.input, { minHeight: 74, color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                />
                <Pressable
                  disabled={busy}
                  onPress={handleConnectVps}
                  style={[styles.cta, { backgroundColor: '#F59E0B' }]}
                >
                  {busy ? (
                    <ActivityIndicator color="#111827" />
                  ) : (
                    <Text style={[styles.ctaText, { color: '#111827' }]}>Save VPS Profile</Text>
                  )}
                </Pressable>
              </View>
            ) : tab === 'gdrive' ? (
              <View style={styles.body}>
                <View style={styles.modeRow}>
                  {([
                    { id: 'oauth', label: 'OAuth 2.0 PKCE' },
                    { id: 'token', label: 'Access Token' },
                  ] as const).map((m) => (
                    <Pressable
                      key={m.id}
                      onPress={() => {
                        playSfx('tap');
                        setGdMode(m.id);
                        setMsg('');
                      }}
                      style={[
                        styles.modeChip,
                        {
                          backgroundColor: gdMode === m.id ? '#10B981' : c.secondary,
                          borderColor: c.border,
                        },
                      ]}
                    >
                      <Text style={{ color: gdMode === m.id ? '#FFFFFF' : c.foreground, fontSize: 12, fontWeight: '600' }}>
                        {m.label}
                      </Text>
                    </Pressable>
                  ))}
                </View>

                {gdMode === 'oauth' ? (
                  <>
                    <Text style={[styles.hint, { color: c.mutedForeground }]}>
                      Sign in securely in your system browser using your Google Cloud OAuth Client ID (read-only Drive scope).
                    </Text>
                    <TextInput
                      value={gdClientId}
                      onChangeText={setGdClientId}
                      placeholder="123456...apps.googleusercontent.com"
                      placeholderTextColor={c.subtleForeground}
                      autoCapitalize="none"
                      autoCorrect={false}
                      style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                    />
                    <Pressable
                      onPress={() => {
                        Clipboard.setStringAsync(GOOGLE_OAUTH_REDIRECT_URI).catch(() => {});
                        setMsgKind('info');
                        setMsg(`Copied redirect URI: ${GOOGLE_OAUTH_REDIRECT_URI}`);
                      }}
                      style={[styles.copyRow, { backgroundColor: c.secondary, borderColor: c.border }]}
                    >
                      <Text numberOfLines={1} style={{ color: c.mutedForeground, fontSize: 11.5, flex: 1 }}>
                        Redirect: {GOOGLE_OAUTH_REDIRECT_URI}
                      </Text>
                      <Text style={{ color: c.foreground, fontSize: 11.5, fontWeight: '600' }}>Copy</Text>
                    </Pressable>
                    <Pressable
                      disabled={busy}
                      onPress={handleStartGoogleOAuth}
                      style={[styles.cta, { backgroundColor: '#10B981' }]}
                    >
                      {busy ? (
                        <ActivityIndicator color="#FFFFFF" />
                      ) : (
                        <Text style={styles.ctaText}>Sign in with Google</Text>
                      )}
                    </Pressable>
                  </>
                ) : (
                  <>
                    <Text style={[styles.hint, { color: c.mutedForeground }]}>
                      Paste a Google Drive OAuth access token. It is verified live against Drive v3 before saving.
                    </Text>
                    <TextInput
                      value={gdToken}
                      onChangeText={setGdToken}
                      placeholder="ya29...."
                      placeholderTextColor={c.subtleForeground}
                      autoCapitalize="none"
                      autoCorrect={false}
                      secureTextEntry
                      style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                    />
                    <Pressable
                      disabled={busy}
                      onPress={handleVerifyGoogleToken}
                      style={[styles.cta, { backgroundColor: '#10B981' }]}
                    >
                      {busy ? (
                        <ActivityIndicator color="#FFFFFF" />
                      ) : (
                        <Text style={styles.ctaText}>Verify &amp; Connect</Text>
                      )}
                    </Pressable>
                  </>
                )}
              </View>
            ) : (
              <View style={styles.body}>
                <Text style={[styles.hint, { color: c.mutedForeground }]}>
                  Sign in on terabox.com in your browser, then paste your ndus cookie (or full Cookie header). We verify it live and auto-detect your regional host.
                </Text>
                <Pressable
                  onPress={() => Linking.openURL('https://www.terabox.com/').catch(() => {})}
                  style={[styles.copyRow, { backgroundColor: c.secondary, borderColor: c.border }]}
                >
                  <Text style={{ color: c.foreground, fontSize: 12.5, fontWeight: '600', flex: 1 }}>
                    Open terabox.com to sign in
                  </Text>
                  <Text style={{ color: '#3B82F6', fontSize: 12, fontWeight: '700' }}>Open ›</Text>
                </Pressable>
                <TextInput
                  value={tbCookie}
                  onChangeText={setTbCookie}
                  placeholder="ndus=... (or full Cookie header)"
                  placeholderTextColor={c.subtleForeground}
                  autoCapitalize="none"
                  autoCorrect={false}
                  secureTextEntry
                  style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                />
                <TextInput
                  value={tbJsToken}
                  onChangeText={setTbJsToken}
                  placeholder="Optional jsToken (if required by your region)"
                  placeholderTextColor={c.subtleForeground}
                  autoCapitalize="none"
                  autoCorrect={false}
                  style={[styles.input, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
                />
                <Pressable
                  disabled={busy}
                  onPress={handleConnectTeraBox}
                  style={[styles.cta, { backgroundColor: '#3B82F6' }]}
                >
                  {busy ? (
                    <ActivityIndicator color="#FFFFFF" />
                  ) : (
                    <Text style={styles.ctaText}>Verify &amp; Connect TeraBox</Text>
                  )}
                </Pressable>
              </View>
            )}

            {msg ? (
              <View style={[styles.msgBox, { borderColor: msgColor, backgroundColor: c.card }]}>
                <Text style={{ color: msgColor, fontSize: 12.5, lineHeight: 18 }}>{msg}</Text>
              </View>
            ) : null}
          </ScrollView>
        </LiquidGlassSurface>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.62)', justifyContent: 'center', padding: 16 },
  sheet: { padding: 18, gap: 12 },
  header: { flexDirection: 'row', alignItems: 'flex-start', gap: 10 },
  title: { fontSize: 18, fontWeight: '700' },
  sub: { fontSize: 12, lineHeight: 17, marginTop: 2 },
  closeTap: { minHeight: 36, paddingHorizontal: 8, justifyContent: 'center' },
  tabs: { flexDirection: 'row', borderWidth: 1, borderRadius: 14, padding: 3, gap: 4 },
  tabBtn: {
    flex: 1,
    minHeight: 38,
    borderRadius: 11,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
  },
  dot: { width: 8, height: 8, borderRadius: 4 },
  body: { gap: 10, paddingBottom: 4 },
  modeRow: { flexDirection: 'row', gap: 8 },
  modeChip: { flex: 1, minHeight: 34, borderRadius: 10, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  hint: { fontSize: 12, lineHeight: 17 },
  input: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  copyRow: {
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
    borderRadius: 10,
    paddingHorizontal: 12,
    paddingVertical: 9,
    gap: 8,
  },
  cta: { minHeight: 44, borderRadius: 13, alignItems: 'center', justifyContent: 'center', marginTop: 2 },
  ctaText: { color: '#FFFFFF', fontSize: 14, fontWeight: '700' },
  msgBox: { borderWidth: 1, borderRadius: 12, padding: 10, marginTop: 10 },
});
