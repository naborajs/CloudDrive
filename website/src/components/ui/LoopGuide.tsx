import { AnimatePresence, motion } from 'framer-motion';

export type LoopPose =
  | 'welcome'
  | 'coding'
  | 'point-right'
  | 'thank-you'
  | 'star-repo'
  | 'contribute'
  | 'pull-request'
  | 'docs'
  | 'upload'
  | 'download'
  | 'backup'
  | 'nap'
  | 'oops'
  | 'bug-hunt';

interface LoopGuideProps {
  pose: LoopPose;
  title?: string;
  tip: string;
  href?: string;
  hrefLabel?: string;
  compact?: boolean;
  className?: string;
}

export function LoopGuide({
  pose,
  title,
  tip,
  href,
  hrefLabel,
  compact = false,
  className = '',
}: LoopGuideProps) {
  const imgSize = compact ? 'h-11 w-11' : 'h-14 w-14 sm:h-16 sm:w-16';

  return (
    <div
      className={`inline-flex items-center gap-3 rounded-xl border ${
        compact ? 'px-3 py-2' : 'px-3.5 py-2.5'
      } ${className}`}
      style={{
        borderColor: 'color-mix(in srgb, var(--primary) 22%, var(--border))',
        background: 'color-mix(in srgb, var(--card) 82%, transparent)',
        backdropFilter: 'blur(12px)',
      }}
    >
      <AnimatePresence mode="wait">
        <motion.img
          key={pose}
          src={`/media/mascot/loop/${pose}.webp`}
          alt={`Loop otter (${pose})`}
          width={64}
          height={64}
          loading="lazy"
          decoding="async"
          initial={{ opacity: 0, scale: 0.85, rotate: -6 }}
          animate={{ opacity: 1, scale: 1, rotate: 0 }}
          exit={{ opacity: 0, scale: 0.88, rotate: 5 }}
          whileHover={{ scale: 1.08, rotate: -3 }}
          transition={{ type: 'spring', stiffness: 360, damping: 24 }}
          className={`${imgSize} shrink-0 object-contain select-none`}
          style={{ filter: 'drop-shadow(0 4px 10px rgba(15, 23, 42, 0.14))' }}
        />
      </AnimatePresence>

      <div className="min-w-0 space-y-0.5">
        {title && (
          <div className="text-[11px] font-bold tracking-tight leading-tight" style={{ color: 'var(--fg)' }}>
            {title}
          </div>
        )}
        <AnimatePresence mode="wait">
          <motion.p
            key={`${pose}-${tip}`}
            initial={{ opacity: 0, y: 3 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -3 }}
            transition={{ duration: 0.18 }}
            className={`${compact ? 'text-[11px]' : 'text-xs'} leading-snug`}
            style={{ color: 'var(--fg-muted)' }}
          >
            {tip}
            {href && hrefLabel && (
              <>
                {' '}
                <a
                  href={href}
                  target="_blank"
                  rel="noreferrer"
                  className="font-semibold hover:underline whitespace-nowrap"
                  style={{ color: 'var(--primary)' }}
                >
                  {hrefLabel}
                </a>
              </>
            )}
          </motion.p>
        </AnimatePresence>
      </div>
    </div>
  );
}
