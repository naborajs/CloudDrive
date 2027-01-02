import { useEffect, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { X, Star, Play, Users } from 'lucide-react';
import { sound } from '../../lib/sound';
import { analytics } from '../../lib/analytics';

export interface PostDownloadPayload {
  fileName: string;
  platformLabel?: string;
}

export function emitDownloadStarted(payload: PostDownloadPayload): void {
  window.dispatchEvent(new CustomEvent<PostDownloadPayload>('nscd-download-started', { detail: payload }));
}

export function PostDownloadBridge() {
  const [payload, setPayload] = useState<PostDownloadPayload | null>(null);

  useEffect(() => {
    let chimeTimer: number | null = null;
    const onStart = (ev: Event) => {
      const detail = (ev as CustomEvent<PostDownloadPayload>).detail;
      if (!detail?.fileName) return;
      setPayload(detail);
      // Two-beat cadence: let download-launch.mp3 land first, then reward with soft confirmation chime
      if (chimeTimer !== null) window.clearTimeout(chimeTimer);
      chimeTimer = window.setTimeout(() => {
        chimeTimer = null;
        sound.play('success', 0.85, 1.06);
      }, 560);
    };
    window.addEventListener('nscd-download-started', onStart);
    return () => {
      window.removeEventListener('nscd-download-started', onStart);
      if (chimeTimer !== null) window.clearTimeout(chimeTimer);
    };
  }, []);

  useEffect(() => {
    if (!payload) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setPayload(null);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [payload]);

  return (
    <AnimatePresence>
      {payload && (
        <motion.aside
          role="status"
          aria-live="polite"
          initial={{ opacity: 0, y: 24, scale: 0.96 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          exit={{ opacity: 0, y: 18, scale: 0.97 }}
          transition={{ type: 'spring', stiffness: 340, damping: 28 }}
          className="fixed bottom-4 left-4 right-4 sm:left-auto sm:right-5 sm:bottom-5 sm:w-[400px] z-[90] rounded-xl border p-4 shadow-2xl space-y-3"
          style={{
            borderColor: 'color-mix(in srgb, var(--primary) 35%, var(--border))',
            background: 'color-mix(in srgb, var(--card) 92%, transparent)',
            backdropFilter: 'blur(18px)',
            color: 'var(--fg)',
          }}
        >
          <div className="flex items-start gap-3">
            <img
              src="/media/mascot/loop/download.webp"
              alt="Loop celebrating your download"
              width={48}
              height={48}
              className="h-12 w-12 shrink-0 object-contain"
              style={{ filter: 'drop-shadow(0 6px 12px rgba(15, 23, 42, 0.16))' }}
            />
            <div className="min-w-0 flex-1 space-y-0.5">
              <div className="flex items-center gap-1.5 text-xs font-bold" style={{ color: 'var(--success)' }}>
                <span aria-hidden="true" className="status-lamp lamp-live lamp-pulse" style={{ width: 6, height: 6 }} />
                Download started
              </div>
              <div
                className="text-xs font-mono-code truncate"
                style={{ color: 'var(--fg)' }}
                title={payload.fileName}
              >
                {payload.fileName}
              </div>
            </div>
            <button
              type="button"
              onClick={() => setPayload(null)}
              aria-label="Close quick start guide"
              className="rounded-lg p-1.5 hover:opacity-80 cursor-pointer shrink-0"
              style={{ color: 'var(--fg-muted)' }}
            >
              <X className="h-4 w-4" />
            </button>
          </div>

          <div
            className="rounded-lg border p-2.5 grid grid-cols-3 gap-2 text-center"
            style={{
              borderColor: 'var(--border)',
              background: 'color-mix(in srgb, var(--canvas-alt) 80%, transparent)',
            }}
          >
            {[
              { n: '1', label: 'Install app' },
              { n: '2', label: 'Connect 1 cloud' },
              { n: '3', label: 'Pair phone' },
            ].map((s) => (
              <div key={s.n} className="space-y-0.5">
                <div
                  className="mx-auto flex h-5 w-5 items-center justify-center rounded-full text-[10px] font-bold"
                  style={{ background: 'var(--primary)', color: 'var(--primary-fg)' }}
                >
                  {s.n}
                </div>
                <div className="text-[10.5px] font-medium leading-tight" style={{ color: 'var(--fg-muted)' }}>
                  {s.label}
                </div>
              </div>
            ))}
          </div>

          <div className="flex flex-wrap items-center gap-2">
            <a
              href="#videos"
              onClick={() => {
                setPayload(null);
                void analytics.track('post_download_cta', 'engagement', 'watch_walkthrough');
              }}
              className="pressable inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 text-[11px] font-semibold"
              style={{ borderColor: 'var(--border)', background: 'var(--card)', color: 'var(--fg)' }}
            >
              <Play className="h-3 w-3" style={{ color: 'var(--primary)' }} /> Watch walkthrough
            </a>
            <a
              href="https://github.com/naborajs/CloudDrive"
              target="_blank"
              rel="noreferrer"
              onClick={() => void analytics.track('post_download_cta', 'engagement', 'star_github')}
              className="pressable inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-[11px] font-semibold"
              style={{ background: 'var(--primary)', color: 'var(--primary-fg)' }}
            >
              <Star className="h-3 w-3" /> Star on GitHub
            </a>
            <a
              href="#community"
              onClick={() => setPayload(null)}
              className="inline-flex items-center gap-1 text-[11px] font-medium hover:underline ml-auto"
              style={{ color: 'var(--fg-muted)' }}
            >
              <Users className="h-3 w-3" /> Contributors
            </a>
          </div>
        </motion.aside>
      )}
    </AnimatePresence>
  );
}
