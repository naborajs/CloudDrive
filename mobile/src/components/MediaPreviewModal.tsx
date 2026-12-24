import React, { useEffect } from 'react';
import {
  Modal,
  Platform,
  Pressable,
  requireNativeComponent,
  StyleSheet,
  Text,
  View,
  ViewStyle,
} from 'react-native';
import { Image } from 'expo-image';
import { useAudioPlayer, useAudioPlayerStatus } from 'expo-audio';
import { Gesture, GestureDetector } from 'react-native-gesture-handler';
import Animated, { useAnimatedStyle, useSharedValue, withSpring } from 'react-native-reanimated';
import { LiquidGlassSurface } from './LiquidGlassSurface';
import { useAppTheme } from '../theme/ThemeContext';
import { guessMimeType, openLocalFileNative } from '../lib/cacheManager';
import { playSfx } from '../lib/sfx';

export interface PreviewTarget {
  name: string;
  uri: string;
  headers?: Record<string, string>;
  subtitle?: string;
  sizeLabel?: string;
  canDelete?: boolean;
}

interface MediaPreviewModalProps {
  target: PreviewTarget | null;
  onClose: () => void;
  onDelete?: () => void;
  onStatus?: (msg: string) => void;
  onDownloadInstead?: () => void;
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

export function MediaPreviewModal({ target, onClose, onDelete, onStatus, onDownloadInstead }: MediaPreviewModalProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  if (!target) return null;

  const mime = guessMimeType(target.name);
  const isImage = mime.startsWith('image/');
  const isAudio = mime.startsWith('audio/');
  const isVideo = mime.startsWith('video/');
  const isRemote = /^https?:\/\//i.test(target.uri);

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
                  Tap Play Video to open in your player.
                </Text>
              </View>
            )
          ) : null}

          {isAudio ? <AudioInlinePlayer uri={target.uri} headers={target.headers} name={target.name} /> : null}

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
                  isImage
                    ? { backgroundColor: c.secondary, borderWidth: 1, borderColor: c.border }
                    : { backgroundColor: '#10B981' },
                ]}
              >
                <Text style={{ color: isImage ? c.foreground : '#FFFFFF', fontWeight: '700', fontSize: 12.5 }}>
                  {isVideo ? 'External' : isAudio ? 'External' : isImage ? 'Open Full' : 'Open File'}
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

            <Pressable onPress={onClose} style={[styles.btn, { backgroundColor: c.primary }]}>
              <Text style={{ color: c.primaryForeground, fontWeight: '700', fontSize: 12.5 }}>Close</Text>
            </Pressable>
          </View>
        </LiquidGlassSurface>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.78)', justifyContent: 'center', padding: 14 },
  sheet: { padding: 16, gap: 10 },
  title: { fontSize: 15.5, fontWeight: '700' },
  zoomWrap: { width: '100%', height: 320, borderRadius: 14, overflow: 'hidden', justifyContent: 'center' },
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
  docBox: { borderWidth: 1, borderRadius: 14, padding: 18, alignItems: 'center', gap: 4 },
  actions: { flexDirection: 'row', gap: 8, marginTop: 4 },
  btn: { flex: 1, minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 8 },
});
