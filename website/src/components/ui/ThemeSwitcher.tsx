import { useState, useRef, useEffect } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { Palette, Check } from 'lucide-react';
import { useTheme } from '../../hooks/useTheme';
import { sound } from '../../lib/sound';

export function ThemeSwitcher() {
  const { themeId, setThemeId, themes, theme } = useTheme();
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onClickOutside = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', onClickOutside);
    window.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onClickOutside);
      window.removeEventListener('keydown', onKey);
    };
  }, [open]);

  return (
    <div className="relative" ref={ref}>
      <motion.button
        type="button"
        data-sfx="silent"
        onClick={() => {
          setOpen((v) => {
            const next = !v;
            sound.play(next ? 'modalOpen' : 'modalClose');
            return next;
          });
        }}
        whileHover={{ scale: 1.06 }}
        whileTap={{ scale: 0.92 }}
        className="flex h-8 w-8 items-center justify-center rounded-xl border cursor-pointer transition-colors"
        style={{
          borderColor: open ? 'var(--primary)' : 'var(--border)',
          background: open
            ? 'color-mix(in srgb, var(--primary) 12%, var(--card))'
            : 'color-mix(in srgb, var(--card) 85%, transparent)',
          color: 'var(--fg)',
        }}
        aria-label={`Switch theme (current: ${theme.displayName})`}
        aria-expanded={open}
        aria-haspopup="menu"
        title={`Theme: ${theme.displayName}`}
      >
        <motion.span
          animate={{ rotate: open ? 28 : 0 }}
          transition={{ type: 'spring', stiffness: 420, damping: 24 }}
          className="inline-flex"
        >
          <Palette className="h-4 w-4" style={{ color: 'var(--primary)' }} />
        </motion.span>
      </motion.button>

      <AnimatePresence>
        {open && (
          <motion.div
            key="theme-menu"
            role="menu"
            initial={{ opacity: 0, scale: 0.92, y: -8 }}
            animate={{ opacity: 1, scale: 1, y: 0 }}
            exit={{ opacity: 0, scale: 0.94, y: -6 }}
            transition={{ type: 'spring', stiffness: 460, damping: 32, mass: 0.72 }}
            style={{
              transformOrigin: 'top right',
              background: 'color-mix(in srgb, var(--popover) 95%, transparent)',
            }}
            className="liquid-glass absolute right-0 top-full mt-3 w-64 rounded-lg p-2 shadow-2xl z-[80]"
          >
            <div className="px-2.5 py-1.5 text-[10px] font-semibold uppercase tracking-wider" style={{ color: 'var(--fg-subtle)' }}>
              Synced App Themes (9)
            </div>
            <div className="flex flex-col gap-0.5">
              {themes.map((t, idx) => {
                const active = t.id === themeId;
                return (
                  <motion.button
                    key={t.id}
                    type="button"
                    role="menuitemradio"
                    data-sfx="silent"
                    aria-checked={active}
                    initial={{ opacity: 0, x: 8 }}
                    animate={{ opacity: 1, x: 0 }}
                    transition={{ delay: idx * 0.02, duration: 0.18, ease: [0.23, 1, 0.32, 1] }}
                    whileTap={{ scale: 0.97 }}
                    onClick={(e) => {
                      const rect = e.currentTarget.getBoundingClientRect();
                      setThemeId(t.id, {
                        x: rect.left + rect.width / 2,
                        y: rect.top + rect.height / 2,
                      });
                      setOpen(false);
                    }}
                    className="flex items-center justify-between rounded-xl px-2.5 py-2 text-left text-xs transition-colors cursor-pointer"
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
                    <AnimatePresence mode="wait">
                      {active && (
                        <motion.span
                          key="check"
                          initial={{ scale: 0.4, opacity: 0 }}
                          animate={{ scale: 1, opacity: 1 }}
                          exit={{ scale: 0.4, opacity: 0 }}
                          transition={{ type: 'spring', stiffness: 500, damping: 24 }}
                          className="inline-flex"
                        >
                          <Check className="h-3.5 w-3.5" style={{ color: 'var(--primary)' }} />
                        </motion.span>
                      )}
                    </AnimatePresence>
                  </motion.button>
                );
              })}
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
