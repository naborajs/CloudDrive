import { FALLBACK_STATS, type PublicStats } from '../data/fallbackStats';

const STATS_ENDPOINT = 'https://api.naborajs.me/functions/v1/clouddrive-stats';
const CACHE_KEY = 'nscd_public_stats_v1';
const CACHE_TTL_MS = 5 * 60 * 1000;

export async function fetchPublicStats(): Promise<{ stats: PublicStats; live: boolean }> {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as { at: number; data: PublicStats };
      if (Date.now() - parsed.at < CACHE_TTL_MS && parsed.data?.binary_downloads_total >= 0) {
        return { stats: parsed.data, live: true };
      }
    }
  } catch {
    // Ignore storage issues
  }

  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 5000);
  try {
    const res = await fetch(STATS_ENDPOINT, { signal: controller.signal });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = (await res.json()) as PublicStats;
    if (!Number.isFinite(data.binary_downloads_total)) throw new Error('Malformed stats');
    try {
      localStorage.setItem(CACHE_KEY, JSON.stringify({ at: Date.now(), data }));
    } catch {
      // Ignore storage errors
    }
    return { stats: data, live: true };
  } catch {
    return { stats: FALLBACK_STATS, live: false };
  } finally {
    window.clearTimeout(timer);
  }
}

export function formatStatCount(n: number): string {
  if (!Number.isFinite(n) || n < 0) return '0';
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1).replace(/\.0$/, '')}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(1).replace(/\.0$/, '')}k`;
  return String(Math.floor(n));
}
