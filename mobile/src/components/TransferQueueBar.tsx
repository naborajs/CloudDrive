import React from 'react';
import { Alert, Pressable, StyleSheet, Text, View } from 'react-native';
import { useAppTheme } from '../theme/ThemeContext';
import { useTransferQueue } from './TransferQueueContext';
import {
  computeTransferProgressPct,
  formatTransferBytes,
  formatTransferSpeed,
  TransferJob,
} from '../lib/transferQueue';
import { playSfx } from '../lib/sfx';

interface TransferQueueBarProps {
  onOpenCompleted?: (job: TransferJob) => void;
}

export function TransferQueueBar({ onOpenCompleted }: TransferQueueBarProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const { jobs, pauseJob, resumeJob, cancelJob, dismissFinished } = useTransferQueue();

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
        const statusColor =
          job.status === 'completed'
            ? '#10B981'
            : job.status === 'failed'
              ? c.destructive
              : job.status === 'paused'
                ? '#F59E0B'
                : c.primary;

        return (
          <View key={job.id} style={[styles.row, { borderColor: c.border }]}>
            <View style={styles.topLine}>
              <Text numberOfLines={1} style={[styles.name, { color: c.foreground }]}>
                {arrow} {job.fileName}
              </Text>
              <Text style={[styles.pct, { color: statusColor }]}>
                {job.status === 'completed' ? 'Done' : job.status === 'paused' ? 'Paused' : job.status === 'failed' ? 'Failed' : `${pct}%`}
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
                    style={[styles.btn, { borderColor: c.primary, backgroundColor: 'rgba(59,130,246,0.12)' }]}
                  >
                    <Text style={{ color: c.primary, fontSize: 11.5, fontWeight: '700' }}>Resume</Text>
                  </Pressable>
                ) : null}

                {job.status === 'completed' && job.direction === 'download' && job.destUri && onOpenCompleted ? (
                  <Pressable
                    onPress={() => {
                      playSfx('tap');
                      onOpenCompleted(job);
                    }}
                    style={[styles.btn, { borderColor: '#10B981', backgroundColor: 'rgba(16,185,129,0.14)' }]}
                  >
                    <Text style={{ color: '#10B981', fontSize: 11.5, fontWeight: '700' }}>Open</Text>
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
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: {
    borderWidth: 1,
    paddingHorizontal: 12,
    paddingVertical: 10,
    marginBottom: 10,
    gap: 8,
  },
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
});
