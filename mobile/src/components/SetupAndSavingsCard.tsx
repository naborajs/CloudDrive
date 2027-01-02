import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useAppTheme } from '../theme/ThemeContext';
import { LoopMascot } from './LoopMascot';
import { formatSavingsBytes, SetupChecklistSnapshot } from '../lib/habitProgress';

interface SetupAndSavingsCardProps {
  snapshot: SetupChecklistSnapshot;
  onStepPress: (stepId: 'connect' | 'pair' | 'backup') => void;
  onDismissChecklist: () => void;
}

export function SetupAndSavingsCard({
  snapshot,
  onStepPress,
  onDismissChecklist,
}: SetupAndSavingsCardProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const { summary } = snapshot;
  const showChecklist = !snapshot.dismissed && !snapshot.allComplete;
  const hasAnySavings =
    summary.totalProtectedBytes > 0 ||
    summary.completedBackupsCount > 0 ||
    summary.protectedDays > 0 ||
    summary.sessionTransferredBytes > 0;

  return (
    <View style={styles.wrap}>
      {showChecklist ? (
        <View
          style={[
            styles.card,
            { backgroundColor: c.card, borderColor: c.primary, borderRadius: theme.radius.card },
          ]}
        >
          <View style={styles.headerRow}>
            <LoopMascot pose={snapshot.loopPose} size={38} />
            <View style={{ flex: 1 }}>
              <Text style={[styles.title, { color: c.foreground }]}>{snapshot.headline}</Text>
              <View style={[styles.track, { backgroundColor: c.muted }]}>
                <View
                  style={[
                    styles.fill,
                    {
                      backgroundColor: c.primary,
                      width: `${Math.round((snapshot.doneCount / snapshot.totalSteps) * 100)}%`,
                    },
                  ]}
                />
              </View>
            </View>
            <Pressable
              accessibilityRole="button"
              accessibilityLabel="Dismiss setup checklist"
              hitSlop={8}
              onPress={onDismissChecklist}
              style={styles.dismissBtn}
            >
              <Text style={{ color: c.mutedForeground, fontSize: 16, fontWeight: '600' }}>×</Text>
            </Pressable>
          </View>

          <View style={styles.stepsList}>
            {snapshot.steps.map((step) => (
              <Pressable
                key={step.id}
                disabled={step.done}
                accessibilityRole="button"
                accessibilityLabel={step.done ? `${step.title} completed` : `${step.title}: ${step.actionLabel}`}
                onPress={() => onStepPress(step.id)}
                style={({ pressed }) => [
                  styles.stepRow,
                  {
                    backgroundColor: step.done ? c.muted : c.secondary,
                    borderColor: step.done ? 'transparent' : c.border,
                    opacity: step.done ? 0.78 : 1,
                  },
                  pressed && !step.done && { transform: [{ scale: 0.98 }] },
                ]}
              >
                <View
                  style={[
                    styles.check,
                    {
                      backgroundColor: step.done ? '#10B981' : 'transparent',
                      borderColor: step.done ? '#10B981' : c.mutedForeground,
                    },
                  ]}
                >
                  {step.done ? <Text style={{ color: '#FFFFFF', fontSize: 11, fontWeight: '800' }}>✓</Text> : null}
                </View>
                <Text
                  style={[
                    styles.stepText,
                    {
                      color: c.foreground,
                      textDecorationLine: step.done ? 'line-through' : 'none',
                    },
                  ]}
                >
                  {step.title}
                </Text>
                {!step.done ? (
                  <Text style={{ color: c.primary, fontSize: 12, fontWeight: '700' }}>
                    {step.actionLabel} →
                  </Text>
                ) : null}
              </Pressable>
            ))}
          </View>
        </View>
      ) : null}

      {/* Protected & Saved Piggy Bank Card (strictly real persisted local metrics) */}
      {(hasAnySavings || snapshot.allComplete) ? (
        <View
          style={[
            styles.card,
            { backgroundColor: c.card, borderColor: snapshot.allComplete ? '#10B981' : c.border, borderRadius: theme.radius.card },
          ]}
        >
          <View style={styles.headerRow}>
            <LoopMascot pose="thank-you" size={32} />
            <View style={{ flex: 1 }}>
              <Text style={[styles.title, { color: c.foreground }]}>Protected &amp; Saved</Text>
              <Text style={[styles.sub, { color: c.mutedForeground }]}>
                Real local history stored on this device
              </Text>
            </View>
          </View>

          <View style={styles.metricsGrid}>
            <View style={[styles.metricCell, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.metricVal, { color: c.foreground }]}>
                {formatSavingsBytes(summary.totalProtectedBytes)}
              </Text>
              <Text style={[styles.metricLbl, { color: c.mutedForeground }]}>Backed Up</Text>
            </View>
            <View style={[styles.metricCell, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.metricVal, { color: c.foreground }]}>
                {summary.completedBackupsCount}
              </Text>
              <Text style={[styles.metricLbl, { color: c.mutedForeground }]}>Verified Files</Text>
            </View>
            <View style={[styles.metricCell, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.metricVal, { color: c.foreground }]}>
                {summary.protectedDays}
              </Text>
              <Text style={[styles.metricLbl, { color: c.mutedForeground }]}>Days Active</Text>
            </View>
            <View style={[styles.metricCell, { backgroundColor: c.secondary, borderColor: c.border }]}>
              <Text style={[styles.metricVal, { color: c.foreground }]}>
                {formatSavingsBytes(summary.sessionTransferredBytes)}
              </Text>
              <Text style={[styles.metricLbl, { color: c.mutedForeground }]}>Sent</Text>
            </View>
          </View>
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { gap: 10 },
  card: { borderWidth: 1, padding: 14, gap: 10 },
  headerRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  title: { fontSize: 14, fontWeight: '700' },
  sub: { fontSize: 11.5, marginTop: 1 },
  track: { height: 5, borderRadius: 3, overflow: 'hidden', marginTop: 6 },
  fill: { height: '100%', borderRadius: 3 },
  dismissBtn: { minWidth: 36, minHeight: 36, alignItems: 'center', justifyContent: 'center' },
  stepsList: { gap: 6 },
  stepRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 12,
    minHeight: 48,
  },
  check: {
    width: 20,
    height: 20,
    borderRadius: 10,
    borderWidth: 1.5,
    alignItems: 'center',
    justifyContent: 'center',
  },
  stepText: { flex: 1, fontSize: 13, fontWeight: '600' },
  metricsGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  metricCell: {
    flex: 1,
    minWidth: '45%',
    borderWidth: 1,
    borderRadius: 12,
    paddingHorizontal: 12,
    paddingVertical: 10,
  },
  metricVal: { fontSize: 16, fontWeight: '700' },
  metricLbl: { fontSize: 11, marginTop: 2 },
});
