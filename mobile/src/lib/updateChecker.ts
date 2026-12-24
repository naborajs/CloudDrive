export interface ReleaseAssetInfo {
  name: string;
  browser_download_url: string;
  size?: number;
}

export interface UpdateCheckResult {
  hasUpdate: boolean;
  currentVersion: string;
  latestVersion: string;
  releaseUrl: string;
  apkName?: string;
  apkUrl?: string;
  apkSizeBytes?: number;
  sha256Url?: string;
  expectedSha256?: string;
}

const DEFAULT_RELEASE_API = 'https://api.github.com/repos/naborajs/CloudDrive/releases/latest';
const ALLOWED_HOSTS = new Set([
  'api.github.com',
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
]);

export function isTrustedReleaseUrl(url: string | undefined): boolean {
  if (!url) return false;
  try {
    const u = new URL(url.trim());
    return u.protocol === 'https:' && ALLOWED_HOSTS.has(u.hostname.toLowerCase());
  } catch {
    return false;
  }
}

export function compareSemver(a: string, b: string): number {
  const splitVer = (raw: string) => {
    const clean = raw.trim().replace(/^v/i, '').split('+')[0];
    const dash = clean.indexOf('-');
    const coreStr = dash === -1 ? clean : clean.slice(0, dash);
    const pre = dash === -1 ? [] : clean.slice(dash + 1).split('.');
    const core = coreStr.split('.').map((n) => parseInt(n, 10) || 0);
    return { core, pre };
  };
  const va = splitVer(a);
  const vb = splitVer(b);
  for (let i = 0; i < 3; i++) {
    const diff = (va.core[i] ?? 0) - (vb.core[i] ?? 0);
    if (diff !== 0) return diff > 0 ? 1 : -1;
  }
  if (va.pre.length === 0 && vb.pre.length === 0) return 0;
  if (va.pre.length === 0) return 1;
  if (vb.pre.length === 0) return -1;
  const maxLen = Math.max(va.pre.length, vb.pre.length);
  for (let i = 0; i < maxLen; i++) {
    const pa = va.pre[i];
    const pb = vb.pre[i];
    if (pa === undefined) return -1;
    if (pb === undefined) return 1;
    if (pa === pb) continue;
    const na = /^[0-9]+$/.test(pa);
    const nb = /^[0-9]+$/.test(pb);
    if (na && nb) return parseInt(pa, 10) > parseInt(pb, 10) ? 1 : -1;
    if (na) return -1;
    if (nb) return 1;
    return pa > pb ? 1 : -1;
  }
  return 0;
}

export function verifyDigestMatch(expectedHex: string | undefined, actualHex: string): boolean {
  if (!expectedHex || !/^[0-9a-f]{64}$/i.test(expectedHex)) return false;
  if (!/^[0-9a-f]{64}$/i.test(actualHex)) return false;
  const a = expectedHex.toLowerCase();
  const b = actualHex.toLowerCase();
  let mismatch = 0;
  for (let i = 0; i < 64; i++) {
    mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return mismatch === 0;
}

export function parseSha256Sidecar(text: string): string | undefined {
  const line = text.split(/\r?\n/).find((l) => l.trim().length > 0) ?? '';
  const m = line.match(/^\s*([0-9a-fA-F]{64})\b/);
  return m ? m[1].toLowerCase() : undefined;
}

export async function checkForAppUpdate(
  currentVersion: string,
  fetchImpl: typeof fetch = fetch,
  apiUrl: string = DEFAULT_RELEASE_API,
  timeoutMs = 10000,
  maxRetries = 3
): Promise<UpdateCheckResult> {
  if (!isTrustedReleaseUrl(apiUrl)) {
    throw new Error('Untrusted update API URL');
  }
  let lastErr: unknown = null;
  for (let attempt = 1; attempt <= maxRetries; attempt++) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const resp = await fetchImpl(apiUrl, {
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': `NSCloudDrive-Mobile/${currentVersion}`,
        },
        signal: controller.signal,
      });
      if (!resp.ok) {
        if ((resp.status === 429 || resp.status >= 500) && attempt < maxRetries) {
          throw new Error(`retry_http_${resp.status}`);
        }
        throw new Error(`Update check failed (HTTP ${resp.status})`);
      }
      const data = (await resp.json()) as {
        tag_name?: string;
        html_url?: string;
        body?: string;
        assets?: ReleaseAssetInfo[];
      };
      const latest = String(data.tag_name ?? currentVersion).replace(/^v/i, '');
      const assets = Array.isArray(data.assets) ? data.assets : [];
      const apkAsset = assets.find(
        (a) => typeof a?.name === 'string' && /\.apk$/i.test(a.name) && isTrustedReleaseUrl(a.browser_download_url)
      );
      const shaAsset = apkAsset
        ? assets.find(
            (a) =>
              typeof a?.name === 'string' &&
              a.name.toLowerCase() === `${apkAsset.name.toLowerCase()}.sha256` &&
              isTrustedReleaseUrl(a.browser_download_url)
          )
        : undefined;
      const escName = apkAsset ? apkAsset.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') : '';
      const shaMatch =
        apkAsset && typeof data.body === 'string'
          ? data.body.match(new RegExp(`([0-9a-f]{64})\\s+\\*?${escName}`, 'i'))
          : null;
      return {
        hasUpdate: compareSemver(latest, currentVersion) > 0,
        currentVersion,
        latestVersion: latest,
        releaseUrl: isTrustedReleaseUrl(data.html_url)
          ? String(data.html_url)
          : 'https://github.com/naborajs/CloudDrive/releases/latest',
        ...(apkAsset
          ? { apkName: apkAsset.name, apkUrl: apkAsset.browser_download_url, apkSizeBytes: apkAsset.size }
          : {}),
        ...(shaAsset ? { sha256Url: shaAsset.browser_download_url } : {}),
        ...(shaMatch ? { expectedSha256: shaMatch[1].toLowerCase() } : {}),
      };
    } catch (err) {
      lastErr = err;
      if (attempt < maxRetries) {
        await new Promise((r) => setTimeout(r, 350 * attempt * attempt));
        continue;
      }
    } finally {
      clearTimeout(timer);
    }
  }
  throw lastErr instanceof Error ? lastErr : new Error('Unable to check for updates');
}
