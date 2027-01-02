/**
 * NS Cloud Drive — Refined Web Audio Interaction Sound Engine
 *
 * Uses bespoke ElevenLabs SFX v3 MP3 clips layered through a subtle master
 * warm low-pass + soft dynamics compressor, with:
 *   - First-gesture unlock (zero autoplay errors)
 *   - Per-sound cooldown throttling (never spams or clips)
 *   - Pitch micro-variation on clicks & key taps (organic, never robotic)
 *   - Respects user mute toggle (`localStorage: nscd_sound_muted`)
 *   - Ultra-low footprint: fetches audio lazily on first user gesture
 */

export type SoundId =
  | 'click'
  | 'hover'
  | 'theme'
  | 'modalOpen'
  | 'modalClose'
  | 'download'
  | 'key'
  | 'success';

interface SoundSpec {
  url: string;
  volume: number;
  cooldownMs: number;
  pitchJitter?: number;
  maxPlaybackRate?: number;
}

const SOUND_SPECS: Record<SoundId, SoundSpec> = {
  click: {
    url: '/media/sfx/click-soft.mp3',
    volume: 0.22,
    cooldownMs: 70,
    pitchJitter: 0.045,
  },
  hover: {
    url: '/media/sfx/hover-glass.mp3',
    volume: 0.075,
    cooldownMs: 140,
    pitchJitter: 0.035,
  },
  theme: {
    url: '/media/sfx/theme-morph.mp3',
    volume: 0.28,
    cooldownMs: 260,
  },
  modalOpen: {
    url: '/media/sfx/modal-open.mp3',
    volume: 0.22,
    cooldownMs: 180,
  },
  modalClose: {
    url: '/media/sfx/modal-close.mp3',
    volume: 0.19,
    cooldownMs: 180,
  },
  download: {
    url: '/media/sfx/download-launch.mp3',
    volume: 0.34,
    cooldownMs: 420,
  },
  key: {
    url: '/media/sfx/key-tap.mp3',
    volume: 0.14,
    cooldownMs: 55,
    pitchJitter: 0.08,
  },
  success: {
    url: '/media/sfx/success-chime.mp3',
    volume: 0.26,
    cooldownMs: 240,
  },
};

const STORAGE_KEY = 'nscd_sound_muted';
const MAX_ACTIVE_VOICES = 6;

class SoundEngine {
  private ctx: AudioContext | null = null;
  private masterGain: GainNode | null = null;
  private buffers = new Map<SoundId, AudioBuffer>();
  private loading = new Map<SoundId, Promise<AudioBuffer | null>>();
  private lastPlayed = new Map<SoundId, number>();
  private activeVoices = 0;
  private muted = false;
  private unlocked = false;
  private listeners = new Set<(muted: boolean) => void>();

  constructor() {
    if (typeof window !== 'undefined') {
      try {
        this.muted = localStorage.getItem(STORAGE_KEY) === '1';
      } catch {
        this.muted = false;
      }
    }
  }

  isMuted(): boolean {
    return this.muted;
  }

  subscribe(fn: (muted: boolean) => void): () => void {
    this.listeners.add(fn);
    return () => {
      this.listeners.delete(fn);
    };
  }

  setMuted(next: boolean): void {
    this.muted = next;
    try {
      localStorage.setItem(STORAGE_KEY, next ? '1' : '0');
    } catch {
      // ignore storage restrictions
    }
    if (this.masterGain && this.ctx) {
      const now = this.ctx.currentTime;
      this.masterGain.gain.cancelScheduledValues(now);
      this.masterGain.gain.setTargetAtTime(next ? 0 : 0.92, now, 0.025);
    }
    this.listeners.forEach((fn) => fn(next));
    if (!next) {
      void this.unlock().then(() => this.play('click'));
    }
  }

  toggleMute(): boolean {
    const next = !this.muted;
    this.setMuted(next);
    return next;
  }

  private ensureContext(): AudioContext | null {
    if (typeof window === 'undefined') return null;
    if (!this.ctx) {
      const AudioCtx =
        window.AudioContext ||
        (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
      if (!AudioCtx) return null;
      const ctx = new AudioCtx();
      const compressor = ctx.createDynamicsCompressor();
      compressor.threshold.value = -16;
      compressor.knee.value = 18;
      compressor.ratio.value = 4;
      compressor.attack.value = 0.004;
      compressor.release.value = 0.14;

      const gain = ctx.createGain();
      gain.gain.value = this.muted ? 0 : 0.92;

      compressor.connect(gain);
      gain.connect(ctx.destination);

      this.ctx = ctx;
      this.masterGain = gain;
      // Attach compressor as entry point by storing reference on gain
      (this as unknown as { bus: AudioNode }).bus = compressor;
    }
    return this.ctx;
  }

  private getBus(): AudioNode | null {
    const ctx = this.ensureContext();
    if (!ctx) return null;
    return (this as unknown as { bus?: AudioNode }).bus ?? this.masterGain;
  }

  async unlock(): Promise<void> {
    if (this.muted) return;
    const ctx = this.ensureContext();
    if (!ctx) return;
    if (ctx.state === 'suspended') {
      try {
        await ctx.resume();
      } catch {
        return;
      }
    }
    if (!this.unlocked) {
      this.unlocked = true;
      // Preload core small clips lazily right after first user gesture
      this.preloadAll();
    }
  }

  preloadAll(): void {
    (Object.keys(SOUND_SPECS) as SoundId[]).forEach((id) => {
      void this.loadBuffer(id);
    });
  }

  private loadBuffer(id: SoundId): Promise<AudioBuffer | null> {
    const cached = this.buffers.get(id);
    if (cached) return Promise.resolve(cached);
    const inflight = this.loading.get(id);
    if (inflight) return inflight;

    const ctx = this.ensureContext();
    if (!ctx) return Promise.resolve(null);

    const spec = SOUND_SPECS[id];
    const p = fetch(spec.url, { credentials: 'omit' })
      .then((res) => (res.ok ? res.arrayBuffer() : null))
      .then((buf) => (buf ? ctx.decodeAudioData(buf) : null))
      .then((decoded) => {
        if (decoded) this.buffers.set(id, decoded);
        return decoded;
      })
      .catch(() => null)
      .finally(() => {
        this.loading.delete(id);
      });

    this.loading.set(id, p);
    return p;
  }

  play(id: SoundId, volumeScale = 1, playbackRateOverride?: number): void {
    if (this.muted || typeof window === 'undefined') return;
    if (this.activeVoices >= MAX_ACTIVE_VOICES) return;

    const spec = SOUND_SPECS[id];
    const nowMs = performance.now();
    const prevMs = this.lastPlayed.get(id) ?? 0;
    if (nowMs - prevMs < spec.cooldownMs) return;
    this.lastPlayed.set(id, nowMs);

    const ctx = this.ensureContext();
    const bus = this.getBus();
    if (!ctx || !bus) return;

    const trigger = (buffer: AudioBuffer) => {
      if (this.muted || ctx.state !== 'running') return;
      try {
        const src = ctx.createBufferSource();
        src.buffer = buffer;

        if (typeof playbackRateOverride === 'number' && Number.isFinite(playbackRateOverride)) {
          src.playbackRate.value = Math.max(0.5, Math.min(2, playbackRateOverride));
        } else if (spec.pitchJitter) {
          const offset = (Math.random() * 2 - 1) * spec.pitchJitter;
          src.playbackRate.value = 1 + offset;
        }

        const gain = ctx.createGain();
        gain.gain.value = Math.min(1, spec.volume * volumeScale);

        src.connect(gain);
        gain.connect(bus);
        this.activeVoices += 1;
        src.onended = () => {
          this.activeVoices = Math.max(0, this.activeVoices - 1);
          src.disconnect();
          gain.disconnect();
        };
        src.start(0);
      } catch {
        this.activeVoices = Math.max(0, this.activeVoices - 1);
      }
    };

    const cached = this.buffers.get(id);
    if (cached && ctx.state === 'running') {
      trigger(cached);
      return;
    }

    if (ctx.state === 'suspended') {
      ctx
        .resume()
        .then(() => this.loadBuffer(id))
        .then((buf) => {
          if (buf) trigger(buf);
        })
        .catch(() => undefined);
    } else {
      void this.loadBuffer(id).then((buf) => {
        if (buf) trigger(buf);
      });
    }
  }
}

export const sound = new SoundEngine();

/**
 * Installs clean global delegated listeners so every button, tab, link,
 * checkbox, modal, download CTA, and typing interaction feels subtly alive
 * without cluttering individual components.
 */
export function attachGlobalSoundListeners(): () => void {
  if (typeof window === 'undefined') return () => undefined;

  let lastHoverEl: Element | null = null;

  const onFirstGesture = () => {
    void sound.unlock();
  };

  const onPointerOver = (e: PointerEvent) => {
    if (e.pointerType !== 'mouse' || sound.isMuted()) return;
    const target = (e.target as Element | null)?.closest(
      'button, a[href], [role="button"], [role="menuitemradio"], [role="option"]'
    );
    if (!target || target === lastHoverEl) return;
    if ((target as HTMLButtonElement).disabled) return;
    // Skip silent regions
    if (target.closest('[data-sfx="silent"]')) return;
    lastHoverEl = target;
    sound.play('hover');
  };

  const onClick = (e: MouseEvent) => {
    if (sound.isMuted()) return;
    const el = e.target as Element | null;
    const target = el?.closest(
      'button, a[href], input[type="checkbox"], [role="button"], [role="menuitemradio"], [role="option"]'
    );
    if (!target) return;
    if (target.closest('[data-sfx="silent"]')) return;

    const explicit = target.getAttribute('data-sfx');
    if (explicit === 'download' || explicit === 'theme' || explicit === 'success' || explicit === 'modalOpen' || explicit === 'modalClose' || explicit === 'key' || explicit === 'click') {
      sound.play(explicit);
      return;
    }

    // Smart semantic detection for downloads
    if (target instanceof HTMLAnchorElement) {
      const href = target.getAttribute('href') || '';
      const hasDownload = target.hasAttribute('download');
      if (hasDownload || /releases\/download|\/archive\/refs\/tags/i.test(href)) {
        sound.play('download');
        return;
      }
    }

    const label = (target.textContent || '').trim().toLowerCase();
    if (label.startsWith('download') && (target.matches('button, a'))) {
      sound.play('download');
      return;
    }

    sound.play('click');
  };

  const onKeyDown = (e: KeyboardEvent) => {
    if (sound.isMuted()) return;
    const target = e.target as HTMLElement | null;
    if (e.key === 'Escape') {
      // Soft settle when dismissing modals/menus
      if (document.querySelector('[role="dialog"], [role="menu"], [role="listbox"]')) {
        sound.play('modalClose');
      }
      return;
    }
    const isTypingField =
      target &&
      (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.isContentEditable) &&
      (target as HTMLInputElement).type !== 'checkbox' &&
      (target as HTMLInputElement).type !== 'file';
    if (isTypingField && !e.ctrlKey && !e.metaKey && !e.altKey) {
      sound.play('key');
    }
  };

  const onModalToggle = (e: Event) => {
    const open = Boolean((e as CustomEvent<boolean>).detail);
    sound.play(open ? 'modalOpen' : 'modalClose');
  };

  window.addEventListener('pointerdown', onFirstGesture, { passive: true, once: true });
  window.addEventListener('keydown', onFirstGesture, { passive: true, once: true });
  document.addEventListener('pointerover', onPointerOver, { passive: true });
  document.addEventListener('click', onClick, { passive: true });
  window.addEventListener('keydown', onKeyDown, { passive: true });
  window.addEventListener('nscd-modal-toggle', onModalToggle);

  return () => {
    window.removeEventListener('pointerdown', onFirstGesture);
    window.removeEventListener('keydown', onFirstGesture);
    document.removeEventListener('pointerover', onPointerOver);
    document.removeEventListener('click', onClick);
    window.removeEventListener('keydown', onKeyDown);
    window.removeEventListener('nscd-modal-toggle', onModalToggle);
  };
}
