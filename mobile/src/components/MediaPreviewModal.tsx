import React, { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  Modal,
  Platform,
  Pressable,
  requireNativeComponent,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
  ViewStyle,
} from 'react-native';
import { Image } from 'expo-image';
import * as FileSystem from 'expo-file-system/legacy';
import { useAudioPlayer, useAudioPlayerStatus } from 'expo-audio';
import { Gesture, GestureDetector } from 'react-native-gesture-handler';
import Animated, { useAnimatedStyle, useSharedValue, withSpring } from 'react-native-reanimated';
import { LiquidGlassSurface } from './LiquidGlassSurface';
import { useAppTheme } from '../theme/ThemeContext';
import { guessMimeType, openLocalFileNative } from '../lib/cacheManager';
import { playSfx } from '../lib/sfx';

const TEXT_EXT_RE = /\.(md|markdown|txt|json|csv|tsv|py|js|mjs|cjs|ts|tsx|jsx|ps1|psm1|sh|bash|zsh|yml|yaml|toml|ini|conf|cfg|env|log|xml|html|htm|css|scss|sql|java|kt|go|rs|c|cpp|h|hpp|cs|rb|php|gitignore|dockerfile)$/i;

export function isEditableTextFile(fileName: string): boolean {
  return TEXT_EXT_RE.test(String(fileName || '').trim());
}

export interface PreviewTarget {
  name: string;
  uri: string;
  headers?: Record<string, string>;
  subtitle?: string;
  sizeLabel?: string;
  canDelete?: boolean;
  canSaveBack?: boolean;
}

interface MediaPreviewModalProps {
  target: PreviewTarget | null;
  onClose: () => void;
  onDelete?: () => void;
  onStatus?: (msg: string) => void;
  onDownloadInstead?: () => void;
  onSaveText?: (uri: string, content: string, fileName: string) => Promise<void> | void;
}

interface NativeVideoProps {
  style?: ViewStyle;
  sourceUri: string;
  headers?: Record<string, string>;
}

const NativeVideoView =
  Platform.OS === 'android'
    ? requireNativeComponent<NativeVideoProps>('NsNativeVideoView')
    : null;

function TextCodeViewer({
  uri,
  name,
  canSaveBack,
  onSaveText,
  onStatus,
}: {
  uri: string;
  name: string;
  canSaveBack?: boolean;
  onSaveText?: (uri: string, content: string, fileName: string) => Promise<void> | void;
  onStatus?: (msg: string) => void;
}) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const [content, setContent] = useState('');
  const [draft, setDraft] = useState('');
  const [loading, setLoading] = useState(true);
  const [editing, setEditing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [loadErr, setLoadErr] = useState('');
  const [truncated, setTruncated] = useState(false);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setLoadErr('');
    setEditing(false);
    setTruncated(false);
    FileSystem.readAsStringAsync(uri, { encoding: FileSystem.EncodingType.UTF8 })
      .then((text) => {
        if (!active) return;
        const maxLen = 250_000;
        if (text.length > maxLen) {
          setContent(text.slice(0, maxLen));
          setDraft(text.slice(0, maxLen));
          setTruncated(true);
        } else {
          setContent(text);
          setDraft(text);
        }
      })
      .catch((err) => {
        if (!active) return;
        setLoadErr(err instanceof Error ? err.message : 'Could not read file text.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [uri]);

  const handleSave = async () => {
    if (saving || truncated) return;
    setSaving(true);
    try {
      await FileSystem.writeAsStringAsync(uri, draft, { encoding: FileSystem.EncodingType.UTF8 });
      setContent(draft);
      if (onSaveText) {
        await onSaveText(uri, draft, name);
      }
      setEditing(false);
      playSfx('success');
      onStatus?.(canSaveBack ? `Saved ${name} & queued upload back to cloud.` : `Saved ${name} locally.`);
    } catch (err) {
      playSfx('error');
      onStatus?.(err instanceof Error ? err.message : 'Failed to save file.');
    } finally {
      setSaving(false);
    }
  };

  if (loading) {
    return (
      <View style={[styles.textBox, { backgroundColor: c.secondary, borderColor: c.border, alignItems: 'center', justifyContent: 'center' }]}>
        <ActivityIndicator color={c.primary} />
        <Text style={{ color: c.mutedForeground, fontSize: 12, marginTop: 8 }}>Opening {name}...</Text>
      </View>
    );
  }
  if (loadErr) {
    return (
      <View style={[styles.docBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
        <Text style={{ color: c.destructive, fontSize: 12.5 }}>{loadErr}</Text>
      </View>
    );
  }

  return (
    <View style={styles.textWrap}>
      <View style={styles.textToolbar}>
        <Text style={{ color: c.mutedForeground, fontSize: 11.5 }}>
          {content.length.toLocaleString()} chars{truncated ? ' (preview truncated)' : ''}
        </Text>
        <View style={{ flexDirection: 'row', gap: 6 }}>
          {!truncated ? (
            <Pressable
              onPress={() => {
                playSfx('tap');
                if (editing) {
                  setDraft(content);
                  setEditing(false);
                } else {
                  setEditing(true);
                }
              }}
              style={[styles.miniPill, { backgroundColor: editing ? c.secondary : '#2563EB' }]}
            >
              <Text style={{ color: editing ? c.foreground : '#FFFFFF', fontSize: 11.5, fontWeight: '700' }}>
                {editing ? 'Cancel Edit' : 'Edit'}
              </Text>
            </Pressable>
          ) : null}
          {editing ? (
            <Pressable
              disabled={saving}
              onPress={handleSave}
              style={[styles.miniPill, { backgroundColor: '#10B981', opacity: saving ? 0.6 : 1 }]}
            >
              <Text style={{ color: '#FFFFFF', fontSize: 11.5, fontWeight: '700' }}>
                {saving ? 'Saving...' : 'Save'}
              </Text>
            </Pressable>
          ) : null}
        </View>
      </View>
      {editing ? (
        <TextInput
          value={draft}
          onChangeText={setDraft}
          multiline
          textAlignVertical="top"
          autoCapitalize="none"
          autoCorrect={false}
          style={[
            styles.textEditor,
            { backgroundColor: c.input, color: c.foreground, borderColor: c.border },
          ]}
        />
      ) : (
        <ScrollView style={[styles.textBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text selectable style={[styles.textBody, { color: c.foreground }]}>
            {content || '(empty file)'}
          </Text>
        </ScrollView>
      )}
    </View>
  );
}

function ZoomableImage({ uri }: { uri: string }) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const scale = useSharedValue(1);
  const savedScale = useSharedValue(1);
  const tx = useSharedValue(0);
  const ty = useSharedValue(0);
  const savedTx = useSharedValue(0);
  const savedTy = useSharedValue(0);

  const pinch = Gesture.Pinch()
    .onUpdate((e) => {
      const next = Math.max(1, Math.min(4.5, savedScale.value * e.scale));
      scale.value = next;
    })
    .onEnd(() => {
      savedScale.value = scale.value;
      if (scale.value <= 1.04) {
        scale.value = withSpring(1);
        savedScale.value = 1;
        tx.value = withSpring(0);
        ty.value = withSpring(0);
        savedTx.value = 0;
        savedTy.value = 0;
      }
    });

  const pan = Gesture.Pan()
    .minPointers(1)
    .onUpdate((e) => {
      if (scale.value > 1.05) {
        tx.value = savedTx.value + e.translationX;
        ty.value = savedTy.value + e.translationY;
      }
    })
    .onEnd(() => {
      savedTx.value = tx.value;
      savedTy.value = ty.value;
    });

  const doubleTap = Gesture.Tap()
    .numberOfTaps(2)
    .onEnd(() => {
      if (scale.value > 1.1) {
        scale.value = withSpring(1);
        savedScale.value = 1;
        tx.value = withSpring(0);
        ty.value = withSpring(0);
        savedTx.value = 0;
        savedTy.value = 0;
      } else {
        scale.value = withSpring(2.5);
        savedScale.value = 2.5;
      }
    });

  const composed = Gesture.Simultaneous(doubleTap, Gesture.Simultaneous(pinch, pan));

  const animStyle = useAnimatedStyle(() => ({
    transform: [{ translateX: tx.value }, { translateY: ty.value }, { scale: scale.value }],
  }));

  return (
    <View style={[styles.zoomWrap, { backgroundColor: c.muted }]}>
      <GestureDetector gesture={composed}>
        <Animated.View style={[styles.zoomInner, animStyle]}>
          <Image source={{ uri }} style={styles.previewImg} contentFit="contain" />
        </Animated.View>
      </GestureDetector>
      <Text style={styles.zoomHint}>Pinch or double-tap to zoom</Text>
    </View>
  );
}

function AudioInlinePlayer({ uri, headers, name }: { uri: string; headers?: Record<string, string>; name: string }) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const player = useAudioPlayer(headers ? { uri, headers } : { uri });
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
        <View style={[styles.progressFill, { width: `${Math.round(pct * 100)}%`, backgroundColor: '#2563EB' }]} />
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
          style={[styles.playPill, { backgroundColor: '#2563EB' }]}
        >
          <Text style={{ color: '#FFFFFF', fontSize: 12.5, fontWeight: '700' }}>
            {status.playing ? 'Pause' : 'Play Audio'}
          </Text>
        </Pressable>
      </View>
    </View>
  );
}

export function MediaPreviewModal({
  target,
  onClose,
  onDelete,
  onStatus,
  onDownloadInstead,
  onSaveText,
}: MediaPreviewModalProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  if (!target) return null;

  const mime = guessMimeType(target.name);
  const isImage = mime.startsWith('image/');
  const isAudio = mime.startsWith('audio/');
  const isVideo = mime.startsWith('video/');
  const isRemote = /^https?:\/\//i.test(target.uri);
  const isText = !isRemote && isEditableTextFile(target.name);
  const ext = (target.name.split('.').pop() || 'FILE').toUpperCase();
  const isPdf = ext === 'PDF';
  const isArchive = ['ZIP', 'RAR', '7Z', 'TAR', 'GZ'].includes(ext);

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
          <View style={styles.hdrRow}>
            <Text numberOfLines={2} style={[styles.title, { color: c.foreground, flex: 1 }]}>
              {target.name}
            </Text>
            <Pressable
              onPress={onClose}
              hitSlop={10}
              style={[styles.closeX, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '700', fontSize: 13 }}>X</Text>
            </Pressable>
          </View>

          {isImage ? <ZoomableImage uri={target.uri} /> : null}

          {isVideo ? (
            NativeVideoView ? (
              <View style={styles.videoWrap}>
                <NativeVideoView
                  style={styles.videoPlayer}
                  sourceUri={target.uri}
                  headers={target.headers}
                />
              </View>
            ) : (
              <View style={[styles.docBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
                <Text style={{ color: c.foreground, fontSize: 13.5, fontWeight: '600' }}>VIDEO</Text>
                <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
                  Tap External to play in your preferred video app.
                </Text>
              </View>
            )
          ) : null}

          {isAudio ? <AudioInlinePlayer uri={target.uri} headers={target.headers} name={target.name} /> : null}

          {isText ? (
            <TextCodeViewer
              uri={target.uri}
              name={target.name}
              canSaveBack={target.canSaveBack}
              onSaveText={onSaveText}
              onStatus={onStatus}
            />
          ) : null}

          {!isImage && !isAudio && !isVideo && !isText ? (
            <View style={[styles.docBox, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={{ color: isPdf ? '#EF4444' : isArchive ? '#F59E0B' : '#2563EB', fontSize: 22, fontWeight: '800' }}>
                {ext}
              </Text>
              <Text style={{ color: c.mutedForeground, fontSize: 12.5, textAlign: 'center' }}>
                {isPdf
                  ? 'Tap Open PDF to view in your PDF reader.'
                  : isArchive
                    ? 'Tap Open Archive to extract or browse files.'
                    : 'Tap Open File to view or edit in your preferred app.'}
              </Text>
            </View>
          ) : null}

          {target.subtitle || target.sizeLabel ? (
            <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
              {[target.subtitle, target.sizeLabel].filter(Boolean).join(' · ')}
            </Text>
          ) : null}

          <View style={styles.actions}>
            {isRemote && onDownloadInstead ? (
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  onDownloadInstead();
                }}
                style={[styles.btn, { backgroundColor: '#2563EB' }]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 12.5 }}>Save Offline</Text>
              </Pressable>
            ) : (
              <Pressable
                onPress={handleOpenNative}
                style={[
                  styles.btn,
                  { backgroundColor: '#10B981' },
                ]}
              >
                <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 12.5 }}>
                  {isVideo || isAudio ? 'External App' : isPdf ? 'Open PDF' : isArchive ? 'Open Archive' : isImage ? 'Gallery / Share' : 'Open App'}
                </Text>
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
                <Text style={{ color: c.destructive, fontWeight: '700', fontSize: 12.5 }}>Delete</Text>
              </Pressable>
            ) : null}

            <Pressable onPress={onClose} style={[styles.btn, { backgroundColor: '#374151' }]}>
              <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 12.5 }}>Close</Text>
            </Pressable>
          </View>
        </LiquidGlassSurface>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.8)', justifyContent: 'center', padding: 14 },
  sheet: { padding: 16, gap: 10 },
  hdrRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  title: { fontSize: 15.5, fontWeight: '700' },
  closeX: { width: 32, height: 32, borderRadius: 16, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  zoomWrap: { width: '100%', height: 340, borderRadius: 14, overflow: 'hidden', justifyContent: 'center' },
  zoomInner: { width: '100%', height: '100%' },
  previewImg: { width: '100%', height: '100%' },
  zoomHint: {
    position: 'absolute',
    bottom: 8,
    alignSelf: 'center',
    fontSize: 10.5,
    color: 'rgba(255,255,255,0.8)',
    backgroundColor: 'rgba(0,0,0,0.45)',
    paddingHorizontal: 10,
    paddingVertical: 3,
    borderRadius: 999,
    overflow: 'hidden',
  },
  videoWrap: { width: '100%', height: 260, borderRadius: 14, overflow: 'hidden', backgroundColor: '#000000' },
  videoPlayer: { width: '100%', height: '100%' },
  audioBox: { borderWidth: 1, borderRadius: 16, padding: 14, gap: 10 },
  progressTrack: { height: 6, borderRadius: 3, overflow: 'hidden' },
  progressFill: { height: 6, borderRadius: 3 },
  audioRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  playPill: { paddingHorizontal: 14, paddingVertical: 8, borderRadius: 999 },
  textWrap: { gap: 8 },
  textToolbar: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  miniPill: { paddingHorizontal: 12, paddingVertical: 5, borderRadius: 8 },
  textBox: { maxHeight: 360, minHeight: 160, borderWidth: 1, borderRadius: 14, padding: 12 },
  textBody: { fontSize: 12.5, lineHeight: 19, fontFamily: Platform.OS === 'android' ? 'monospace' : 'Menlo' },
  textEditor: {
    height: 320,
    borderWidth: 1,
    borderRadius: 14,
    padding: 12,
    fontSize: 12.5,
    lineHeight: 19,
    fontFamily: Platform.OS === 'android' ? 'monospace' : 'Menlo',
  },
  docBox: { borderWidth: 1, borderRadius: 14, padding: 22, alignItems: 'center', gap: 6 },
  actions: { flexDirection: 'row', gap: 8, marginTop: 4 },
  btn: { flex: 1, minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 8 },
});
