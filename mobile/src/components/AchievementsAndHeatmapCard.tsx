import React, { useMemo } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { useAppTheme } from '../theme/ThemeContext';
import { LoopMascot } from './LoopMascot';
import { buildLocalAchievements, type BackupHistoryLike } from '../lib/achievements';
import { formatSavingsBytes } from '../lib/habitProgress';

interface AchievementsAndHeatmapCardProps {
  history: BackupHistoryLike[];
  bandwidthSentBytes: number;
}

export function AchievementsAndHeatmapCard({
  history,
  bandwidthSentBytes,
}: AchievementsAndHeatmapCardProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;

  const snap = useMemo(
    () => buildLocalAchievements(history, bandwidthSentBytes),
    [history, bandwidthSentBytes]
  );

  const levelColor = (level: 0 | 1 | 2 | 3 | 4): string => {
    if (level === 0) return c.muted;
    if (level === 1) return `${c.primary}38`;
    if (level === 2) return `${c.primary}6E`;
    if (level === 3) return `${c.primary}B0`;
    return c.primary;
  };

  return (
    <View style={[styles.card, { backgroundColor: c.card, borderColor: c.border, borderRadius: theme.radius.card }]}>
      {/* Header */}
      <View style={styles.header}>
        <LoopMascot pose={snap.unlockedCount >= 3 ? 'thank-you' : 'backup'} size={42} />
        <View style={{ flex: 1 }}>
          <Text style={[styles.title, { color: c.foreground }]}>Achievements &amp; Activity</Text>
          <Text style={[styles.sub, { color: c.mutedForeground }]}>
            {snap.unlockedCount}/{snap.badges.length} unlocked · {snap.currentStreak}d streak · Local only
          </Text>
        </View>
      </View>

      {/* Dual Local Leaderboard Preview (Bandwidth + Storage) */}
      <View style={styles.row}>
        <View style={[styles.boardTile, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text style={[styles.tileLbl, { color: c.mutedForeground }]}>Bandwidth (Total)</Text>
          <Text style={[styles.tileVal, { color: c.primary }]}>
            {formatSavingsBytes(Math.max(snap.totalVerifiedBytes, bandwidthSentBytes))}
          </Text>
          <Text style={[styles.tileSub, { color: c.mutedForeground }]}>
            Today: {formatSavingsBytes(snap.todayBytes)}
          </Text>
        </View>
        <View style={[styles.boardTile, { backgroundColor: c.secondary, borderColor: c.border }]}>
          <Text style={[styles.tileLbl, { color: c.mutedForeground }]}>Storage Verified</Text>
          <Text style={[styles.tileVal, { color: c.success }]}>
            {formatSavingsBytes(snap.totalVerifiedBytes)}
          </Text>
          <Text style={[styles.tileSub, { color: c.mutedForeground }]}>
            {snap.totalFiles} files · {snap.activeDays}d active
          </Text>
        </View>
      </View>

      {/* Compact GitHub-Style 28-Day Heatmap (pure Views, zero extra RAM) */}
      <View style={styles.heatmapWrap}>
        <View style={styles.heatmapHeader}>
          <Text style={[styles.sectionLbl, { color: c.foreground }]}>Last 28 Days</Text>
          <Text style={[styles.legendTxt, { color: c.mutedForeground }]}>Less → More</Text>
        </View>
        <View style={styles.grid}>
          {snap.heatmap.map((cell) => (
            <View
              key={cell.dateKey}
              accessibilityLabel={`${cell.dateKey}: ${cell.count} backups`}
              style={[
                styles.heatCell,
                {
                  backgroundColor: levelColor(cell.level),
                  borderColor: cell.level === 0 ? c.border : 'transparent',
                },
              ]}
            />
          ))}
        </View>
      </View>

      {/* Achievement Badges */}
      <View style={styles.badgeGrid}>
        {snap.badges.map((b) => (
          <View
            key={b.id}
            style={[
              styles.badge,
              {
                backgroundColor: b.unlocked ? `${c.success}18` : c.muted,
                borderColor: b.unlocked ? `${c.success}55` : c.border,
              },
            ]}
          >
            <Text style={[styles.badgeTitle, { color: b.unlocked ? c.foreground : c.mutedForeground }]} numberOfLines={1}>
              {b.unlocked ? '★ ' : '○ '}
              {b.title}
            </Text>
            <Text style={[styles.badgeSub, { color: c.mutedForeground }]} numberOfLines={1}>
              {b.subtitle}
            </Text>
          </View>
        ))}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  card: { borderWidth: 1, padding: 14, gap: 12 },
  header: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  title: { fontSize: 14.5, fontWeight: '700' },
  sub: { fontSize: 11.5, marginTop: 1 },
  row: { flexDirection: 'row', gap: 8 },
  boardTile: { flex: 1, borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 10, gap: 2 },
  tileLbl: { fontSize: 11, fontWeight: '600' },
  tileVal: { fontSize: 17, fontWeight: '800' },
  tileSub: { fontSize: 10.5 },
  heatmapWrap: { gap: 6 },
  heatmapHeader: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  sectionLbl: { fontSize: 12, fontWeight: '700' },
  legendTxt: { fontSize: 10.5 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 5 },
  heatCell: { width: '12.8%', aspectRatio: 1, borderRadius: 5, borderWidth: 1 },
  badgeGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: 7 },
  badge: { width: '48.5%', borderWidth: 1, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 8 },
  badgeTitle: { fontSize: 12, fontWeight: '700' },
  badgeSub: { fontSize: 10.5, marginTop: 1 },
});
