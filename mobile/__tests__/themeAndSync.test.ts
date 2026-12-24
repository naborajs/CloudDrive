import fs from 'fs';
import path from 'path';
import { listMobileThemes, resolveMobileTheme, THEME_REGISTRY } from '../src/theme/registry';

describe('Mobile ThemeRegistry', () => {
  it('stays byte-synced with shared src/themes/registry.json', () => {
    const mobilePath = path.resolve(__dirname, '..', 'src', 'theme', 'registry.json');
    const sharedPath = path.resolve(__dirname, '..', '..', 'src', 'themes', 'registry.json');
    expect(fs.readFileSync(mobilePath, 'utf8')).toBe(fs.readFileSync(sharedPath, 'utf8'));
  });

  it('includes Graphite Mono (L/D), Signal Ember (L/D), Pure Black, and Pure White with zero trademark leakage', () => {
    const ids = listMobileThemes().map((t) => t.id);
    expect(ids).toEqual(
      expect.arrayContaining([
        'GraphiteMonoLight',
        'GraphiteMonoDark',
        'SignalEmberLight',
        'SignalEmberDark',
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
  });
});
