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

export interface ThemeRegistryFile {
  schemaVersion: number;
  defaultWebTheme: string;
  defaultMobileTheme: string;
  defaultDesktopTheme: string;
  themes: ThemeDefinition[];
}

export const THEME_REGISTRY = registryData as unknown as ThemeRegistryFile;

export function listThemes(): ThemeDefinition[] {
  return THEME_REGISTRY.themes;
}

export function resolveTheme(id: string | null | undefined, systemPolarity: 'light' | 'dark' = 'dark'): ThemeDefinition {
  const raw = (id ?? '').trim();
  if (raw.toLowerCase() === 'system') {
    const targetId = systemPolarity === 'light' ? 'GraphiteMonoLight' : 'GraphiteMonoDark';
    return THEME_REGISTRY.themes.find((t) => t.id === targetId) ?? THEME_REGISTRY.themes[0];
  }

  const lower = raw.toLowerCase();
  const aliasMap: Record<string, string> = {
    dark: 'PureBlack',
    light: 'PureWhite',
    white: 'PureWhite',
    acrylic: 'Translucent',
    glass: 'Translucent',
    'graphite-mono': 'GraphiteMonoDark',
    'graphite-mono-dark': 'GraphiteMonoDark',
    'graphite-mono-light': 'GraphiteMonoLight',
    'signal-ember': 'SignalEmberDark',
    'signal-ember-dark': 'SignalEmberDark',
    'signal-ember-light': 'SignalEmberLight',
  };
  const canonical = aliasMap[lower] ?? raw;
  return (
    THEME_REGISTRY.themes.find((t) => t.id.toLowerCase() === canonical.toLowerCase()) ??
    THEME_REGISTRY.themes.find((t) => t.id === THEME_REGISTRY.defaultMobileTheme) ??
    THEME_REGISTRY.themes[0]
  );
}
