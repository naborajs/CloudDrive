import React from 'react';
import { Image, ImageStyle, StyleProp } from 'react-native';

export type LoopPose =
  | 'welcome'
  | 'backup'
  | 'upload'
  | 'thank-you'
  | 'oops'
  | 'point-right'
  | 'bug-hunt'
  | 'nap'
  | 'monthly-recap'
  | 'yearly-recap';

const LOOP_SOURCES: Record<LoopPose, number> = {
  welcome: require('../../assets/loop/welcome.png'),
  backup: require('../../assets/loop/backup.png'),
  upload: require('../../assets/loop/upload.png'),
  'thank-you': require('../../assets/loop/thank-you.png'),
  oops: require('../../assets/loop/oops.png'),
  'point-right': require('../../assets/loop/point-right.png'),
  'bug-hunt': require('../../assets/loop/bug-hunt.png'),
  nap: require('../../assets/loop/nap.png'),
  'monthly-recap': require('../../assets/loop/monthly-recap.png'),
  'yearly-recap': require('../../assets/loop/yearly-recap.png'),
};

interface LoopMascotProps {
  pose: LoopPose;
  size?: number;
  accessibilityLabel?: string;
  decorative?: boolean;
  style?: StyleProp<ImageStyle>;
}

export function LoopMascot({
  pose,
  size = 64,
  accessibilityLabel,
  decorative = true,
  style,
}: LoopMascotProps) {
  return (
    <Image
      source={LOOP_SOURCES[pose]}
      style={[{ width: size, height: size }, style]}
      resizeMode="contain"
      accessible={!decorative}
      accessibilityRole={decorative ? undefined : 'image'}
      accessibilityLabel={decorative ? undefined : accessibilityLabel ?? `Loop mascot (${pose})`}
      accessibilityElementsHidden={decorative}
      importantForAccessibility={decorative ? 'no' : 'yes'}
    />
  );
}
