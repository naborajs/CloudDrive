import * as FileSystem from 'expo-file-system/legacy';
import * as IntentLauncher from 'expo-intent-launcher';
import { Platform } from 'react-native';

export const DOWNLOAD_CACHE_SUBDIR = 'nscd-downloads';
export const DEFAULT_MAX_CACHE_BYTES = 500 * 1024 * 1024; // 500 MB
export const CACHE_BUDGET_OPTIONS = [
  { label: '100 MB', bytes: 100 * 1024 * 1024 },
  { label: '250 MB', bytes: 250 * 1024 * 1024 },
  { label: '500 MB', bytes: 500 * 1024 * 1024 },
  { label: '1 GB', bytes: 1024 * 1024 * 1024 },
  { label: '2 GB', bytes: 2 * 1024 * 1024 * 1024 },
];

export interface CachedFileEntry {
  name: string;
  uri: string;
  sizeBytes: number;
  modificationTimeMs: number;
  mimeType: string;
}

export function getCacheDirUri(): string | null {
  if (!FileSystem.cacheDirectory) return null;
  return `${FileSystem.cacheDirectory}${DOWNLOAD_CACHE_SUBDIR}/`;
}

export function guessMimeType(fileName: string): string {
  const ext = (String(fileName || '').split('.').pop() || '').toLowerCase();
  const map: Record<string, string> = {
    jpg: 'image/jpeg',
    jpeg: 'image/jpeg',
    png: 'image/png',
    gif: 'image/gif',
    webp: 'image/webp',
    heic: 'image/heic',
    bmp: 'image/bmp',
    svg: 'image/svg+xml',
    mp4: 'video/mp4',
    mkv: 'video/x-matroska',
    mov: 'video/quicktime',
    avi: 'video/x-msvideo',
    webm: 'video/webm',
    m4v: 'video/x-m4v',
    mp3: 'audio/mpeg',
    wav: 'audio/wav',
    m4a: 'audio/mp4',
    flac: 'audio/flac',
    ogg: 'audio/ogg',
    aac: 'audio/aac',
    opus: 'audio/opus',
    pdf: 'application/pdf',
    txt: 'text/plain',
    md: 'text/markdown',
    json: 'application/json',
    csv: 'text/csv',
    zip: 'application/zip',
    rar: 'application/vnd.rar',
    '7z': 'application/x-7z-compressed',
    apk: 'application/vnd.android.package-archive',
    doc: 'application/msword',
    docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    xls: 'application/vnd.ms-excel',
    xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ppt: 'application/vnd.ms-powerpoint',
    pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  };
  return map[ext] ?? '*/*';
}

export async function listCachedFiles(): Promise<CachedFileEntry[]> {
  const dirUri = getCacheDirUri();
  if (!dirUri) return [];
  try {
    const info = await FileSystem.getInfoAsync(dirUri);
    if (!info.exists) return [];
    const names = await FileSystem.readDirectoryAsync(dirUri);
    const out: CachedFileEntry[] = [];
    for (const name of names) {
      const uri = `${dirUri}${name}`;
      try {
        const fi = await FileSystem.getInfoAsync(uri);
        if (fi.exists && !fi.isDirectory) {
          const modSec = typeof fi.modificationTime === 'number' ? fi.modificationTime : 0;
          out.push({
            name,
            uri,
            sizeBytes: typeof fi.size === 'number' ? fi.size : 0,
            modificationTimeMs: modSec > 1e12 ? modSec : modSec * 1000,
            mimeType: guessMimeType(name),
          });
        }
      } catch {
        // skip unreadable entry
      }
    }
    return out.sort((a, b) => b.modificationTimeMs - a.modificationTimeMs);
  } catch {
    return [];
  }
}

export function selectLruEvictions(entries: CachedFileEntry[], maxBytes: number): CachedFileEntry[] {
  const total = entries.reduce((sum, e) => sum + e.sizeBytes, 0);
  if (total <= maxBytes) return [];
  const oldestFirst = [...entries].sort((a, b) => a.modificationTimeMs - b.modificationTimeMs);
  let remaining = total;
  const victims: CachedFileEntry[] = [];
  for (const item of oldestFirst) {
    if (remaining <= maxBytes) break;
    victims.push(item);
    remaining -= item.sizeBytes;
  }
  return victims;
}

export async function enforceCacheBudget(maxBytes: number = DEFAULT_MAX_CACHE_BYTES): Promise<{ evictedCount: number; freedBytes: number; remainingBytes: number }> {
  const entries = await listCachedFiles();
  const victims = selectLruEvictions(entries, maxBytes);
  let freedBytes = 0;
  let evictedCount = 0;
  for (const v of victims) {
    try {
      await FileSystem.deleteAsync(v.uri, { idempotent: true });
      freedBytes += v.sizeBytes;
      evictedCount += 1;
    } catch {
      // non-fatal
    }
  }
  const total = entries.reduce((sum, e) => sum + e.sizeBytes, 0);
  return { evictedCount, freedBytes, remainingBytes: Math.max(0, total - freedBytes) };
}

export async function deleteCachedFile(uri: string): Promise<void> {
  await FileSystem.deleteAsync(uri, { idempotent: true });
}

export async function clearAllCachedFiles(): Promise<number> {
  const entries = await listCachedFiles();
  const total = entries.reduce((s, e) => s + e.sizeBytes, 0);
  const dirUri = getCacheDirUri();
  if (dirUri) {
    await FileSystem.deleteAsync(dirUri, { idempotent: true });
  }
  return total;
}

export async function openLocalFileNative(uri: string, fileName: string): Promise<{ ok: boolean; error?: string }> {
  try {
    if (Platform.OS === 'android') {
      const contentUri = uri.startsWith('content://') ? uri : await FileSystem.getContentUriAsync(uri);
      const mime = guessMimeType(fileName);
      await IntentLauncher.startActivityAsync('android.intent.action.VIEW', {
        data: contentUri,
        flags: 1, // FLAG_GRANT_READ_URI_PERMISSION
        type: mime,
      });
      return { ok: true };
    }
    return { ok: false, error: 'Native viewer is supported on Android devices.' };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : 'No compatible app found to open this file.',
    };
  }
}
