import { useState, useEffect } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { Play, X } from 'lucide-react';
import { WALKTHROUGH_VIDEOS, type WalkthroughVideo } from '../../data/media';
import { analytics } from '../../lib/analytics';
import { LoopGuide } from '../ui/LoopGuide';

export function VideoTheater() {
  const [active, setActive] = useState<WalkthroughVideo | null>(null);

  useEffect(() => {
    const isOpen = Boolean(active);
    window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: isOpen }));
    return () => {
      if (isOpen) window.dispatchEvent(new CustomEvent('nscd-modal-toggle', { detail: false }));
    };
  }, [active]);

  useEffect(() => {
    if (!active) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setActive(null);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [active]);

  return (
    <section id="videos" className="ambient-section-wash py-24 sm:py-32 px-4 sm:px-6 overflow-hidden">
      <div className="mx-auto max-w-6xl space-y-10">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-6">
          <div className="max-w-2xl space-y-3">
            <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--primary)' }}>
              Video Walkthrough Theater
            </div>
            <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
              Watch NS Cloud Drive in action.
            </h2>
            <p className="text-sm sm:text-base" style={{ color: 'var(--fg-muted)' }}>
              Six real-world recordings covering multi-account mounting, verified cache cleanup, Explorer live sync, analytics, and SHA-256 downloads. Lightweight WebP previews load first — full 1080p60 video streams only when clicked.
            </p>
          </div>
          <LoopGuide
            pose="point-right"
            title="Loop • Press Play"
            tip="Pick any clip below to stream full 1080p60 right here."
            compact
            className="self-start md:self-auto shrink-0 max-w-xs"
          />
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-5">
          {WALKTHROUGH_VIDEOS.map((vid) => (
            <button
              key={vid.id}
              type="button"
              onClick={() => {
                setActive(vid);
                analytics.track('video_play', 'media', vid.id, { title: vid.title });
              }}
              className="pressable group surface-card overflow-hidden text-left cursor-pointer"
            >
              <div className="relative aspect-video overflow-hidden bg-black/40">
                <img
                  src={vid.previewWebp}
                  alt={vid.title}
                  loading="lazy"
                  className="h-full w-full object-cover transition-transform duration-500 group-hover:scale-105"
                />
                <div className="absolute inset-0 bg-gradient-to-t from-black/70 via-black/15 to-transparent flex items-center justify-center">
                  <span
                    className="flex h-12 w-12 items-center justify-center rounded-full shadow-xl transition-transform duration-200 group-hover:scale-110"
                    style={{ background: 'var(--primary)', color: 'var(--primary-fg)' }}
                  >
                    <Play className="h-5 w-5 fill-current ml-0.5" />
                  </span>
                </div>
                <span className="absolute top-3 left-3 rounded-lg bg-black/70 px-2.5 py-0.5 text-[10px] font-medium text-white backdrop-blur-sm">
                  {vid.tag}
                </span>
                <span className="absolute bottom-3 right-3 rounded-lg bg-black/70 px-2.5 py-0.5 text-[10px] font-mono-code text-white backdrop-blur-sm">
                  {vid.duration}
                </span>
              </div>
              <div className="p-4 space-y-1">
                <h3 className="text-sm font-semibold">{vid.title}</h3>
                <p className="text-xs leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
                  {vid.caption}
                </p>
              </div>
            </button>
          ))}
        </div>
      </div>

      {/* Lightbox Modal */}
      <AnimatePresence>
        {active && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onClick={() => setActive(null)}
            className="fixed inset-0 z-[100] flex items-center justify-center bg-black/80 backdrop-blur-md p-4"
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-label={active.title}
              initial={{ scale: 0.94, opacity: 0 }}
              animate={{ scale: 1, opacity: 1 }}
              exit={{ scale: 0.95, opacity: 0 }}
              onClick={(e) => e.stopPropagation()}
              className="w-full max-w-5xl rounded-xl overflow-hidden border bg-black shadow-2xl"
              style={{ borderColor: 'rgba(255,255,255,0.16)' }}
            >
              <div className="flex items-center justify-between px-5 py-3 border-b border-white/10 text-white">
                <div>
                  <div className="text-sm font-semibold">{active.title}</div>
                  <div className="text-xs text-white/60">{active.duration} • {active.tag}</div>
                </div>
                <button
                  type="button"
                  onClick={() => setActive(null)}
                  className="rounded-lg p-2 hover:bg-white/10 cursor-pointer"
                  aria-label="Close video"
                >
                  <X className="h-5 w-5" />
                </button>
              </div>
              <video
                src={active.videoUrl}
                controls
                autoPlay
                playsInline
                onEnded={() => analytics.track('video_complete', 'media', active.id)}
                className="w-full max-h-[75vh] bg-black"
              />
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </section>
  );
}
