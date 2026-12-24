import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { useColorScheme } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import {
  listThemeFamilies,
  resolveThemeByFamilyAndMode,
  ThemeDefinition,
  ThemeFamilyOption,
  ThemeModePreference,
} from './registry';

const KEY_FAMILY = 'nscd_theme_family';
const KEY_MODE = 'nscd_theme_mode';

interface ThemeContextValue {
  familyId: string;
  setFamilyId: (familyId: string) => void;
  mode: ThemeModePreference;
  setMode: (mode: ThemeModePreference) => void;
  theme: ThemeDefinition;
  families: ThemeFamilyOption[];
}

const ThemeContext = createContext<ThemeContextValue | null>(null);

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const systemScheme = useColorScheme();
  const [familyId, setFamilyIdState] = useState<string>('graphite-mono');
  const [mode, setModeState] = useState<ThemeModePreference>('dark');

  useEffect(() => {
    Promise.all([AsyncStorage.getItem(KEY_FAMILY), AsyncStorage.getItem(KEY_MODE)])
      .then(([fam, m]) => {
        if (fam) setFamilyIdState(fam);
        if (m === 'light' || m === 'dark' || m === 'system') setModeState(m);
      })
      .catch(() => {});
  }, []);

  const setFamilyId = useCallback((next: string) => {
    setFamilyIdState(next);
    AsyncStorage.setItem(KEY_FAMILY, next).catch(() => {});
  }, []);

  const setMode = useCallback((next: ThemeModePreference) => {
    setModeState(next);
    AsyncStorage.setItem(KEY_MODE, next).catch(() => {});
  }, []);

  const value = useMemo<ThemeContextValue>(
    () => ({
      familyId,
      setFamilyId,
      mode,
      setMode,
      theme: resolveThemeByFamilyAndMode(familyId, mode, systemScheme === 'light' ? 'light' : 'dark'),
      families: listThemeFamilies(),
    }),
    [familyId, mode, setFamilyId, setMode, systemScheme]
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
