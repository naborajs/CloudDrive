import React, { useEffect } from 'react';
import { Modal, Pressable, StyleSheet, Text, View } from 'react-native';
import { Image } from 'expo-image';
import { useAudioPlayer, useAudioPlayerStatus } from 'expo-audio';
import { LiquidGlassSurface } from './LiquidGlassSurface';
import { useAppTheme } from '../theme/ThemeContext';
import { guessMimeType, openLocalFileNative } from '../lib/cacheManager';
import { playSfx } from '../lib/sfx';

export interface PreviewTarget {
  name: string;
  uri: string;
  subtitle?: string;
  sizeLabel?: string;
  canDelete?: boolean;
}

interface MediaPreviewModalProps {
  target: PreviewTarget | null;
  onClose: () => void;
  onDelete?: () => void;
  onStatus?: (msg: string) => void;
}

function AudioInlinePlayer({ uri, name }: { uri: string; name: string }) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const player = useAudioPlayer({ uri });
  const status = useAudioPlayerStatus(player);

  useEffect(() => {
    return () => {
      try {
        player.pause();
      } catch {
        // already released
      }
    };
  }, [player]);

  const dur = status.duration > 0 ? status.duration : 0;
  const pos = status.currentTime > 0 ? status.currentTime : 0;
  const pct = dur > 0 ? Math.max(0, Math.min(1, pos / dur)) : 0;
  const fmt = (sec: number) => {
    const t = Math.max(0, Math.floor(sec));
    return `${Math.floor(t / 60)}:${(t % 60).toString().padStart(2, '0')}`;
  };

  return (
    <View style={[styles.audioBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
      <Text numberOfLines={1} style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>
        {name}
      </Text>
      <View style={[styles.progressTrack, { backgroundColor: c.muted }]}>
        <View style={[styles.progressFill, { width: `${Math.round(pct * 100)}%`, backgroundColor: c.primary }]} />
      </View>
      <View style={styles.audioRow}>
        <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
          {fmt(pos)} / {dur > 0 ? fmt(dur) : '--:--'}
        </Text>
        <Pressable
          onPress={() => {
            playSfx('tap');
            if (status.playing) player.pause();
            else player.play();
          }}
          style={[styles.playPill, { backgroundColor: c.primary }]}
        >
          <Text style={{ color: c.primaryForeground, fontSize: 12.5, fontWeight: '700' }}>
            {status.playing ? 'Pause' : 'Play Audio'}
          </Text>
        </Pressable>
      </View>
    </View>
  );
}

export function MediaPreviewModal({ target, onClose, onDelete, onStatus }: MediaPreviewModalProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  if (!target) return null;

  const mime = guessMimeType(target.name);
  const isImage = mime.startsWith('image/');
  const isAudio = mime.startsWith('audio/');
  const isVideo = mime.startsWith('video/');

  const handleOpenNative = async () => {
    playSfx('tap');
    const res = await openLocalFileNative(target.uri, target.name);
    if (!res.ok) {
      playSfx('error');
      onStatus?.(res.error || 'Could not open file.');
    }
  };

  return (
    <Modal visible transparent animationType="fade" onRequestClose={onClose}>
      <View style={styles.backdrop}>
        <LiquidGlassSurface theme={theme} borderRadius={26} contentStyle={styles.sheet}>
          <Text numberOfLines={2} style={[styles.title, { color: c.foreground }]}>
            {target.name}
          </Text>
          {isImage || isVideo ? (
            <Image
              source={{ uri: target.uri }}
              style={[styles.previewImg, { backgroundColor: c.muted }]}
              contentFit="contain"
            />
          ) : null}
          {isAudio ? <AudioInlinePlayer uri={target.uri} name={target.name} /> : null}
          {!isImage && !isAudio && !isVideo ? (
            <View style={[styles.docBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>
                {mime.split('/').pop()?.toUpperCase() || 'FILE'}
              </Text>
              <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
                Tap Open File to view in your preferred app.
              </Text>
            </View>
          ) : null}
          {(target.subtitle || target.sizeLabel) ? (
            <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
              {[target.subtitle, target.sizeLabel].filter(Boolean).join(' · ')}
            </Text>
          ) : null}
          <View style={styles.actions}>
            {!isImage ? (
              <Pressable
                onPress={handleOpenNative}
                style={[styles.btn, { backgroundColor: '#10B981' }]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 13 }}>
                  {isVideo ? 'Play Video' : isAudio ? 'External Player' : 'Open File'}
                </Text>
              </Pressable>
            ) : (
              <Pressable
                onPress={handleOpenNative}
                style={[styles.btn, { backgroundColor: c.secondary, borderWidth: 1, borderColor: c.border }]}
              >
                <Text style={{ color: c.foreground, fontWeight: '600', fontSize: 13 }}>Open Full</Text>
              </Pressable>
            )}
            {target.canDelete && onDelete ? (
              <Pressable
                onPress={() => {
                  playSfx('lock');
                  onDelete();
                }}
                style={[styles.btn, { backgroundColor: 'transparent', borderWidth: 1, borderColor: c.destructive }]}
              >
                <Text style={{ color: c.destructive, fontWeight: '700', fontSize: 13 }}>Delete</Text>
              </Pressable>
            ) : null}
            <Pressable
              onPress={onClose}
              style={[styles.btn, { backgroundColor: c.primary }]}
            >
              <Text style={{ color: c.primaryForeground, fontWeight: '600', fontSize: 13 }}>Close</Text>
            </Pressable>
          </View>
        </LiquidGlassSurface>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.68)', justifyContent: 'center', padding: 16 },
  sheet: { padding: 18, gap: 12 },
  title: { fontSize: 16.5, fontWeight: '700' },
  previewImg: { width: '100%', height: 290, borderRadius: 14 },
  audioBox: { borderWidth: 1, borderRadius: 16, padding: 14, gap: 10 },
  progressTrack: { height: 6, borderRadius: 3, overflow: 'hidden' },
  progressFill: { height: 6, borderRadius: 3 },
  audioRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  playPill: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 999 },
  docBox: { borderWidth: 1, borderRadius: 14, padding: 18, alignItems: 'center', gap: 4 },
  actions: { flexDirection: 'row', gap: 8, marginTop: 4 },
  btn: { flex: 1, minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 8 },
});
