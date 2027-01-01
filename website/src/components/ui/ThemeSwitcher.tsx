import { useState, useRef, useEffect } from 'react';
import { Palette, Check } from 'lucide-react';
import { useTheme } from '../../hooks/useTheme';

export function ThemeSwitcher() {
  const { themeId, setThemeId, themes, theme } = useTheme();
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const onClickOutside = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener('mousedown', onClickOutside);
    return () => document.removeEventListener('mousedown', onClickOutside);
  }, []);

  return (
    <div className="relative" ref={ref}>
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        className="pressable flex h-8 w-8 items-center justify-center rounded-xl border cursor-pointer"
        style={{
          borderColor: 'var(--border)',
          background: 'color-mix(in srgb, var(--card) 85%, transparent)',
          color: 'var(--fg)',
        }}
        aria-label={`Switch theme (current: ${theme.displayName})`}
        title={`Theme: ${theme.displayName}`}
      >
        <Palette className="h-4 w-4" style={{ color: 'var(--primary)' }} />
      </button>

      {open && (
        <div
          className="liquid-glass absolute right-0 top-full mt-3 w-64 rounded-lg p-2 shadow-2xl z-[80]"
          style={{
            background: 'color-mix(in srgb, var(--popover) 95%, transparent)',
          }}
          role="menu"
        >
          <div className="px-2.5 py-1.5 text-[10px] font-semibold uppercase tracking-wider" style={{ color: 'var(--fg-subtle)' }}>
            Synced App Themes (9)
          </div>
          <div className="flex flex-col gap-0.5">
            {themes.map((t) => {
              const active = t.id === themeId;
              return (
                <button
                  key={t.id}
                  type="button"
                  onClick={() => {
                    setThemeId(t.id);
                    setOpen(false);
                  }}
                  className="flex items-center justify-between rounded-xl px-2.5 py-2 text-left text-xs transition cursor-pointer"
                  style={{
                    background: active ? 'color-mix(in srgb, var(--primary) 16%, transparent)' : 'transparent',
                    color: 'var(--fg)',
                  }}
                >
                  <span className="flex items-center gap-2.5">
                    <span
                      className="flex h-5 w-5 shrink-0 items-center justify-center rounded-full border"
                      style={{
                        background: t.colors.canvas,
                        borderColor: t.colors.border,
                      }}
                    >
                      <span
                        className="h-2.5 w-2.5 rounded-full"
                        style={{
                          background:
                            t.id === 'PureWhite'
                              ? '#2563EB'
                              : t.id === 'GraphiteMonoDark'
                                ? '#3B82F6'
                                : t.id === 'GraphiteMonoLight'
                                  ? '#2563EF'
                                  : t.colors.primary,
                        }}
                      />
                    </span>
                    <span>
                      <span className="block font-medium leading-tight">{t.displayName}</span>
                      <span className="block text-[10px]" style={{ color: 'var(--fg-subtle)' }}>
                        {t.polarity}
                      </span>
                    </span>
                  </span>
                  {active && <Check className="h-3.5 w-3.5" style={{ color: 'var(--primary)' }} />}
                </button>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}
