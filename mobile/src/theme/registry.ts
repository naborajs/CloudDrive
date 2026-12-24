import { Platform } from 'react-native';
import registryData from './registry.json';

export interface ThemeTypography {
  sans: string;
  mono: string;
  weights: number[];
}

export interface ThemeRadius {
  xs: number;
  sm: number;
  md: number;
  lg: number;
  xl: number;
  button: number;
  card: number;
  pill: number;
}

export interface GlassThemeTokens {
  canvas: string;
  canvasAlt: string;
  card: string;
  popover: string;
  sidebar: string;
  sidebarBorder: string;
  border: string;
  input: string;
  muted: string;
  secondary: string;
  accentSurface: string;
  ring: string;
  foreground: string;
  mutedForeground: string;
  subtleForeground: string;
  primary: string;
  primaryHover: string;
  primaryForeground: string;
  destructive: string;
  success: string;
  info: string;
  warning: string;
  chart: string[];
  ambientA: string;
  ambientB: string;
  glassTint: string;
  glassBorder: string;
  glassRimOuter: string;
  glassSheenTop: string;
  glassSheenEnd: string;
  blurIntensity: number;
}

export interface ThemeDefinition {
  id: string;
  familyId: string;
  displayName: string;
  familyName: string;
  polarity: 'light' | 'dark';
  visibleInDesktopUi: boolean;
  typography: ThemeTypography;
  radius: ThemeRadius;
  spacing: number[];
  shadow: string;
  colors: GlassThemeTokens;
}

export interface ThemeFamilyOption {
  familyId: string;
  familyName: string;
}

export type ThemeModePreference = 'light' | 'dark' | 'system';

export interface ThemeRegistryFile {
  schemaVersion: number;
  defaultWebTheme: string;
  defaultMobileTheme: string;
  defaultDesktopTheme: string;
  themes: ThemeDefinition[];
}

export const THEME_REGISTRY = registryData as unknown as ThemeRegistryFile;

export function listMobileThemes(): ThemeDefinition[] {
  return THEME_REGISTRY.themes.filter((t) => t.id !== 'Translucent');
}

export function listThemeFamilies(): ThemeFamilyOption[] {
  const seen = new Set<string>();
  const families: ThemeFamilyOption[] = [];
  for (const t of listMobileThemes()) {
    if (!seen.has(t.familyId)) {
      seen.add(t.familyId);
      families.push({ familyId: t.familyId, familyName: t.familyName });
    }
  }
  return families;
}

export function resolveThemeByFamilyAndMode(
  familyId: string,
  mode: ThemeModePreference,
  systemScheme: 'light' | 'dark' | null | undefined = 'dark'
): ThemeDefinition {
  const polarity: 'light' | 'dark' =
    mode === 'system' ? (systemScheme === 'light' ? 'light' : 'dark') : mode;
  const candidates = listMobileThemes();
  return (
    candidates.find((t) => t.familyId === familyId && t.polarity === polarity) ??
    candidates.find((t) => t.familyId === familyId) ??
    candidates.find((t) => t.id === (polarity === 'light' ? 'GraphiteMonoLight' : 'GraphiteMonoDark')) ??
    THEME_REGISTRY.themes[0]
  );
}

export function resolveMobileTheme(
  preference: string | null | undefined,
  systemScheme: 'light' | 'dark' | null | undefined = 'dark'
): ThemeDefinition {
  const raw = (preference ?? '').trim();
  const polarity: 'light' | 'dark' = systemScheme === 'light' ? 'light' : 'dark';
  if (raw.toLowerCase() === 'system') {
    const targetId = polarity === 'light' ? 'GraphiteMonoLight' : 'GraphiteMonoDark';
    return THEME_REGISTRY.themes.find((t) => t.id === targetId) ?? THEME_REGISTRY.themes[0];
  }
  const lower = raw.toLowerCase();
  const aliases: Record<string, string> = {
    'graphite-mono': 'GraphiteMonoDark',
    'graphite-mono-dark': 'GraphiteMonoDark',
    'graphite-mono-light': 'GraphiteMonoLight',
    'signal-ember': 'SignalEmberDark',
    'signal-ember-dark': 'SignalEmberDark',
    'signal-ember-light': 'SignalEmberLight',
    dark: 'PureBlack',
    light: 'PureWhite',
    acrylic: 'Translucent',
    glass: 'Translucent',
  };
  const canonical = aliases[lower] ?? raw;
  return (
    THEME_REGISTRY.themes.find((t) => t.id.toLowerCase() === canonical.toLowerCase()) ??
    THEME_REGISTRY.themes.find((t) => t.id === THEME_REGISTRY.defaultMobileTheme) ??
    THEME_REGISTRY.themes[0]
  );
}

export function getPlatformFontFamily(theme: ThemeDefinition, mono = false): string | undefined {
  if (mono) {
    return Platform.select({ ios: 'Menlo', android: 'monospace', default: 'monospace' });
  }
  if (theme.familyId === 'signal-ember') {
    return Platform.select({ ios: 'System', android: 'sans-serif', default: 'Inter, system-ui, sans-serif' });
  }
  return Platform.select({ ios: 'System', android: 'sans-serif', default: 'DM Sans, system-ui, sans-serif' });
}
