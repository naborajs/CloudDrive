import React, { createContext, useContext, useEffect, useMemo, useState } from 'react';
import { getThemeById, THEME_REGISTRY, type ThemeDefinition } from '../data/themes.generated';
import { analytics } from '../lib/analytics';
import { sound } from '../lib/sound';

interface ThemeOrigin {
  x: number;
  y: number;
}

interface ThemeContextValue {
  theme: ThemeDefinition;
  themeId: string;
  setThemeId: (id: string, origin?: ThemeOrigin) => void;
  themes: ThemeDefinition[];
  isDark: boolean;
  accentHex: string;
  emeraldHex: string;
}

// Bumped to v2 so default lands cleanly on bright Pure White theme
const STORAGE_KEY = 'nscd_site_theme_v2';
const DEFAULT_SITE_THEME = 'PureWhite';
const ThemeContext = createContext<ThemeContextValue | null>(null);

function resolvePrimary(theme: ThemeDefinition): string {
  if (theme.id === 'PureWhite') return '#2563EB';
  if (theme.id === 'GraphiteMonoDark') return '#3B82F6';
  if (theme.id === 'GraphiteMonoLight') return '#2563EF';
  return theme.colors.primary;
}

function resolvePrimaryHover(theme: ThemeDefinition): string {
  if (theme.id === 'PureWhite') return '#1D4ED8';
  if (theme.id === 'GraphiteMonoDark') return '#60A5FA';
  if (theme.id === 'GraphiteMonoLight') return '#1D4ED8';
  return theme.colors.primaryHover;
}

function applyThemeTokens(theme: ThemeDefinition) {
  const root = document.documentElement;
  const c = theme.colors;
  const isPureWhite = theme.id === 'PureWhite';
  root.setAttribute('data-theme', theme.id);
  root.style.colorScheme = theme.polarity;

  const vars: Record<string, string> = {
    '--canvas': c.canvas,
    '--canvas-alt': c.canvasAlt,
    '--card': c.card,
    '--popover': c.popover,
    '--sidebar': c.sidebar,
    '--sidebar-border': c.sidebarBorder,
    '--border': c.border,
    '--input': c.input,
    '--muted': isPureWhite ? '#EFF6FF' : c.muted,
    '--secondary': c.secondary,
    '--accent-surface': isPureWhite ? '#E0F2FE' : c.accentSurface,
    '--ring': isPureWhite ? '#2563EB' : c.ring,
    '--fg': c.foreground,
    '--fg-muted': c.mutedForeground,
    '--fg-subtle': isPureWhite ? '#64748B' : c.subtleForeground,
    '--primary': resolvePrimary(theme),
    '--primary-hover': resolvePrimaryHover(theme),
    '--primary-fg':
      isPureWhite || theme.id === 'GraphiteMonoDark' || theme.id === 'GraphiteMonoLight'
        ? '#FFFFFF'
        : c.primaryForeground,
    '--destructive': c.destructive,
    '--success': c.success,
    '--info': isPureWhite ? '#0284C7' : c.info,
    '--warning': c.warning,
    '--ambient-a': isPureWhite ? 'rgba(56, 189, 248, 0.22)' : c.ambientA,
    '--ambient-b': isPureWhite ? 'rgba(74, 222, 128, 0.18)' : c.ambientB,
    '--glass-tint': isPureWhite ? 'rgba(255, 255, 255, 0.82)' : c.glassTint,
    '--glass-border': isPureWhite ? 'rgba(255, 255, 255, 0.94)' : c.glassBorder,
    '--glass-rim': isPureWhite ? 'rgba(15, 23, 42, 0.08)' : c.glassRimOuter,
    '--glass-sheen-top': c.glassSheenTop,
    '--glass-sheen-end': c.glassSheenEnd,
    '--glass-blur': `${c.blurIntensity}px`,
    '--radius-card': `${Math.min(10, theme.radius.card)}px`,
    '--radius-btn': `${Math.min(8, theme.radius.button)}px`,
    '--font-sans': theme.typography.sans,
    '--font-mono': theme.typography.mono,
  };

  for (const [k, v] of Object.entries(vars)) {
    root.style.setProperty(k, v);
  }

  const meta = document.getElementById('meta-theme-color');
  if (meta) meta.setAttribute('content', c.canvas);
}

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const [themeId, setThemeIdState] = useState<string>(() => {
    try {
      const saved = localStorage.getItem(STORAGE_KEY);
      if (saved && THEME_REGISTRY.themes.some((t) => t.id === saved)) return saved;
    } catch {
      // ignore
    }
    return DEFAULT_SITE_THEME;
  });

  const theme = useMemo(() => getThemeById(themeId), [themeId]);

  useEffect(() => {
    applyThemeTokens(theme);
    try {
      localStorage.setItem(STORAGE_KEY, theme.id);
    } catch {
      // ignore
    }
  }, [theme]);

  const setThemeId = (id: string, origin?: ThemeOrigin) => {
    const resolved = getThemeById(id);
    if (resolved.id === theme.id) return;

    const commitTheme = () => {
      applyThemeTokens(resolved);
      setThemeIdState(resolved.id);
    };

    const prefersReduced =
      typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    const docWithVT = document as Document & {
      startViewTransition?: (cb: () => void) => { finished: Promise<void> };
    };

    if (!prefersReduced && typeof docWithVT.startViewTransition === 'function') {
      const x = origin?.x ?? window.innerWidth - 48;
      const y = origin?.y ?? 32;
      const maxRadius = Math.hypot(
        Math.max(x, window.innerWidth - x),
        Math.max(y, window.innerHeight - y)
      );
      document.documentElement.style.setProperty('--theme-vt-x', `${x}px`);
      document.documentElement.style.setProperty('--theme-vt-y', `${y}px`);
      document.documentElement.style.setProperty('--theme-vt-r', `${maxRadius}px`);
      document.documentElement.classList.add('theme-transitioning');
      const vt = docWithVT.startViewTransition(commitTheme);
      vt.finished.finally(() => {
        document.documentElement.classList.remove('theme-transitioning');
      });
    } else {
      commitTheme();
    }

    analytics.setContext(resolved.id);
    sound.play('theme');
    void analytics.track('theme_change', 'theme', resolved.id, { family: resolved.familyId, polarity: resolved.polarity });
  };

  const accentHex = resolvePrimary(theme);
  const emeraldHex = theme.colors.success;

  const value = useMemo<ThemeContextValue>(
    () => ({
      theme,
      themeId: theme.id,
      setThemeId,
      themes: THEME_REGISTRY.themes,
      isDark: theme.polarity === 'dark',
      accentHex,
      emeraldHex,
    }),
    [theme, accentHex, emeraldHex]
  );

  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>;
}

export function useTheme() {
  const ctx = useContext(ThemeContext);
  if (!ctx) throw new Error('useTheme must be used within ThemeProvider');
  return ctx;
}
