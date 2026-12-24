import { createAudioPlayer } from 'expo-audio';

export type SoundEffect = 'tap' | 'success' | 'lock' | 'error';

const SFX_SOURCES: Record<SoundEffect, number> = {
  tap: require('../../assets/sfx/tap.wav'),
  success: require('../../assets/sfx/success.wav'),
  lock: require('../../assets/sfx/lock.wav'),
  error: require('../../assets/sfx/error.wav'),
};

let soundEnabled = true;

export function setSoundEffectsEnabled(enabled: boolean): void {
  soundEnabled = enabled;
}

export function playSfx(effect: SoundEffect): void {
  if (!soundEnabled) return;
  try {
    const player = createAudioPlayer(SFX_SOURCES[effect]);
    player.volume = effect === 'tap' ? 0.35 : 0.48;
    player.play();
    setTimeout(() => {
      try {
        player.remove();
      } catch {
        // Already disposed
      }
    }, 650);
  } catch {
    // Graceful no-op on environments without audio output
  }
}
