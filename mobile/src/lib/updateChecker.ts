export interface UpdateCheckResult {
  hasUpdate: boolean;
  currentVersion: string;
  latestVersion: string;
  releaseUrl: string;
  expectedSha256?: string;
}

const DEFAULT_RELEASE_API = 'https://api.github.com/repos/naborajs/CloudDrive/releases/latest';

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
  // SemVer 2.0.0: stable (no prerelease) has higher precedence than prerelease.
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

export async function checkForAppUpdate(
  currentVersion: string,
  fetchImpl: typeof fetch = fetch,
  apiUrl: string = DEFAULT_RELEASE_API,
  timeoutMs = 10000
): Promise<UpdateCheckResult> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const resp = await fetchImpl(apiUrl, {
      headers: { Accept: 'application/vnd.github+json' },
      signal: controller.signal,
    });
    if (!resp.ok) {
      throw new Error(`Update check failed (HTTP ${resp.status})`);
    }
    const data = (await resp.json()) as {
      tag_name?: string;
      html_url?: string;
      body?: string;
    };
    const latest = String(data.tag_name ?? currentVersion).replace(/^v/i, '');
    const shaMatch = typeof data.body === 'string' ? data.body.match(/sha256[:\s]+([0-9a-f]{64})/i) : null;
    return {
      hasUpdate: compareSemver(latest, currentVersion) > 0,
      currentVersion,
      latestVersion: latest,
      releaseUrl: String(data.html_url ?? 'https://github.com/naborajs/CloudDrive/releases'),
      ...(shaMatch ? { expectedSha256: shaMatch[1].toLowerCase() } : {}),
    };
  } finally {
    clearTimeout(timer);
  }
}
