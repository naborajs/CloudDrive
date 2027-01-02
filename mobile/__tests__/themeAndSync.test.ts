import fs from 'fs';
import path from 'path';
import registryData from '../src/theme/registry.json';
import {
  listMobileThemes,
  listThemeFamilies,
  resolveMobileTheme,
  resolveThemeByFamilyAndMode,
  THEME_REGISTRY,
} from '../src/theme/registry';

function luminance(hex: string): number {
  const [r, g, b] = [1, 3, 5].map((start) => {
    const channel = parseInt(hex.slice(start, start + 2), 16) / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

describe('Mobile ThemeRegistry', () => {
  it('stays byte-synced with shared src/themes/registry.json', () => {
    const mobilePath = path.resolve(__dirname, '..', 'src', 'theme', 'registry.json');
    const sharedPath = path.resolve(__dirname, '..', '..', 'src', 'themes', 'registry.json');
    expect(fs.readFileSync(mobilePath, 'utf8')).toBe(fs.readFileSync(sharedPath, 'utf8'));
  });

  it('keeps Signal Ember Light on a light alternate surface', () => {
    expect(resolveMobileTheme('SignalEmberLight').colors.canvasAlt).toBe('#F8F8FA');
  });

  for (const { id, polarity, colors } of listMobileThemes()) {
    if (polarity !== 'light') continue;
    it(`keeps ${id} subtle text at 4.5:1 or higher on cards, canvas and inputs`, () => {
      const text = luminance(colors.subtleForeground);
      for (const surface of [colors.card, colors.canvas, colors.input]) {
        expect((luminance(surface) + 0.05) / (text + 0.05)).toBeGreaterThanOrEqual(4.5);
      }
    });
  }

  for (const { id, polarity, desktopPalette } of registryData.themes) {
    if (polarity !== 'light') continue;
    it(`keeps the ${id} desktop analytics badge at 4.5:1 or higher`, () => {
      const text = luminance(desktopPalette.TextMuted);
      const background = luminance(desktopPalette.ButtonBg);
      expect((background + 0.05) / (text + 0.05)).toBeGreaterThanOrEqual(4.5);
    });
  }

  it('includes Graphite Mono (L/D), Signal Ember (L/D), Pure Black, and Pure White with zero trademark leakage', () => {
    const ids = listMobileThemes().map((t) => t.id);
    expect(ids).toEqual(
      expect.arrayContaining([
        'GraphiteMonoLight',
        'GraphiteMonoDark',
        'SignalEmberLight',
        'SignalEmberDark',
        'AzureBlueLight',
        'AzureBlueDark',
        'PureBlack',
        'PureWhite',
      ])
    );
    expect(JSON.stringify(THEME_REGISTRY).toLowerCase()).not.toContain('b' + 'rex');
  });

  it('resolves System polarity to Graphite Mono L/D and defaults unknown IDs to GraphiteMonoDark', () => {
    expect(resolveMobileTheme('System', 'light').id).toBe('GraphiteMonoLight');
    expect(resolveMobileTheme('System', 'dark').id).toBe('GraphiteMonoDark');
    expect(resolveMobileTheme('NonExistentTheme').id).toBe('GraphiteMonoDark');
    expect(resolveMobileTheme('signal-ember-light').colors.primary).toBe('#FF3D00');
    expect(resolveMobileTheme('azure-blue-light').colors.primary).toBe('#3B82F6');
    expect(resolveMobileTheme('azure-blue-dark').colors.card).toBe('#262626');
  });

  it('groups themes by family name with independent light/dark/system polarity toggle', () => {
    const names = listThemeFamilies().map((f) => f.familyName);
    expect(names).toEqual(expect.arrayContaining(['Graphite Mono', 'Signal Ember', 'Azure Blue', 'Pure']));
    expect(resolveThemeByFamilyAndMode('graphite-mono', 'light').id).toBe('GraphiteMonoLight');
    expect(resolveThemeByFamilyAndMode('graphite-mono', 'dark').id).toBe('GraphiteMonoDark');
    expect(resolveThemeByFamilyAndMode('signal-ember', 'light').id).toBe('SignalEmberLight');
    expect(resolveThemeByFamilyAndMode('signal-ember', 'dark').id).toBe('SignalEmberDark');
    expect(resolveThemeByFamilyAndMode('azure-blue', 'light').id).toBe('AzureBlueLight');
    expect(resolveThemeByFamilyAndMode('azure-blue', 'dark').id).toBe('AzureBlueDark');
    expect(resolveThemeByFamilyAndMode('pure-mono', 'light').id).toBe('PureWhite');
    expect(resolveThemeByFamilyAndMode('pure-mono', 'dark').id).toBe('PureBlack');
  });
});
