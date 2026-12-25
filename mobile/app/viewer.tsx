import React, { useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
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
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { Image } from 'expo-image';
import * as FileSystem from 'expo-file-system/legacy';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { useAudioPlayer, useAudioPlayerStatus } from 'expo-audio';
import { Gesture, GestureDetector } from 'react-native-gesture-handler';
import Animated, { useAnimatedStyle, useSharedValue, withSpring } from 'react-native-reanimated';
import { useAppTheme } from '../src/theme/ThemeContext';
import { guessMimeType, openLocalFileNative } from '../src/lib/cacheManager';
import { extractCsvChartSeries, parseCsv, serializeCsv } from '../src/lib/csvParser';
import { installLocalApk, isApkFileName, saveFileToDeviceFolder } from '../src/lib/saveToDevice';
import { useTransferQueue } from '../src/components/TransferQueueContext';
import { playSfx } from '../src/lib/sfx';

interface NativeVideoProps {
  style?: ViewStyle;
  sourceUri: string;
  headers?: Record<string, string>;
}

interface NativePdfProps {
  style?: ViewStyle;
  sourceUri: string;
  pageIndex: number;
}

const NativeVideoView =
  Platform.OS === 'android' ? requireNativeComponent<NativeVideoProps>('NsNativeVideoView') : null;
const NativePdfView =
  Platform.OS === 'android' ? requireNativeComponent<NativePdfProps>('NsNativePdfView') : null;

const TEXT_EXT_RE = /\.(md|markdown|txt|json|tsv|py|js|mjs|cjs|ts|tsx|jsx|ps1|psm1|sh|bash|zsh|yml|yaml|toml|ini|conf|cfg|env|log|xml|html|htm|css|scss|sql|java|kt|go|rs|c|cpp|h|hpp|cs|rb|php|gitignore|dockerfile)$/i;

function ZoomImage({ uri }: { uri: string }) {
  const scale = useSharedValue(1);
  const savedScale = useSharedValue(1);
  const tx = useSharedValue(0);
  const ty = useSharedValue(0);
  const savedTx = useSharedValue(0);
  const savedTy = useSharedValue(0);

  const pinch = Gesture.Pinch()
    .onUpdate((e) => {
      scale.value = Math.max(1, Math.min(5, savedScale.value * e.scale));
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
        scale.value = withSpring(2.6);
        savedScale.value = 2.6;
      }
    });

  const animStyle = useAnimatedStyle(() => ({
    transform: [{ translateX: tx.value }, { translateY: ty.value }, { scale: scale.value }],
  }));

  return (
    <View style={{ flex: 1, backgroundColor: '#000000', overflow: 'hidden' }}>
      <GestureDetector gesture={Gesture.Simultaneous(doubleTap, Gesture.Simultaneous(pinch, pan))}>
        <Animated.View style={[{ flex: 1 }, animStyle]}>
          <Image source={{ uri }} style={{ flex: 1 }} contentFit="contain" />
        </Animated.View>
      </GestureDetector>
    </View>
  );
}

function AudioPanel({ uri, name }: { uri: string; name: string }) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const player = useAudioPlayer({ uri });
  const status = useAudioPlayerStatus(player);
  const dur = status.duration > 0 ? status.duration : 0;
  const pos = status.currentTime > 0 ? status.currentTime : 0;
  const pct = dur > 0 ? Math.max(0, Math.min(1, pos / dur)) : 0;
  const fmt = (sec: number) => `${Math.floor(Math.max(0, Math.floor(sec)) / 60)}:${(Math.max(0, Math.floor(sec)) % 60).toString().padStart(2, '0')}`;

  useEffect(() => {
    return () => {
      try {
        player.pause();
      } catch {
        // released
      }
    };
  }, [player]);

  return (
    <View style={[styles.centerCard, { backgroundColor: c.card, borderColor: c.border }]}>
      <Text style={{ color: c.foreground, fontSize: 16, fontWeight: '700', textAlign: 'center' }}>{name}</Text>
      <View style={[styles.progressTrack, { backgroundColor: c.muted }]}>
        <View style={[styles.progressFill, { width: `${Math.round(pct * 100)}%`, backgroundColor: '#2563EB' }]} />
      </View>
      <Text style={{ color: c.mutedForeground, fontSize: 13 }}>{fmt(pos)} / {dur > 0 ? fmt(dur) : '--:--'}</Text>
      <Pressable
        onPress={() => {
          playSfx('tap');
          if (status.playing) player.pause();
          else player.play();
        }}
        style={[styles.primaryBtn, { backgroundColor: '#2563EB' }]}
      >
        <Text style={styles.btnWhiteText}>{status.playing ? 'Pause Audio' : 'Play Audio'}</Text>
      </Pressable>
    </View>
  );
}

export default function ViewerScreen() {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const { enqueuePcUpload } = useTransferQueue();

  const params = useLocalSearchParams<{
    uri?: string;
    name?: string;
    subtitle?: string;
    sizeLabel?: string;
    driveId?: string;
    deviceId?: string;
    deviceName?: string;
    endpoint?: string;
    remotePath?: string;
    startEdit?: string;
  }>();

  const uri = String(params.uri || '');
  const name = String(params.name || 'File');
  const isRemote = /^https?:\/\//i.test(uri);
  const ext = (name.split('.').pop() || '').toLowerCase();
  const mime = guessMimeType(name);
  const isPdf = ext === 'pdf';
  const isCsv = ext === 'csv';
  const isApk = isApkFileName(name);
  const isImage = mime.startsWith('image/');
  const isVideo = mime.startsWith('video/');
  const isAudio = mime.startsWith('audio/');
  const isText = !isRemote && !isCsv && TEXT_EXT_RE.test(name);
  const isArchive = ['zip', 'rar', '7z', 'tar', 'gz'].includes(ext);

  const [statusMsg, setStatusMsg] = useState('');
  const [loading, setLoading] = useState(false);

  // Text / Markdown / Code editor state
  const [textContent, setTextContent] = useState('');
  const [textDraft, setTextDraft] = useState('');
  const [textEditing, setTextEditing] = useState(params.startEdit === '1');
  const [searchQuery, setSearchQuery] = useState('');

  // CSV Spreadsheet + Chart state
  const [csvRows, setCsvRows] = useState<string[][]>([['Item', 'Value'], ['Sample', '10']]);
  const [csvTab, setCsvTab] = useState<'table' | 'chart'>('table');

  // PDF reader + notes annotation state
  const [pdfPage, setPdfPage] = useState(0);
  const [pdfNote, setPdfNote] = useState('');
  const [pdfShowNotes, setPdfShowNotes] = useState(false);
  const pdfNoteKey = `nscd_pdf_note_${name.replace(/[^A-Za-z0-9._-]/g, '_')}`;

  useEffect(() => {
    if (!uri) return;
    if (isText) {
      setLoading(true);
      FileSystem.readAsStringAsync(uri, { encoding: FileSystem.EncodingType.UTF8 })
        .then((t) => {
          const capped = t.slice(0, 350_000);
          setTextContent(capped);
          setTextDraft(capped);
        })
        .catch(() => setStatusMsg('Could not read file text.'))
        .finally(() => setLoading(false));
    } else if (isCsv) {
      setLoading(true);
      FileSystem.readAsStringAsync(uri, { encoding: FileSystem.EncodingType.UTF8 })
        .then((t) => setCsvRows(parseCsv(t)))
        .catch(() => setStatusMsg('Could not parse CSV file.'))
        .finally(() => setLoading(false));
    } else if (isPdf) {
      AsyncStorage.getItem(pdfNoteKey)
        .then((v) => {
          if (v) setPdfNote(v);
        })
        .catch(() => {});
    }
  }, [isCsv, isPdf, isText, pdfNoteKey, uri]);

  const chartSeries = useMemo(() => (isCsv ? extractCsvChartSeries(csvRows) : null), [csvRows, isCsv]);

  const maybeSyncBackToPc = async (localUri: string, byteLen: number) => {
    if (params.driveId && params.deviceId && params.endpoint && params.remotePath) {
      await enqueuePcUpload({
        fileName: name,
        sizeBytes: byteLen,
        localUri,
        deviceId: String(params.deviceId),
        deviceName: String(params.deviceName || 'PC'),
        endpoint: String(params.endpoint),
        driveId: String(params.driveId),
        remotePath: String(params.remotePath),
      });
      setStatusMsg(`Saved ${name} & syncing back to PC/Cloud!`);
    } else {
      setStatusMsg(`Saved ${name} locally.`);
    }
  };

  const handleSaveText = async () => {
    try {
      await FileSystem.writeAsStringAsync(uri, textDraft, { encoding: FileSystem.EncodingType.UTF8 });
      setTextContent(textDraft);
      setTextEditing(false);
      await maybeSyncBackToPc(uri, new TextEncoder().encode(textDraft).byteLength);
      playSfx('success');
    } catch (err) {
      playSfx('error');
      setStatusMsg(err instanceof Error ? err.message : 'Save failed.');
    }
  };

  const handleSaveCsv = async () => {
    try {
      const serialized = serializeCsv(csvRows);
      await FileSystem.writeAsStringAsync(uri, serialized, { encoding: FileSystem.EncodingType.UTF8 });
      await maybeSyncBackToPc(uri, new TextEncoder().encode(serialized).byteLength);
      playSfx('success');
    } catch (err) {
      playSfx('error');
      setStatusMsg(err instanceof Error ? err.message : 'Could not save CSV.');
    }
  };

  const handleSavePdfNote = async () => {
    try {
      await AsyncStorage.setItem(pdfNoteKey, pdfNote);
      playSfx('success');
      setStatusMsg(`Saved notes for ${name} (Page ${pdfPage + 1}).`);
    } catch {
      playSfx('error');
      setStatusMsg('Could not save PDF note.');
    }
  };

  const handleSaveToDevice = async () => {
    playSfx('tap');
    const res = await saveFileToDeviceFolder(uri, name);
    if (res.ok) {
      playSfx('success');
      setStatusMsg(`Saved ${name} to your device folder.`);
    } else if (res.error !== 'Folder selection cancelled.') {
      playSfx('error');
      setStatusMsg(res.error || 'Save failed.');
    }
  };

  const handleDeleteLocal = () => {
    Alert.alert('Delete cached file?', `Remove "${name}" from device cache?`, [
      { text: 'Cancel', style: 'cancel' },
      {
        text: 'Delete',
        style: 'destructive',
        onPress: async () => {
          await FileSystem.deleteAsync(uri, { idempotent: true }).catch(() => {});
          playSfx('lock');
          router.back();
        },
      },
    ]);
  };

  const matchCount = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q || !textContent) return 0;
    return textContent.toLowerCase().split(q).length - 1;
  }, [searchQuery, textContent]);

  return (
    <View style={[styles.root, { backgroundColor: c.canvas, paddingTop: insets.top + 6, paddingBottom: insets.bottom + 8 }]}>
      {/* Top Reader/Editor Bar */}
      <View style={[styles.header, { borderBottomColor: c.border }]}>
        <Pressable
          onPress={() => {
            playSfx('tap');
            router.back();
          }}
          style={[styles.hdrBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
        >
          <Text style={{ color: c.foreground, fontSize: 13, fontWeight: '700' }}>← Back</Text>
        </Pressable>
        <View style={{ flex: 1 }}>
          <Text numberOfLines={1} style={[styles.title, { color: c.foreground }]}>{name}</Text>
          {params.subtitle || params.sizeLabel ? (
            <Text numberOfLines={1} style={{ color: c.mutedForeground, fontSize: 11 }}>
              {[params.subtitle, params.sizeLabel].filter(Boolean).join(' · ')}
            </Text>
          ) : null}
        </View>
        {!isRemote ? (
          <Pressable
            onPress={handleSaveToDevice}
            style={[styles.hdrBtn, { backgroundColor: '#2563EB', borderColor: 'transparent' }]}
          >
            <Text style={{ color: '#FFFFFF', fontSize: 12, fontWeight: '700' }}>Save</Text>
          </Pressable>
        ) : null}
      </View>

      {statusMsg ? (
        <View style={[styles.banner, { backgroundColor: c.card, borderColor: '#10B981' }]}>
          <Text style={{ color: c.foreground, fontSize: 12 }}>{statusMsg}</Text>
        </View>
      ) : null}

      {loading ? (
        <View style={styles.center}>
          <ActivityIndicator color="#2563EB" size="large" />
          <Text style={{ color: c.mutedForeground, marginTop: 10 }}>Loading {name}...</Text>
        </View>
      ) : isImage ? (
        <ZoomImage uri={uri} />
      ) : isVideo ? (
        <View style={{ flex: 1, backgroundColor: '#000000' }}>
          {NativeVideoView ? (
            <NativeVideoView style={{ flex: 1 }} sourceUri={uri} />
          ) : (
            <View style={styles.center}>
              <Text style={{ color: '#FFFFFF' }}>Tap External App to play video.</Text>
            </View>
          )}
        </View>
      ) : isAudio ? (
        <View style={styles.center}><AudioPanel uri={uri} name={name} /></View>
      ) : isPdf ? (
        <View style={{ flex: 1 }}>
          <View style={[styles.subBar, { backgroundColor: c.card, borderColor: c.border }]}>
            <Pressable
              onPress={() => setPdfPage((p) => Math.max(0, p - 1))}
              style={[styles.chipBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '700', fontSize: 12 }}>← Prev</Text>
            </Pressable>
            <Text style={{ color: c.foreground, fontSize: 12.5, fontWeight: '700' }}>Page {pdfPage + 1}</Text>
            <Pressable
              onPress={() => setPdfPage((p) => p + 1)}
              style={[styles.chipBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '700', fontSize: 12 }}>Next →</Text>
            </Pressable>
            <Pressable
              onPress={() => setPdfShowNotes((v) => !v)}
              style={[styles.chipBtn, { backgroundColor: pdfShowNotes ? '#2563EB' : c.secondary, borderColor: 'transparent' }]}
            >
              <Text style={{ color: pdfShowNotes ? '#FFFFFF' : c.foreground, fontWeight: '700', fontSize: 12 }}>
                Notes
              </Text>
            </Pressable>
          </View>
          {pdfShowNotes ? (
            <View style={[styles.notePanel, { backgroundColor: c.card, borderColor: c.border }]}>
              <TextInput
                value={pdfNote}
                onChangeText={setPdfNote}
                multiline
                placeholder={`Write annotations or edits for ${name}...`}
                placeholderTextColor={c.subtleForeground}
                style={[styles.noteInput, { backgroundColor: c.input, color: c.foreground, borderColor: c.border }]}
              />
              <View style={{ flexDirection: 'row', gap: 8 }}>
                <Pressable onPress={handleSavePdfNote} style={[styles.primaryBtn, { flex: 1, backgroundColor: '#10B981' }]}>
                  <Text style={styles.btnWhiteText}>Save Notes</Text>
                </Pressable>
                <Pressable
                  onPress={() => openLocalFileNative(uri, name)}
                  style={[styles.primaryBtn, { flex: 1, backgroundColor: '#2563EB' }]}
                >
                  <Text style={styles.btnWhiteText}>Edit in PDF App</Text>
                </Pressable>
              </View>
            </View>
          ) : null}
          {NativePdfView ? (
            <NativePdfView style={{ flex: 1 }} sourceUri={uri} pageIndex={pdfPage} />
          ) : (
            <View style={styles.center}>
              <Text style={{ color: c.mutedForeground }}>Tap External App to view PDF.</Text>
            </View>
          )}
        </View>
      ) : isCsv ? (
        <View style={{ flex: 1 }}>
          <View style={[styles.subBar, { backgroundColor: c.card, borderColor: c.border }]}>
            <Pressable
              onPress={() => setCsvTab('table')}
              style={[styles.chipBtn, { backgroundColor: csvTab === 'table' ? '#2563EB' : c.secondary, borderColor: 'transparent' }]}
            >
              <Text style={{ color: csvTab === 'table' ? '#FFFFFF' : c.foreground, fontWeight: '700', fontSize: 12 }}>
                Table ({csvRows.length} rows)
              </Text>
            </Pressable>
            <Pressable
              onPress={() => setCsvTab('chart')}
              style={[styles.chipBtn, { backgroundColor: csvTab === 'chart' ? '#2563EB' : c.secondary, borderColor: 'transparent' }]}
            >
              <Text style={{ color: csvTab === 'chart' ? '#FFFFFF' : c.foreground, fontWeight: '700', fontSize: 12 }}>
                Chart
              </Text>
            </Pressable>
            <Pressable
              onPress={() => setCsvRows((prev) => [...prev, prev[0].map(() => '')])}
              style={[styles.chipBtn, { backgroundColor: c.secondary, borderColor: c.border }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '700', fontSize: 12 }}>+ Row</Text>
            </Pressable>
            <Pressable
              onPress={handleSaveCsv}
              style={[styles.chipBtn, { backgroundColor: '#10B981', borderColor: 'transparent' }]}
            >
              <Text style={{ color: '#FFFFFF', fontWeight: '700', fontSize: 12 }}>Save CSV</Text>
            </Pressable>
          </View>
          {csvTab === 'table' ? (
            <ScrollView style={{ flex: 1 }} contentContainerStyle={{ padding: 12 }}>
              <ScrollView horizontal>
                <View>
                  {csvRows.slice(0, 120).map((row, rIdx) => (
                    <View key={`r_${rIdx}`} style={{ flexDirection: 'row' }}>
                      {row.map((cell, cIdx) => (
                        <TextInput
                          key={`c_${rIdx}_${cIdx}`}
                          value={cell}
                          onChangeText={(val) => {
                            setCsvRows((prev) => {
                              const next = prev.map((r) => [...r]);
                              next[rIdx][cIdx] = val;
                              return next;
                            });
                          }}
                          style={[
                            styles.csvCell,
                            {
                              color: c.foreground,
                              backgroundColor: rIdx === 0 ? c.secondary : c.card,
                              borderColor: c.border,
                              fontWeight: rIdx === 0 ? '700' : '400',
                            },
                          ]}
                        />
                      ))}
                    </View>
                  ))}
                </View>
              </ScrollView>
            </ScrollView>
          ) : (
            <ScrollView style={{ flex: 1 }} contentContainerStyle={{ padding: 16, gap: 12 }}>
              {chartSeries ? (
                <>
                  <Text style={{ color: c.foreground, fontSize: 15, fontWeight: '700' }}>
                    Live Chart: {chartSeries.valueName} by {chartSeries.labelName}
                  </Text>
                  <Text style={{ color: c.mutedForeground, fontSize: 12 }}>
                    Edit values in the Table tab and switch back to update this chart live.
                  </Text>
                  {chartSeries.points.map((pt, idx) => (
                    <View key={`bar_${idx}`} style={{ gap: 4 }}>
                      <View style={{ flexDirection: 'row', justifyContent: 'space-between' }}>
                        <Text style={{ color: c.foreground, fontSize: 12, fontWeight: '600' }}>{pt.label}</Text>
                        <Text style={{ color: '#60A5FA', fontSize: 12, fontWeight: '700' }}>{pt.value}</Text>
                      </View>
                      <View style={[styles.progressTrack, { backgroundColor: c.secondary, height: 14 }]}>
                        <View
                          style={{
                            height: 14,
                            borderRadius: 7,
                            width: `${Math.max(2, Math.round((pt.value / chartSeries.maxValue) * 100))}%`,
                            backgroundColor: idx % 2 === 0 ? '#2563EB' : '#10B981',
                          }}
                        />
                      </View>
                    </View>
                  ))}
                </>
              ) : (
                <Text style={{ color: c.mutedForeground, fontSize: 13 }}>
                  Add a numeric column in the Table tab to generate a live chart.
                </Text>
              )}
            </ScrollView>
          )}
        </View>
      ) : isText ? (
        <View style={{ flex: 1 }}>
          <View style={[styles.subBar, { backgroundColor: c.card, borderColor: c.border }]}>
            <TextInput
              value={searchQuery}
              onChangeText={setSearchQuery}
              placeholder="Search in file..."
              placeholderTextColor={c.subtleForeground}
              style={[styles.searchMini, { color: c.foreground, backgroundColor: c.input, borderColor: c.border }]}
            />
            {searchQuery.trim() ? (
              <Text style={{ color: c.mutedForeground, fontSize: 11 }}>{matchCount}x</Text>
            ) : null}
            <Pressable
              onPress={() => {
                playSfx('tap');
                if (textEditing) {
                  setTextDraft(textContent);
                  setTextEditing(false);
                } else {
                  setTextEditing(true);
                }
              }}
              style={[styles.chipBtn, { backgroundColor: textEditing ? c.secondary : '#2563EB', borderColor: 'transparent' }]}
            >
              <Text style={{ color: textEditing ? c.foreground : '#FFFFFF', fontWeight: '700', fontSize: 12 }}>
                {textEditing ? 'Cancel' : 'Edit'}
              </Text>
            </Pressable>
            {textEditing ? (
              <Pressable
                onPress={handleSaveText}
                style={[styles.chipBtn, { backgroundColor: '#10B981', borderColor: 'transparent' }]}
              >
                <Text style={styles.btnWhiteText}>Save</Text>
              </Pressable>
            ) : null}
          </View>
          {textEditing ? (
            <TextInput
              value={textDraft}
              onChangeText={setTextDraft}
              multiline
              textAlignVertical="top"
              autoCapitalize="none"
              autoCorrect={false}
              style={[styles.editorFull, { color: c.foreground, backgroundColor: c.canvas }]}
            />
          ) : (
            <ScrollView style={{ flex: 1 }} contentContainerStyle={{ padding: 16 }}>
              <Text selectable style={[styles.readerText, { color: c.foreground }]}>
                {textContent || '(empty file)'}
              </Text>
            </ScrollView>
          )}
        </View>
      ) : (
        <View style={styles.center}>
          <View style={[styles.centerCard, { backgroundColor: c.card, borderColor: c.border }]}>
            <Text style={{ color: isApk ? '#10B981' : isArchive ? '#F59E0B' : '#2563EB', fontSize: 28, fontWeight: '800' }}>
              {(ext || 'FILE').toUpperCase()}
            </Text>
            <Text style={{ color: c.foreground, fontSize: 15, fontWeight: '700', textAlign: 'center' }}>{name}</Text>
            <Text style={{ color: c.mutedForeground, fontSize: 12.5, textAlign: 'center' }}>
              {isApk
                ? 'Ready to install on your Android device.'
                : isArchive
                  ? 'Tap Open Archive to extract or browse contents.'
                  : 'Tap Open Externally to view or edit in your preferred app.'}
            </Text>
            {isApk ? (
              <Pressable
                onPress={() => {
                  playSfx('tap');
                  installLocalApk(uri).then((r) => {
                    if (!r.ok) setStatusMsg(r.error || 'Install failed.');
                  });
                }}
                style={[styles.primaryBtn, { backgroundColor: '#10B981', width: '100%' }]}
              >
                <Text style={styles.btnWhiteText}>Install App</Text>
              </Pressable>
            ) : (
              <Pressable
                onPress={() => openLocalFileNative(uri, name)}
                style={[styles.primaryBtn, { backgroundColor: '#10B981', width: '100%' }]}
              >
                <Text style={styles.btnWhiteText}>{isArchive ? 'Open Archive' : 'Open Externally'}</Text>
              </Pressable>
            )}
          </View>
        </View>
      )}

      {/* Bottom Action Footer */}
      {!isRemote ? (
        <View style={[styles.footer, { backgroundColor: c.card, borderTopColor: c.border }]}>
          <Pressable
            onPress={() => (isApk ? installLocalApk(uri) : openLocalFileNative(uri, name))}
            style={[styles.footerBtn, { backgroundColor: '#10B981' }]}
          >
            <Text style={styles.btnWhiteText}>{isApk ? 'Install' : 'Open App'}</Text>
          </Pressable>
          <Pressable
            onPress={handleSaveToDevice}
            style={[styles.footerBtn, { backgroundColor: '#2563EB' }]}
          >
            <Text style={styles.btnWhiteText}>Save to Device</Text>
          </Pressable>
          <Pressable
            onPress={handleDeleteLocal}
            style={[styles.footerBtn, { backgroundColor: 'transparent', borderWidth: 1, borderColor: c.destructive }]}
          >
            <Text style={{ color: c.destructive, fontWeight: '700', fontSize: 12.5 }}>Delete</Text>
          </Pressable>
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1 },
  header: { flexDirection: 'row', alignItems: 'center', gap: 10, paddingHorizontal: 12, paddingBottom: 10, borderBottomWidth: 1 },
  hdrBtn: { paddingHorizontal: 12, paddingVertical: 8, borderRadius: 10, borderWidth: 1 },
  title: { fontSize: 15, fontWeight: '700' },
  banner: { margin: 10, padding: 10, borderWidth: 1, borderRadius: 12 },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: 20 },
  centerCard: { width: '100%', maxWidth: 380, borderWidth: 1, borderRadius: 20, padding: 24, gap: 12, alignItems: 'center' },
  subBar: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingHorizontal: 12, paddingVertical: 8, borderBottomWidth: 1 },
  chipBtn: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 6 },
  searchMini: { flex: 1, borderWidth: 1, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 5, fontSize: 12.5 },
  readerText: { fontSize: 13.5, lineHeight: 21, fontFamily: Platform.OS === 'android' ? 'monospace' : 'Menlo' },
  editorFull: { flex: 1, padding: 16, fontSize: 13.5, lineHeight: 21, fontFamily: Platform.OS === 'android' ? 'monospace' : 'Menlo' },
  csvCell: { width: 130, borderWidth: 1, paddingHorizontal: 8, paddingVertical: 8, fontSize: 12.5 },
  notePanel: { padding: 12, gap: 8, borderBottomWidth: 1 },
  noteInput: { minHeight: 90, borderWidth: 1, borderRadius: 10, padding: 10, fontSize: 13 },
  progressTrack: { width: '100%', height: 6, borderRadius: 3, overflow: 'hidden' },
  progressFill: { height: 6, borderRadius: 3 },
  primaryBtn: { minHeight: 44, borderRadius: 12, paddingHorizontal: 20, alignItems: 'center', justifyContent: 'center' },
  btnWhiteText: { color: '#FFFFFF', fontWeight: '700', fontSize: 12.5 },
  footer: { flexDirection: 'row', gap: 8, paddingHorizontal: 12, paddingTop: 10, borderTopWidth: 1 },
  footerBtn: { flex: 1, minHeight: 42, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
});
