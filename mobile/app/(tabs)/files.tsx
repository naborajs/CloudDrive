import React, { useMemo, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { FlashList } from '@shopify/flash-list';
import { LiquidGlassSurface } from '../../src/components/LiquidGlassSurface';
import { GlidingCaretInput } from '../../src/components/GlidingCaretInput';
import { useAppTheme } from '../../src/theme/ThemeContext';

interface FileRow {
  id: string;
  name: string;
  provider: string;
  sizeLabel: string;
  isDir: boolean;
}

const SAMPLE_FILES: FileRow[] = [
  { id: '1', name: 'Projects', provider: 'PC-BRIDGE', sizeLabel: 'Folder', isDir: true },
  { id: '2', name: 'Camera Roll', provider: 'GDRIVE', sizeLabel: 'Folder', isDir: true },
  { id: '3', name: '4K_Clips', provider: 'TERABOX', sizeLabel: 'Folder', isDir: true },
  { id: '4', name: 'Architecture_Notes.md', provider: 'GDRIVE', sizeLabel: '42 KB', isDir: false },
  { id: '5', name: 'VPS_Backup_Manifest.json', provider: 'VPS', sizeLabel: '18 KB', isDir: false },
  { id: '6', name: 'Encrypted_Vault.age', provider: 'PROTON', sizeLabel: '1.2 MB', isDir: false },
];

export default function FilesScreen() {
  const { theme } = useAppTheme();
  const insets = useSafeAreaInsets();
  const [query, setQuery] = useState('');
  const c = theme.colors;

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return SAMPLE_FILES;
    return SAMPLE_FILES.filter((f) => f.name.toLowerCase().includes(q) || f.provider.toLowerCase().includes(q));
  }, [query]);

  return (
    <View style={[styles.screen, { backgroundColor: c.canvas }]}>
      <View style={[styles.headerWrap, { paddingTop: Math.max(10, insets.top + 6) }]}>
        <LiquidGlassSurface theme={theme} borderRadius={22} contentStyle={styles.headerBody}>
          <Text style={[styles.title, { color: c.foreground }]}>Files</Text>
          <GlidingCaretInput
            theme={theme}
            value={query}
            onChangeText={setQuery}
            placeholder="Search across all clouds..."
            autoCapitalize="none"
            autoCorrect={false}
          />
        </LiquidGlassSurface>
      </View>

      {/* Recycled FlashList with ZERO blur on scrolling rows */}
      <FlashList
        data={filtered}
        keyExtractor={(item) => item.id}
        contentContainerStyle={{ paddingHorizontal: 14, paddingBottom: insets.bottom + 100 }}
        ItemSeparatorComponent={() => <View style={{ height: 8 }} />}
        renderItem={({ item }) => (
          <View
            style={[
              styles.row,
              {
                backgroundColor: c.card,
                borderColor: c.border,
                borderRadius: theme.radius.card,
              },
            ]}
          >
            <View style={[styles.glyph, { backgroundColor: c.muted, borderColor: c.border }]}>
              <Text style={[styles.glyphText, { color: c.mutedForeground }]}>{item.isDir ? 'DIR' : 'FILE'}</Text>
            </View>
            <View style={styles.meta}>
              <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                {item.name}
              </Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                {item.provider} · {item.sizeLabel}
              </Text>
            </View>
          </View>
        )}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1 },
  headerWrap: { paddingHorizontal: 14, paddingBottom: 10 },
  headerBody: { padding: 14, gap: 10 },
  title: { fontSize: 18, fontWeight: '600', letterSpacing: -0.3 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 12, borderWidth: 1, padding: 12 },
  glyph: { width: 40, height: 40, borderRadius: 10, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  glyphText: { fontSize: 10, fontWeight: '700' },
  meta: { flex: 1, minWidth: 0 },
  name: { fontSize: 14.5, fontWeight: '500' },
  sub: { fontSize: 12, marginTop: 2 },
});
