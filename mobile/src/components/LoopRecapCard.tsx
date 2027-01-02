import React, { useMemo, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useAppTheme } from '../theme/ThemeContext';
import { LoopMascot } from './LoopMascot';
import { computeMobileRecap } from '../lib/milestonesAndRecap';
import { formatSavingsBytes } from '../lib/habitProgress';
import { playSfx } from '../lib/sfx';

interface LoopRecapCardProps {
  history: {
    status: 'completed' | 'failed';
    sizeBytes: number;
    driveName?: string;
    provider?: string;
    backedUpAtUtc?: string;
  }[];
}

export function LoopRecapCard({ history }: LoopRecapCardProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const [period, setPeriod] = useState<'month' | 'year'>('month');

  const recap = useMemo(() => computeMobileRecap(history, period), [history, period]);

  return (
    <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
      <View style={styles.header}>
        <LoopMascot pose={recap.pose} size={46} />
        <View style={{ flex: 1 }}>
          <Text style={[styles.title, { color: c.foreground }]}>
            {period === 'month' ? 'Monthly Loop Recap' : 'Yearly Loop Recap'}
          </Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            {recap.label} · 100% local history
          </Text>
        </View>
        <View style={[styles.pillGroup, { backgroundColor: c.muted, borderColor: c.border }]}>
          {(['month', 'year'] as const).map((p) => {
            const active = period === p;
            return (
              <Pressable
                key={p}
                accessibilityRole="button"
                accessibilityLabel={`Show ${p === 'month' ? 'monthly' : 'yearly'} recap`}
                onPress={() => {
                  playSfx('tap');
                  setPeriod(p);
                }}
                style={[styles.pill, active && { backgroundColor: c.card }]}
              >
                <Text style={{ color: active ? c.foreground : c.mutedForeground, fontSize: 11.5, fontWeight: '700' }}>
                  {p === 'month' ? 'Month' : 'Year'}
                </Text>
              </Pressable>
            );
          })}
        </View>
      </View>

      <View style={styles.grid}>
        <View style={[styles.cell, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text style={[styles.val, { color: c.foreground }]}>{recap.filesProtected}</Text>
          <Text style={[styles.lbl, { color: c.mutedForeground }]}>Files Protected</Text>
        </View>
        <View style={[styles.cell, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text style={[styles.val, { color: c.foreground }]}>{formatSavingsBytes(recap.bytesProtected)}</Text>
          <Text style={[styles.lbl, { color: c.mutedForeground }]}>Total Size</Text>
        </View>
        <View style={[styles.cell, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text numberOfLines={1} style={[styles.val, { color: c.foreground }]}>{recap.topDrive}</Text>
          <Text style={[styles.lbl, { color: c.mutedForeground }]}>Top Drive</Text>
        </View>
        <View style={[styles.cell, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text style={[styles.val, { color: c.foreground }]}>{recap.activeDays}</Text>
          <Text style={[styles.lbl, { color: c.mutedForeground }]}>Days Active</Text>
        </View>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  card: { borderWidth: 1, padding: 14, gap: 12 },
  header: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  title: { fontSize: 14.5, fontWeight: '700' },
  sub: { fontSize: 11.5, marginTop: 1 },
  pillGroup: { flexDirection: 'row', borderWidth: 1, borderRadius: 10, padding: 2 },
  pill: { borderRadius: 8, paddingHorizontal: 10, paddingVertical: 5, minHeight: 30, justifyContent: 'center' },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  cell: { flex: 1, minWidth: '45%', borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 9 },
  val: { fontSize: 15, fontWeight: '700' },
  lbl: { fontSize: 11, marginTop: 2 },
});
