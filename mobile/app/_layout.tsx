import React, { useEffect } from 'react';
import { StyleSheet } from 'react-native';
import { Stack, useRouter, useSegments } from 'expo-router';
import { GestureHandlerRootView } from 'react-native-gesture-handler';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { KeyboardProvider } from 'react-native-keyboard-controller';
import { StatusBar } from 'expo-status-bar';
import { ThemeProvider, useAppTheme } from '../src/theme/ThemeContext';
import { AppStateProvider, useAppState } from '../src/components/AppStateContext';
import { TransferQueueProvider } from '../src/components/TransferQueueContext';
import { AppErrorBoundary } from '../src/components/AppErrorBoundary';

function RootNavigator() {
  const { theme } = useAppTheme();
  const { hydrated, onboardingDone } = useAppState();
  const router = useRouter();
  const segments = useSegments();

  useEffect(() => {
    if (!hydrated) return;
    const inOnboarding = segments[0] === 'onboarding';
    if (!onboardingDone && !inOnboarding) {
      router.replace('/onboarding');
    }
  }, [hydrated, onboardingDone, router, segments]);

  return (
    <>
      <StatusBar style={theme.polarity === 'light' ? 'dark' : 'light'} />
      <Stack
        screenOptions={{
          headerShown: false,
          contentStyle: { backgroundColor: theme.colors.canvas },
        }}
      >
        <Stack.Screen name="(tabs)" options={{ headerShown: false }} />
        <Stack.Screen name="onboarding" options={{ headerShown: false, animation: 'fade' }} />
        <Stack.Screen name="pair" options={{ presentation: 'modal', headerShown: false }} />
        <Stack.Screen name="viewer" options={{ headerShown: false, animation: 'slide_from_right' }} />
      </Stack>
    </>
  );
}

export default function RootLayout() {
  return (
    <GestureHandlerRootView style={[styles.root, { backgroundColor: '#101828' }]}>
      <SafeAreaProvider>
        <KeyboardProvider>
          <AppErrorBoundary>
            <ThemeProvider>
              <AppStateProvider>
                <TransferQueueProvider>
                  <RootNavigator />
                </TransferQueueProvider>
              </AppStateProvider>
            </ThemeProvider>
          </AppErrorBoundary>
        </KeyboardProvider>
      </SafeAreaProvider>
    </GestureHandlerRootView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1 },
});
