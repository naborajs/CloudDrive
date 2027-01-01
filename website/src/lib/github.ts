import { FALLBACK_RELEASE, type ReleaseAssetInfo, type ReleaseInfo } from '../data/fallbackRelease';

const CACHE_KEY = 'nscd_gh_releases_v2';
const CACHE_TTL_MS = 10 * 60 * 1000;

interface GhAsset {
  name: string;
  browser_download_url: string;
  size: number;
  download_count: number;
}

interface GhRelease {
  tag_name: string;
  name: string;
  published_at: string;
  html_url: string;
  body: string;
  draft: boolean;
  prerelease: boolean;
  zipball_url?: string;
  tarball_url?: string;
  assets: GhAsset[];
}

function classifyAsset(name: string): Pick<ReleaseAssetInfo, 'kind' | 'label' | 'platform' | 'description'> {
  const lower = name.toLowerCase();
  if (lower.endsWith('.sha256')) {
    return { kind: 'checksum', label: 'SHA-256 Checksum', platform: 'Checksum', description: 'Cryptographic integrity hash.' };
  }
  if (lower.includes('windows') && lower.endsWith('.zip')) {
    return {
      kind: 'win_zip',
      label: 'Windows Portable ZIP',
      platform: 'Windows x64',
      description: 'Desktop WPF app + pure-C# 24/7 daemon + built-in TeraBoxWebDavBridge.',
    };
  }
  if (lower.endsWith('.exe')) {
    return {
      kind: 'win_exe',
      label: 'Windows Launcher EXE',
      platform: 'Windows x64',
      description: '64-bit native .NET 4.8 launcher & 24/7 tray/watchdog/webhook daemon.',
    };
  }
  if (lower.includes('linux') && lower.endsWith('.tar.gz')) {
    return {
      kind: 'linux_tar',
      label: 'Linux CLI + Web UI',
      platform: 'Linux x64',
      description: 'Headless pwsh CLI, FUSE 3 mounts, systemd user units & local Python Web UI.',
    };
  }
  if (lower.endsWith('.apk')) {
    return {
      kind: 'android_apk',
      label: 'Android Companion APK',
      platform: 'Android',
      description: 'Signed arm64-v8a companion app: QR pairing, standalone E2EE clouds & P2P.',
    };
  }
  return { kind: 'other', label: name, platform: 'Other', description: 'Release artifact.' };
}

function mapRelease(raw: GhRelease): ReleaseInfo {
  const checksumMap = new Map<string, string>();
  for (const a of raw.assets) {
    if (a.name.toLowerCase().endsWith('.sha256')) {
      checksumMap.set(a.name.slice(0, -7), a.browser_download_url);
    }
  }
  const binaryOrder: Record<string, number> = { win_zip: 0, win_exe: 1, linux_tar: 2, android_apk: 3, other: 4 };
  const assets: ReleaseAssetInfo[] = raw.assets
    .filter((a) => !a.name.toLowerCase().endsWith('.sha256'))
    .map((a) => {
      const meta = classifyAsset(a.name);
      return {
        name: a.name,
        ...meta,
        downloadUrl: a.browser_download_url,
        sizeBytes: a.size,
        downloadCount: a.download_count,
        sha256Url: checksumMap.get(a.name),
      };
    })
    .sort((a, b) => (binaryOrder[a.kind] ?? 9) - (binaryOrder[b.kind] ?? 9));

  return {
    tagName: raw.tag_name,
    version: raw.tag_name.replace(/^v/, ''),
    name: raw.name || `NS Cloud Drive ${raw.tag_name}`,
    publishedAt: raw.published_at,
    htmlUrl: raw.html_url,
    body: raw.body || '',
    zipballUrl: raw.zipball_url || `https://github.com/naborajs/CloudDrive/archive/refs/tags/${encodeURIComponent(raw.tag_name)}.zip`,
    tarballUrl: raw.tarball_url || `https://github.com/naborajs/CloudDrive/archive/refs/tags/${encodeURIComponent(raw.tag_name)}.tar.gz`,
    assets,
  };
}

export async function fetchReleases(): Promise<{ latest: ReleaseInfo; history: ReleaseInfo[]; live: boolean }> {
  try {
    const cachedRaw = localStorage.getItem(CACHE_KEY);
    if (cachedRaw) {
      const cached = JSON.parse(cachedRaw) as { at: number; data: ReleaseInfo[] };
      if (Date.now() - cached.at < CACHE_TTL_MS && Array.isArray(cached.data) && cached.data.length > 0) {
        return { latest: cached.data[0], history: cached.data.slice(0, 15), live: true };
      }
    }
  } catch {
    // Ignore storage read issues
  }

  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 7000);
  try {
    const res = await fetch('https://api.github.com/repos/naborajs/CloudDrive/releases?per_page=15', {
      headers: { Accept: 'application/vnd.github+json' },
      signal: controller.signal,
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const list = (await res.json()) as GhRelease[];
    const mapped = list.filter((r) => !r.draft && !r.prerelease).map(mapRelease);
    if (mapped.length === 0) throw new Error('No published releases');
    try {
      localStorage.setItem(CACHE_KEY, JSON.stringify({ at: Date.now(), data: mapped }));
    } catch {
      // Ignore quota errors
    }
    return { latest: mapped[0], history: mapped.slice(0, 15), live: true };
  } catch {
    return { latest: FALLBACK_RELEASE, history: [FALLBACK_RELEASE], live: false };
  } finally {
    window.clearTimeout(timer);
  }
}

export function detectUserOs(): 'windows' | 'linux' | 'android' | 'other' {
  if (typeof navigator === 'undefined') return 'windows';
  const ua = navigator.userAgent.toLowerCase();
  if (ua.includes('android')) return 'android';
  if (ua.includes('win')) return 'windows';
  if (ua.includes('linux')) return 'linux';
  return 'other';
}
