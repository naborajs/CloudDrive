import React, { useEffect } from 'react';
import { ActivityIndicator, StyleSheet, Text, View } from 'react-native';
import { useRouter } from 'expo-router';
import { useAppTheme } from '../../src/theme/ThemeContext';

/**
 * Deep-link catcher for nsclouddrive://oauth/gdrive?...
 * Prevents Expo Router from rendering an unmatched-route screen while
 * StandaloneCloudModal's Linking listener completes the PKCE handshake.
 */
export default function GoogleOAuthCallbackScreen() {
  const router = useRouter();
  const { theme } = useAppTheme();

  useEffect(() => {
    const t = setTimeout(() => {
      if (router.canGoBack()) router.back();
      else router.replace('/(tabs)');
    }, 300);
    return () => clearTimeout(t);
  }, [router]);

  return (
    <View style={[styles.wrap, { backgroundColor: theme.colors.canvas }]}>
      <ActivityIndicator color={theme.colors.primary} />
      <Text style={[styles.label, { color: theme.colors.mutedForeground }]}>Returning to NS Cloud Drive...</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { flex: 1, alignItems: 'center', justifyContent: 'center', gap: 12 },
  label: { fontSize: 13.5, fontWeight: '500' },
});
