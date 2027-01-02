import React, { useEffect, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import Animated, {
  Easing,
  ReduceMotion,
  useAnimatedStyle,
  useSharedValue,
  withRepeat,
  withTiming,
} from 'react-native-reanimated';
import { useAppTheme } from '../theme/ThemeContext';
import { LoopMascot, LoopPose } from './LoopMascot';

interface LoopStatusBannerProps {
  pose?: LoopPose;
  message?: string;
  steps?: string[];
  stepIntervalMs?: number;
  tone?: 'primary' | 'success' | 'warning' | 'danger';
  testID?: string;
}

export function LoopStatusBanner({
  pose = 'upload',
  message,
  steps,
  stepIntervalMs = 1500,
  tone = 'primary',
  testID,
}: LoopStatusBannerProps) {
  const { theme } = useAppTheme();
  const c = theme.colors;
  const [stepIdx, setStepIdx] = useState(0);

  const pulseOpacity = useSharedValue(1);

  useEffect(() => {
    pulseOpacity.set(
      withRepeat(
        withTiming(0.68, {
          duration: 900,
          easing: Easing.inOut(Easing.ease),
          reduceMotion: ReduceMotion.System,
        }),
        -1,
        true
      )
    );
  }, [pulseOpacity]);

  useEffect(() => {
    if (!steps || steps.length <= 1) {
      setStepIdx(0);
      return;
    }
    setStepIdx(0);
    const id = setInterval(() => {
      setStepIdx((prev) => (prev + 1 < steps.length ? prev + 1 : prev));
    }, stepIntervalMs);
    return () => clearInterval(id);
  }, [steps, stepIntervalMs]);

  const activeText =
    steps && steps.length > 0 ? steps[Math.min(stepIdx, steps.length - 1)] : message ?? 'Working...';

  const borderColor =
    tone === 'success'
      ? '#10B981'
      : tone === 'warning'
        ? c.warning
        : tone === 'danger'
          ? c.destructive
          : c.primary;

  const pulseStyle = useAnimatedStyle(() => ({
    opacity: pulseOpacity.get(),
  }));

  return (
    <View
      testID={testID}
      accessibilityRole="progressbar"
      accessibilityLiveRegion="polite"
      style={[
        styles.banner,
        {
          backgroundColor: c.card,
          borderColor,
          borderRadius: 14,
        },
      ]}
    >
      <Animated.View style={pulseStyle}>
        <LoopMascot pose={pose} size={34} />
      </Animated.View>
      <View style={styles.textWrap}>
        <Text numberOfLines={2} style={[styles.text, { color: c.foreground }]}>
          {activeText}
        </Text>
        {steps && steps.length > 1 ? (
          <View style={styles.dotsRow}>
            {steps.map((_, i) => (
              <View
                key={i}
                style={[
                  styles.dot,
                  {
                    backgroundColor: i <= stepIdx ? borderColor : c.muted,
                    width: i === stepIdx ? 16 : 6,
                  },
                ]}
              />
            ))}
          </View>
        ) : null}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  banner: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    borderWidth: 1,
    paddingHorizontal: 12,
    paddingVertical: 10,
    minHeight: 54,
  },
  textWrap: {
    flex: 1,
    gap: 5,
  },
  text: {
    fontSize: 12.5,
    fontWeight: '600',
    lineHeight: 17,
  },
  dotsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
  },
  dot: {
    height: 4,
    borderRadius: 2,
  },
});
