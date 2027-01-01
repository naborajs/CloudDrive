import { useEffect, useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { Volume2, VolumeX } from 'lucide-react';
import { sound } from '../../lib/sound';

export function SoundToggle() {
  const [muted, setMuted] = useState(() => sound.isMuted());

  useEffect(() => {
    return sound.subscribe(setMuted);
  }, []);

  return (
    <motion.button
      type="button"
      data-sfx="silent"
      onClick={() => sound.toggleMute()}
      whileHover={{ scale: 1.06 }}
      whileTap={{ scale: 0.92 }}
      className="flex h-8 w-8 items-center justify-center rounded-xl border cursor-pointer transition-colors"
      style={{
        borderColor: 'var(--border)',
        background: 'color-mix(in srgb, var(--card) 85%, transparent)',
        color: muted ? 'var(--fg-subtle)' : 'var(--primary)',
      }}
      aria-label={muted ? 'Unmute interface sounds' : 'Mute interface sounds'}
      aria-pressed={!muted}
      title={muted ? 'Sound effects: Off' : 'Sound effects: On'}
    >
      <AnimatePresence mode="wait" initial={false}>
        {muted ? (
          <motion.span
            key="off"
            initial={{ scale: 0.65, opacity: 0 }}
            animate={{ scale: 1, opacity: 1 }}
            exit={{ scale: 0.65, opacity: 0 }}
            transition={{ duration: 0.14 }}
            className="inline-flex"
          >
            <VolumeX className="h-4 w-4" />
          </motion.span>
        ) : (
          <motion.span
            key="on"
            initial={{ scale: 0.65, opacity: 0 }}
            animate={{ scale: 1, opacity: 1 }}
            exit={{ scale: 0.65, opacity: 0 }}
            transition={{ duration: 0.14 }}
            className="inline-flex"
          >
            <Volume2 className="h-4 w-4" />
          </motion.span>
        )}
      </AnimatePresence>
    </motion.button>
  );
}
