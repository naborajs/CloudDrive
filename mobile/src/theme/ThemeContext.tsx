import React, { createContext, useContext, useMemo, useState } from 'react';
import { useColorScheme } from 'react-native';
import { listMobileThemes, resolveMobileTheme, ThemeDefinition } from './registry';

interface ThemeContextValue {
  preference: string;
  setPreference: (pref: string) => void;
  theme: ThemeDefinition;
  themes: ThemeDefinition[];
}

const ThemeContext = createContext<ThemeContextValue | null>(null);

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const systemScheme = useColorScheme();
  const [preference, setPreference] = useState<string>('GraphiteMonoDark');

  const value = useMemo<ThemeContextValue>(
    () => ({
      preference,
      setPreference,
      theme: resolveMobileTheme(preference, systemScheme === 'light' ? 'light' : 'dark'),
      themes: listMobileThemes(),
    }),
    [preference, systemScheme]
  );

  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>;
}

export function useAppTheme(): ThemeContextValue {
  const ctx = useContext(ThemeContext);
  if (!ctx) {
    throw new Error('useAppTheme must be used inside ThemeProvider');
  }
  return ctx;
}
