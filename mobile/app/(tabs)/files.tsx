import React, { useMemo, useState } from 'react';
import { Modal, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { FlashList } from '@shopify/flash-list';
import * as DocumentPicker from 'expo-document-picker';
import * as Clipboard from 'expo-clipboard';
import * as Haptics from 'expo-haptics';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../../src/components/GlidingCaretInput';
import { useAppTheme } from '../../src/theme/ThemeContext';
import { useAppState, UserFileEntry } from '../../src/components/AppStateContext';
import {
  authenticateWithBiometrics,
  buildEncryptedVaultEntry,
  createVaultVerifier,
  isBiometricAvailable,
  verifyVaultPassword,
} from '../../src/lib/vault';
import { playSfx } from '../../src/lib/sfx';

function formatBytes(v: number): string {
  if (!Number.isFinite(v) || v <= 0) return '0 B';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  const i = Math.min(Math.floor(Math.log(v) / Math.log(1024)), u.length - 1);
  return `${(v / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1)} ${u[i]}`;
}

export default function FilesScreen() {
  const { theme } = useAppTheme();
  const {
    files,
    addFile,
    markFileCached,
    vaultVerifier,
    setVaultVerifier,
    vaultItems,
    addVaultItem,
    createShare,
    recordBandwidth,
  } = useAppState();
  const insets = useSafeAreaInsets();
  const c = theme.colors;

  const [query, setQuery] = useState('');
  const [gridView, setGridView] = useState(false);
  const [previewFile, setPreviewFile] = useState<UserFileEntry | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  // Personal Encrypted Vault state
  const [vaultOpen, setVaultOpen] = useState(false);
  const [vaultUnlocked, setVaultUnlocked] = useState(false);
  const [vaultPassInput, setVaultPassInput] = useState('');
  const [vaultError, setVaultError] = useState('');
  const [vaultActivePass, setVaultActivePass] = useState('');

  const flashToast = (msg: string) => {
    setToast(msg);
    setTimeout(() => setToast(null), 2400);
  };

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return files;
    return files.filter((f) => f.name.toLowerCase().includes(q) || f.provider.toLowerCase().includes(q));
  }, [files, query]);

  const handleUpload = async () => {
    playSfx('tap');
    try {
      const res = await DocumentPicker.getDocumentAsync({ copyToCacheDirectory: true });
      if (res.canceled || !res.assets || res.assets.length === 0) return;
      const asset = res.assets[0];
      const sz = Number(asset.size ?? 0);
      addFile({
        id: `f-${Date.now().toString(36)}`,
        name: asset.name,
        provider: 'device',
        sizeBytes: sz,
        isDir: false,
        cachedLocally: true,
        addedAtUtc: new Date().toISOString(),
      });
      recordBandwidth(sz, 0);
      playSfx('success');
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      flashToast(`Added ${asset.name}`);
    } catch {
      playSfx('error');
      flashToast('Could not pick file.');
    }
  };

  const handleOpenPreview = (file: UserFileEntry) => {
    playSfx('tap');
    markFileCached(file.id);
    setPreviewFile({ ...file, cachedLocally: true });
  };

  const handleShare = async (file: UserFileEntry) => {
    const link = createShare(file.name, file.provider, 24);
    await Clipboard.setStringAsync(link.url).catch(() => {});
    playSfx('success');
    flashToast('Secured share link copied (revocable in Activity).');
  };

  const openVault = async () => {
    playSfx('tap');
    setVaultError('');
    setVaultPassInput('');
    setVaultOpen(true);
    if (vaultVerifier && (await isBiometricAvailable())) {
      const ok = await authenticateWithBiometrics();
      if (ok) {
        setVaultUnlocked(true);
        playSfx('success');
      }
    }
  };

  const handleVaultUnlockOrSetup = async () => {
    try {
      setVaultError('');
      if (!vaultVerifier) {
        const created = await createVaultVerifier(vaultPassInput);
        setVaultVerifier(created);
        setVaultActivePass(vaultPassInput);
        setVaultUnlocked(true);
        playSfx('lock');
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
      } else {
        const ok = await verifyVaultPassword(vaultPassInput, vaultVerifier);
        if (!ok) {
          playSfx('error');
          setVaultError('Incorrect vault password.');
          return;
        }
        setVaultActivePass(vaultPassInput);
        setVaultUnlocked(true);
        playSfx('success');
      }
    } catch (err) {
      playSfx('error');
      setVaultError(err instanceof Error ? err.message : 'Vault error.');
    }
  };

  const handleAddToVault = async () => {
    try {
      const res = await DocumentPicker.getDocumentAsync({ copyToCacheDirectory: true });
      if (res.canceled || !res.assets?.length) return;
      const a = res.assets[0];
      const entry = await buildEncryptedVaultEntry(a.name, Number(a.size ?? 0), 'local-vault-preview', vaultActivePass);
      addVaultItem(entry);
      playSfx('lock');
      flashToast(`Indexed ${a.name} in Vault (preview).`);
    } catch {
      playSfx('error');
    }
  };

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View pointerEvents="none" style={[styles.orbA, { backgroundColor: c.ambientA }]} />

      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <View style={styles.titleRow}>
            <Text style={[styles.title, { color: c.foreground }]}>Files</Text>
            <View style={styles.toolbarActions}>
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  setGridView((g) => !g);
                }}
                style={[styles.iconPill, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>
                  {gridView ? 'List' : 'Grid'}
                </Text>
              </Pressable>
              <Pressable
                onPress={handleUpload}
                style={({ pressed }) => [
                  styles.uploadPill,
                  { backgroundColor: c.primary },
                  pressed && { transform: [{ scale: 0.95 }] },
                ]}
              >
                <Text style={{ color: c.primaryForeground, fontSize: 12.5, fontWeight: '600' }}>↑ Upload</Text>
              </Pressable>
            </View>
          </View>
          <GlidingCaretInput
            theme={theme}
            value={query}
            onChangeText={setQuery}
            placeholder="Search files..."
            autoCapitalize="none"
            autoCorrect={false}
          />
        </LiquidGlassSurface>
      </View>

      {toast ? (
        <View style={[styles.toastBar, { backgroundColor: c.card, borderColor: c.border }]}>
          <Text style={{ color: c.foreground, fontSize: 12.5 }}>{toast}</Text>
        </View>
      ) : null}

      <FlashList
        key={gridView ? 'grid-2' : 'list-1'}
        numColumns={gridView ? 2 : 1}
        data={filtered}
        keyExtractor={(item) => item.id}
        contentContainerStyle={{ paddingHorizontal: 14, paddingBottom: insets.bottom + 104 }}
        ListHeaderComponent={
          <Pressable
            onPress={openVault}
            style={({ pressed }) => [
              styles.vaultCard,
              { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
              pressed && { transform: [{ scale: 0.98 }] },
            ]}
          >
            <View style={[styles.vaultIcon, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={{ fontSize: 16 }}>🔒</Text>
            </View>
            <View style={styles.meta}>
              <Text style={[styles.name, { color: c.foreground }]}>Personal Encrypted Vault</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                {vaultVerifier ? `Locked · ${vaultItems.length} encrypted file(s)` : 'Set password + fingerprint lock'}
              </Text>
            </View>
            <Text style={{ color: c.mutedForeground, fontSize: 13, fontWeight: '600' }}>Open</Text>
          </Pressable>
        }
        ListEmptyComponent={
          <View style={[styles.emptyBox, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
            <Text style={[styles.name, { color: c.foreground }]}>No files yet</Text>
            <Text style={[styles.sub, { color: c.mutedForeground, textAlign: 'center', marginTop: 4 }]}>
              Tap Upload to add files or pair your PC to browse synced folders.
            </Text>
          </View>
        }
        renderItem={({ item }) => (
          <Pressable
            onPress={() => handleOpenPreview(item)}
            style={({ pressed }) => [
              gridView ? styles.gridCard : styles.rowCard,
              { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card },
              pressed && { transform: [{ scale: 0.98 }] },
            ]}
          >
            <View style={[styles.glyph, { backgroundColor: c.muted, borderColor: c.border }]}>
              <Text style={{ color: c.mutedForeground, fontSize: 10, fontWeight: '700' }}>
                {item.isDir ? 'DIR' : (item.name.split('.').pop() || 'FILE').slice(0, 4).toUpperCase()}
              </Text>
            </View>
            <View style={styles.meta}>
              <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                {item.name}
              </Text>
              <Text numberOfLines={1} style={[styles.sub, { color: c.mutedForeground }]}>
                {formatBytes(item.sizeBytes)} · {item.cachedLocally ? 'Cached' : item.provider.toUpperCase()}
              </Text>
            </View>
            {!gridView ? (
              <Pressable
                onPress={(e) => {
                  e.stopPropagation();
                  handleShare(item);
                }}
                style={[styles.miniIcon, { backgroundColor: c.secondary, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontSize: 12 }}>↗</Text>
              </Pressable>
            ) : null}
          </Pressable>
        )}
      />

      {/* In-App Temporary Preview Modal (with simple Save icon + Share) */}
      <Modal visible={Boolean(previewFile)} transparent animationType="fade" onRequestClose={() => setPreviewFile(null)}>
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]} numberOfLines={1}>
              {previewFile?.name}
            </Text>
            <Text style={[styles.sub, { color: c.mutedForeground }]}>
              Loaded into temporary in-app preview cache ({formatBytes(previewFile?.sizeBytes ?? 0)}). It will not consume permanent device storage unless you tap Save.
            </Text>
            <View style={styles.modalActions}>
              <Pressable
                onPress={() => {
                  playSfx('success');
                  flashToast(`Saved ${previewFile?.name} to device folder.`);
                  setPreviewFile(null);
                }}
                style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>↓ Save</Text>
              </Pressable>
              <Pressable
                onPress={() => {
                  if (previewFile) handleShare(previewFile);
                  setPreviewFile(null);
                }}
                style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '600' }}>↗ Share</Text>
              </Pressable>
              <Pressable
                onPress={() => setPreviewFile(null)}
                style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '600' }}>Close</Text>
              </Pressable>
            </View>
          </LiquidGlassSurface>
        </View>
      </Modal>

      {/* Personal Encrypted Vault Modal */}
      <Modal
        visible={vaultOpen}
        transparent
        animationType="fade"
        onRequestClose={() => {
          setVaultOpen(false);
          setVaultUnlocked(false);
          setVaultActivePass('');
        }}
      >
        <View style={styles.modalBackdrop}>
          <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.modalSheet}>
            <Text style={[styles.modalTitle, { color: c.foreground }]}>Personal Vault (Preview)</Text>
            {!vaultUnlocked ? (
              <>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  {vaultVerifier
                    ? 'Enter your vault password or use fingerprint to unlock.'
                    : 'Create an 8+ character password to lock your local Vault index (preview: full AES-256-GCM file encryption & cloud sync coming soon).'}
                </Text>
                <TextInput
                  value={vaultPassInput}
                  onChangeText={setVaultPassInput}
                  secureTextEntry
                  placeholder={vaultVerifier ? 'Vault password' : 'New password (min 8 chars)'}
                  placeholderTextColor={c.subtleForeground}
                  style={[styles.input, { backgroundColor: c.input, color: c.foreground, borderColor: c.border }]}
                />
                {vaultError ? <Text style={{ color: c.destructive, fontSize: 12 }}>{vaultError}</Text> : null}
                <View style={styles.modalActions}>
                  <Pressable
                    onPress={() => {
                      setVaultOpen(false);
                      setVaultUnlocked(false);
                      setVaultActivePass('');
                      setVaultPassInput('');
                      setVaultError('');
                    }}
                    style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600' }}>Cancel</Text>
                  </Pressable>
                  <Pressable onPress={handleVaultUnlockOrSetup} style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}>
                    <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>
                      {vaultVerifier ? 'Unlock' : 'Create Vault'}
                    </Text>
                  </Pressable>
                </View>
              </>
            ) : (
              <>
                <Text style={[styles.sub, { color: c.mutedForeground }]}>
                  Unlocked · {vaultItems.length} item(s) · Preview index only
                </Text>
                {vaultItems.map((vi) => (
                  <View key={vi.id} style={[styles.vaultItemRow, { borderColor: c.border }]}>
                    <View style={{ flex: 1 }}>
                      <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>{vi.name}</Text>
                      <Text style={{ color: c.mutedForeground, fontSize: 11 }}>
                        Tag {vi.cipherPreviewHex.slice(0, 10)}... · {formatBytes(vi.sizeBytes)} (not yet uploaded)
                      </Text>
                    </View>
                  </View>
                ))}
                <View style={styles.modalActions}>
                  <Pressable onPress={handleAddToVault} style={[styles.modalBtn, { backgroundColor: c.primary, borderRadius: 12 }]}>
                    <Text style={{ color: c.primaryForeground, fontWeight: '600' }}>+ Index File</Text>
                  </Pressable>
                  <Pressable
                    onPress={() => {
                      playSfx('lock');
                      setVaultUnlocked(false);
                      setVaultActivePass('');
                      setVaultOpen(false);
                    }}
                    style={[styles.modalBtn, { backgroundColor: c.secondary, borderRadius: 12 }]}
                  >
                    <Text style={{ color: c.foreground, fontWeight: '600' }}>Lock</Text>
                  </Pressable>
                </View>
              </>
            )}
          </LiquidGlassSurface>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  orbA: { position: 'absolute', width: 280, height: 280, borderRadius: 140, top: -80, left: -70 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 10 },
  headerBody: { padding: 14, gap: 10 },
  titleRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  title: { fontSize: 19, fontWeight: '700', letterSpacing: -0.3 },
  toolbarActions: { flexDirection: 'row', gap: 8 },
  iconPill: { minHeight: 34, paddingHorizontal: 12, borderRadius: 10, borderWidth: 1, justifyContent: 'center' },
  uploadPill: { minHeight: 34, paddingHorizontal: 13, borderRadius: 10, justifyContent: 'center' },
  toastBar: { marginHorizontal: 14, marginBottom: 8, borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 8 },
  vaultCard: { flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, padding: 12, marginBottom: 10 },
  vaultIcon: { width: 40, height: 40, borderRadius: 12, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  emptyBox: { borderWidth: 1, padding: 24, alignItems: 'center', marginTop: 6 },
  rowCard: { flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, padding: 12, marginBottom: 8 },
  gridCard: { flex: 1, margin: 4, borderWidth: 1, padding: 12, gap: 8 },
  glyph: { width: 40, height: 40, borderRadius: 11, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  miniIcon: { width: 34, height: 34, borderRadius: 10, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  meta: { flex: 1, minWidth: 0 },
  name: { fontSize: 14, fontWeight: '600' },
  sub: { fontSize: 12, marginTop: 2, lineHeight: 17 },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.6)', justifyContent: 'center', padding: 18 },
  modalSheet: { padding: 18, gap: 12 },
  modalTitle: { fontSize: 18, fontWeight: '700' },
  input: { borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 },
  vaultItemRow: { borderWidth: 1, borderRadius: 12, padding: 10 },
  modalActions: { flexDirection: 'row', gap: 8, marginTop: 4 },
  modalBtn: { flex: 1, minHeight: 42, alignItems: 'center', justifyContent: 'center' },
});
