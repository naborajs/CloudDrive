import React, { useState } from 'react';
import { Alert, Modal, Pressable, StyleSheet, Text, View } from 'react-native';
import * as FileSystem from 'expo-file-system/legacy';
import { useAppTheme } from '../theme/ThemeContext';
import { useTransferQueue } from './TransferQueueContext';
import {
  computeTransferProgressPct,
  formatTransferBytes,
  formatTransferSpeed,
  TransferJob,
} from '../lib/transferQueue';
import { installLocalApk, isApkFileName, saveFileToDeviceFolder } from '../lib/saveToDevice';
import { playSfx } from '../lib/sfx';

interface TransferQueueBarProps {
  onOpenCompleted?: (job: TransferJob) => void;
  onStatus?: (msg: string) => void;
}

export function TransferQueueBar({ onOpenCompleted, onStatus }: TransferQueueBarProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const { jobs, pauseJob, resumeJob, cancelJob, dismissFinished } = useTransferQueue();
  const [menuJob, setMenuJob] = useState<TransferJob | null>(null);

  if (jobs.length === 0) return null;

  const confirmCancel = (job: TransferJob) => {
    const label = job.direction === 'upload' ? 'upload' : 'download';
    Alert.alert(
      `Cancel ${label}?`,
      `Stop "${job.fileName}" and remove the partial file?`,
      [
        { text: 'Keep', style: 'cancel' },
        {
          text: `Cancel ${label}`,
          style: 'destructive',
          onPress: () => {
            playSfx('lock');
            cancelJob(job.id).catch(() => {});
          },
        },
      ]
    );
  };

  const confirmDeleteCompleted = (job: TransferJob) => {
    Alert.alert('Delete file?', `Remove "${job.fileName}" from cache?`, [
      { text: 'Cancel', style: 'cancel' },
      {
        text: 'Delete',
        style: 'destructive',
        onPress: async () => {
          if (job.destUri) {
            await FileSystem.deleteAsync(job.destUri, { idempotent: true }).catch(() => {});
          }
          dismissFinished(job.id);
          playSfx('lock');
          onStatus?.(`Deleted ${job.fileName}.`);
        },
      },
    ]);
  };

  return (
    <View style={[styles.wrap, { backgroundColor: c.card, borderColor: c.border, borderRadius: 16 }]}>
      <View style={styles.header}>
        <Text style={[styles.headerText, { color: c.foreground }]}>
          Transfers ({jobs.length})
        </Text>
        {jobs.some((j) => j.status === 'completed' || j.status === 'failed') ? (
          <Pressable onPress={() => dismissFinished()} hitSlop={8}>
            <Text style={{ color: c.mutedForeground, fontSize: 11.5, fontWeight: '600' }}>Clear finished</Text>
          </Pressable>
        ) : null}
      </View>

      {jobs.slice(0, 4).map((job) => {
        const pct = computeTransferProgressPct(job);
        const speed = formatTransferSpeed(job.speedBps);
        const arrow = job.direction === 'upload' ? '↑' : '↓';
        const isApk = isApkFileName(job.fileName);
        const statusColor =
          job.status === 'completed'
            ? '#10B981'
            : job.status === 'failed'
              ? c.destructive
              : job.status === 'paused'
                ? '#F59E0B'
                : '#2563EB';

        return (
          <Pressable
            key={job.id}
            onPress={() => {
              if (job.status === 'completed' && job.destUri) {
                playSfx('tap');
                if (isApk) {
                  installLocalApk(job.destUri).then((r) => {
                    if (!r.ok) onStatus?.(r.error || 'Could not launch installer.');
                  });
                } else {
                  onOpenCompleted?.(job);
                }
              }
            }}
            onLongPress={() => {
              playSfx('tap');
              setMenuJob(job);
            }}
            delayLongPress={320}
            style={[styles.row, { borderColor: c.border }]}
          >
            <View style={styles.topLine}>
              <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                {arrow} {job.fileName}
              </Text>
              <Text style={[styles.pct, { color: statusColor }]}>
                {job.status === 'completed'
                  ? isApk
                    ? 'Ready to Install'
                    : 'Done'
                  : job.status === 'paused'
                    ? 'Paused'
                    : job.status === 'failed'
                      ? 'Failed'
                      : `${pct}%`}
              </Text>
            </View>

            <View style={[styles.track, { backgroundColor: c.secondary }]}>
              <View style={[styles.fill, { width: `${pct}%`, backgroundColor: statusColor }]} />
            </View>

            <View style={styles.bottomLine}>
              <Text numberOfLines={1} style={[styles.meta, { color: c.mutedForeground }]}>
                {job.status === 'failed'
                  ? job.error || 'Transfer failed'
                  : [
                      job.totalBytes > 0
                        ? `${formatTransferBytes(job.bytesTransferred)} / ${formatTransferBytes(job.totalBytes)}`
                        : formatTransferBytes(job.bytesTransferred),
                      speed,
                    ]
                      .filter(Boolean)
                      .join(' · ')}
              </Text>

              <View style={styles.btns}>
                {job.status === 'running' || job.status === 'queued' ? (
                  <Pressable
                    onPress={() => {
                      playSfx('tap');
                      pauseJob(job.id).catch(() => {});
                    }}
                    style={[styles.btn, { borderColor: '#F59E0B', backgroundColor: 'rgba(245,158,11,0.12)' }]}
                  >
                    <Text style={{ color: '#F59E0B', fontSize: 11.5, fontWeight: '700' }}>Pause</Text>
                  </Pressable>
                ) : null}

                {job.status === 'paused' || job.status === 'failed' ? (
                  <Pressable
                    onPress={() => {
                      playSfx('tap');
                      resumeJob(job.id).catch(() => {});
                    }}
                    style={[styles.btn, { borderColor: '#2563EB', backgroundColor: 'rgba(37,99,235,0.14)' }]}
                  >
                    <Text style={{ color: '#60A5FA', fontSize: 11.5, fontWeight: '700' }}>Resume</Text>
                  </Pressable>
                ) : null}

                {job.status === 'completed' && job.direction === 'download' && job.destUri ? (
                  <Pressable
                    onPress={() => {
                      playSfx('tap');
                      if (isApk) {
                        installLocalApk(job.destUri!).then((r) => {
                          if (!r.ok) onStatus?.(r.error || 'Could not launch installer.');
                        });
                      } else {
                        onOpenCompleted?.(job);
                      }
                    }}
                    style={[styles.btn, { borderColor: '#10B981', backgroundColor: isApk ? '#10B981' : 'rgba(16,185,129,0.14)' }]}
                  >
                    <Text style={{ color: isApk ? '#FFFFFF' : '#10B981', fontSize: 11.5, fontWeight: '700' }}>
                      {isApk ? 'Install' : 'Open'}
                    </Text>
                  </Pressable>
                ) : null}

                {job.status !== 'completed' ? (
                  <Pressable
                    onPress={() => confirmCancel(job)}
                    style={[styles.btn, { borderColor: c.destructive, backgroundColor: 'rgba(239,68,68,0.12)' }]}
                  >
                    <Text style={{ color: c.destructive, fontSize: 11.5, fontWeight: '700' }}>Cancel</Text>
                  </Pressable>
                ) : (
                  <Pressable
                    onPress={() => dismissFinished(job.id)}
                    style={[styles.btn, { borderColor: c.border }]}
                  >
                    <Text style={{ color: c.mutedForeground, fontSize: 11.5, fontWeight: '600' }}>Hide</Text>
                  </Pressable>
                )}
              </View>
            </View>
          </Pressable>
        );
      })}

      {/* Tap-and-hold transfer menu: Install / Open / Save to Device / Delete */}
      <Modal visible={Boolean(menuJob)} transparent animationType="fade" onRequestClose={() => setMenuJob(null)}>
        <Pressable style={styles.backdrop} onPress={() => setMenuJob(null)}>
          <Pressable
            onPress={() => {}}
            style={[styles.sheet, { backgroundColor: theme.polarity === 'dark' ? '#111827' : '#FFFFFF', borderColor: c.border }]}
          >
            <Text numberOfLines={2} style={[styles.sheetTitle, { color: c.foreground }]}>
              {menuJob?.fileName}
            </Text>
            {menuJob?.status === 'completed' && menuJob.destUri ? (
              <>
                {isApkFileName(menuJob.fileName) ? (
                  <Pressable
                    onPress={() => {
                      const uri = menuJob.destUri!;
                      setMenuJob(null);
                      installLocalApk(uri).then((r) => {
                        if (!r.ok) onStatus?.(r.error || 'Could not launch installer.');
                      });
                    }}
                    style={[styles.sheetBtn, { backgroundColor: '#10B981' }]}
                  >
                    <Text style={styles.sheetWhite}>Install App</Text>
                  </Pressable>
                ) : null}
                <Pressable
                  onPress={() => {
                    const j = menuJob;
                    setMenuJob(null);
                    onOpenCompleted?.(j);
                  }}
                  style={[styles.sheetBtn, { backgroundColor: '#2563EB' }]}
                >
                  <Text style={styles.sheetWhite}>Open / View</Text>
                </Pressable>
                <Pressable
                  onPress={async () => {
                    const j = menuJob;
                    setMenuJob(null);
                    const res = await saveFileToDeviceFolder(j.destUri!, j.fileName);
                    if (res.ok) onStatus?.(`Saved ${j.fileName} to your device folder.`);
                    else if (res.error !== 'Folder selection cancelled.') onStatus?.(res.error || 'Save failed.');
                  }}
                  style={[styles.sheetBtn, { backgroundColor: '#4F46E5' }]}
                >
                  <Text style={styles.sheetWhite}>Save to Device</Text>
                </Pressable>
                <Pressable
                  onPress={() => {
                    const j = menuJob;
                    setMenuJob(null);
                    confirmDeleteCompleted(j);
                  }}
                  style={[styles.sheetBtn, { backgroundColor: 'transparent', borderWidth: 1, borderColor: c.destructive }]}
                >
                  <Text style={{ color: c.destructive, fontWeight: '700', fontSize: 13.5 }}>Delete</Text>
                </Pressable>
              </>
            ) : menuJob ? (
              <Pressable
                onPress={() => {
                  const j = menuJob;
                  setMenuJob(null);
                  confirmCancel(j);
                }}
                style={[styles.sheetBtn, { backgroundColor: '#DC2626' }]}
              >
                <Text style={styles.sheetWhite}>Cancel Transfer</Text>
              </Pressable>
            ) : null}
            <Pressable
              onPress={() => setMenuJob(null)}
              style={[styles.sheetBtn, { backgroundColor: c.secondary }]}
            >
              <Text style={{ color: c.foreground, fontWeight: '700', fontSize: 13.5 }}>Close</Text>
            </Pressable>
          </Pressable>
        </Pressable>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { borderWidth: 1, paddingHorizontal: 12, paddingVertical: 10, marginBottom: 10, gap: 8 },
  header: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  headerText: { fontSize: 12.5, fontWeight: '700' },
  row: { gap: 5, paddingTop: 6, borderTopWidth: StyleSheet.hairlineWidth },
  topLine: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 8 },
  name: { flex: 1, fontSize: 12.5, fontWeight: '600' },
  pct: { fontSize: 12, fontWeight: '700' },
  track: { height: 5, borderRadius: 3, overflow: 'hidden' },
  fill: { height: 5, borderRadius: 3 },
  bottomLine: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 },
  meta: { flex: 1, fontSize: 11 },
  btns: { flexDirection: 'row', gap: 6 },
  btn: { borderWidth: 1, borderRadius: 8, paddingHorizontal: 10, paddingVertical: 5 },
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.65)', justifyContent: 'center', padding: 20 },
  sheet: { borderWidth: 1, borderRadius: 20, padding: 18, gap: 10 },
  sheetTitle: { fontSize: 15.5, fontWeight: '700', marginBottom: 4 },
  sheetBtn: { minHeight: 44, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
  sheetWhite: { color: '#FFFFFF', fontWeight: '700', fontSize: 13.5 },
});
