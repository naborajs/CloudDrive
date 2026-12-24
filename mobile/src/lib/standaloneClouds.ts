import * as Crypto from 'expo-crypto';
import { sha256 } from '@noble/hashes/sha2.js';

export const GOOGLE_OAUTH_AUTH_URL = 'https://accounts.google.com/o/oauth2/v2/auth';
export const GOOGLE_OAUTH_TOKEN_URL = 'https://oauth2.googleapis.com/token';
export const GOOGLE_DRIVE_API_BASE = 'https://www.googleapis.com/drive/v3';
export const GOOGLE_DRIVE_SCOPE = 'https://www.googleapis.com/auth/drive.readonly';
export const GOOGLE_OAUTH_REDIRECT_URI = 'nsclouddrive://oauth/gdrive';

export const TERABOX_DEFAULT_BASE_URL = 'https://www.terabox.com';
export const TERABOX_APP_ID = '250528';
const TERABOX_USER_AGENT =
  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

export interface StandaloneGoogleSecret {
  kind: 'gdrive';
  clientId?: string;
  accessToken: string;
  refreshToken?: string;
  expiresAtMs?: number;
}

export interface StandaloneTeraBoxSecret {
  kind: 'terabox';
  cookie: string;
  jsToken?: string;
  baseUrl: string;
}

export interface StandaloneCloudVerifyResult {
  displayName: string;
  emailOrId?: string;
  totalBytes: number;
  usedBytes: number;
  resolvedBaseUrl?: string;
}

export interface StandaloneFileEntry {
  id: string;
  name: string;
  isDir: boolean;
  sizeBytes: number;
  modifiedUtc?: string;
  mimeType?: string;
  downloadUrl?: string;
}

function bytesToB64Url(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  const b64 = typeof btoa === 'function' ? btoa(binary) : Buffer.from(bytes).toString('base64');
  return b64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

export function generatePkceVerifier(): string {
  const bytes = Crypto.getRandomBytes(32);
  return bytesToB64Url(bytes);
}

export function generateOAuthState(): string {
  const bytes = Crypto.getRandomBytes(24);
  return bytesToB64Url(bytes);
}

export function derivePkceChallenge(verifier: string): string {
  if (!verifier || verifier.length < 43) {
    throw new Error('PKCE verifier must be at least 43 characters.');
  }
  const encoded = new TextEncoder().encode(verifier);
  return bytesToB64Url(sha256(encoded));
}

export function buildGoogleOAuthUrl(params: {
  clientId: string;
  redirectUri?: string;
  state: string;
  codeChallenge: string;
  scope?: string;
}): string {
  const clientId = params.clientId.trim();
  if (!clientId) {
    throw new Error('Enter your Google OAuth Client ID first.');
  }
  const redirectUri = (params.redirectUri || GOOGLE_OAUTH_REDIRECT_URI).trim();
  const qs = new URLSearchParams({
    client_id: clientId,
    redirect_uri: redirectUri,
    response_type: 'code',
    scope: params.scope || GOOGLE_DRIVE_SCOPE,
    access_type: 'offline',
    prompt: 'consent',
    state: params.state,
    code_challenge: params.codeChallenge,
    code_challenge_method: 'S256',
  });
  return `${GOOGLE_OAUTH_AUTH_URL}?${qs.toString()}`;
}

export async function exchangeGoogleOAuthCode(
  params: {
    clientId: string;
    code: string;
    codeVerifier: string;
    redirectUri?: string;
  },
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneGoogleSecret> {
  const body = new URLSearchParams({
    client_id: params.clientId.trim(),
    code: params.code.trim(),
    code_verifier: params.codeVerifier,
    redirect_uri: (params.redirectUri || GOOGLE_OAUTH_REDIRECT_URI).trim(),
    grant_type: 'authorization_code',
  });
  const resp = await fetchImpl(GOOGLE_OAUTH_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: body.toString(),
  });
  const data = (await resp.json().catch(() => null)) as Record<string, unknown> | null;
  if (!resp.ok || !data || typeof data.access_token !== 'string') {
    const errText =
      typeof data?.error_description === 'string'
        ? data.error_description
        : typeof data?.error === 'string'
          ? data.error
          : `Google token exchange failed (HTTP ${resp.status}).`;
    throw new Error(errText);
  }
  const expiresIn = typeof data.expires_in === 'number' ? data.expires_in : 3600;
  return {
    kind: 'gdrive',
    clientId: params.clientId.trim(),
    accessToken: data.access_token,
    ...(typeof data.refresh_token === 'string' ? { refreshToken: data.refresh_token } : {}),
    expiresAtMs: Date.now() + expiresIn * 1000,
  };
}

export async function refreshGoogleAccessToken(
  secret: StandaloneGoogleSecret,
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneGoogleSecret> {
  if (!secret.clientId || !secret.refreshToken) {
    return secret;
  }
  const body = new URLSearchParams({
    client_id: secret.clientId,
    refresh_token: secret.refreshToken,
    grant_type: 'refresh_token',
  });
  const resp = await fetchImpl(GOOGLE_OAUTH_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: body.toString(),
  });
  const data = (await resp.json().catch(() => null)) as Record<string, unknown> | null;
  if (!resp.ok || !data || typeof data.access_token !== 'string') {
    throw new Error('Google Drive session expired. Please sign in again.');
  }
  const expiresIn = typeof data.expires_in === 'number' ? data.expires_in : 3600;
  return {
    ...secret,
    accessToken: data.access_token,
    expiresAtMs: Date.now() + expiresIn * 1000,
  };
}

export async function verifyGoogleDriveToken(
  accessToken: string,
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneCloudVerifyResult> {
  const clean = accessToken.trim();
  if (!clean) {
    throw new Error('Google Drive access token cannot be empty.');
  }
  const resp = await fetchImpl(
    `${GOOGLE_DRIVE_API_BASE}/about?fields=user(displayName,emailAddress),storageQuota(limit,usage)`,
    {
      headers: {
        Authorization: `Bearer ${clean}`,
        Accept: 'application/json',
      },
    }
  );
  const data = (await resp.json().catch(() => null)) as {
    user?: { displayName?: string; emailAddress?: string };
    storageQuota?: { limit?: string; usage?: string };
    error?: { message?: string };
  } | null;
  if (!resp.ok || !data?.user) {
    throw new Error(data?.error?.message || `Google Drive verification failed (HTTP ${resp.status}).`);
  }
  const totalBytes = Number(data.storageQuota?.limit || 0);
  const usedBytes = Number(data.storageQuota?.usage || 0);
  const displayName = data.user.displayName || data.user.emailAddress || 'Google Drive';
  return {
    displayName,
    emailOrId: data.user.emailAddress,
    totalBytes: Number.isFinite(totalBytes) ? totalBytes : 0,
    usedBytes: Number.isFinite(usedBytes) ? usedBytes : 0,
  };
}

export async function listGoogleDriveFiles(
  accessToken: string,
  folderId = 'root',
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneFileEntry[]> {
  const safeParent = /^[A-Za-z0-9_-]{1,128}$/.test(folderId) ? folderId : 'root';
  const q = encodeURIComponent(`'${safeParent}' in parents and trashed = false`);
  const fields = encodeURIComponent('files(id,name,mimeType,size,modifiedTime)');
  const resp = await fetchImpl(
    `${GOOGLE_DRIVE_API_BASE}/files?q=${q}&pageSize=100&orderBy=folder,name&fields=${fields}`,
    {
      headers: {
        Authorization: `Bearer ${accessToken}`,
        Accept: 'application/json',
      },
    }
  );
  const data = (await resp.json().catch(() => null)) as {
    files?: Array<{ id: string; name: string; mimeType?: string; size?: string; modifiedTime?: string }>;
    error?: { message?: string };
  } | null;
  if (!resp.ok || !Array.isArray(data?.files)) {
    throw new Error(data?.error?.message || `Could not list Google Drive files (HTTP ${resp.status}).`);
  }
  return data.files.map((f) => {
    const isDir = f.mimeType === 'application/vnd.google-apps.folder';
    return {
      id: f.id,
      name: f.name,
      isDir,
      sizeBytes: isDir ? 0 : Number(f.size || 0),
      modifiedUtc: f.modifiedTime,
      mimeType: f.mimeType,
      downloadUrl: isDir ? undefined : `${GOOGLE_DRIVE_API_BASE}/files/${encodeURIComponent(f.id)}?alt=media`,
    };
  });
}

export function formatTeraBoxCookieHeader(rawInput: string): string {
  const trimmed = String(rawInput ?? '').trim();
  if (!trimmed) return '';
  if (trimmed.toLowerCase().startsWith('cookie:')) {
    return trimmed.slice(7).trim();
  }
  if (trimmed.includes(';') || /^ndus=/i.test(trimmed)) {
    return trimmed;
  }
  return `ndus=${trimmed}`;
}

const ALLOWED_TERABOX_ROOT_DOMAINS = new Set(['terabox.com', '1024terabox.com', 'teraboxapp.com', 'freeterabox.com']);

export function resolveTeraBoxRegionalBaseUrl(currentBaseUrl: string, prefix: string): string {
  const cleanPfx = prefix.trim();
  if (!cleanPfx || !/^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$/.test(cleanPfx)) {
    return currentBaseUrl;
  }
  try {
    const u = new URL(currentBaseUrl);
    if (u.protocol !== 'https:') return TERABOX_DEFAULT_BASE_URL;
    const labels = u.hostname.split('.');
    if (labels.length >= 2) {
      const rootDomain = labels.slice(-2).join('.').toLowerCase();
      if (ALLOWED_TERABOX_ROOT_DOMAINS.has(rootDomain)) {
        return `https://${cleanPfx}.${rootDomain}`;
      }
    }
  } catch {
    // fallback
  }
  return TERABOX_DEFAULT_BASE_URL;
}

export function isAllowedDownloadHttpsUrl(url: string | undefined): boolean {
  if (!url) return false;
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

export function getTeraBoxRequestHeaders(cookie: string, baseUrl: string): Record<string, string> {
  return {
    Accept: 'application/json, text/plain, */*',
    'User-Agent': TERABOX_USER_AGENT,
    Referer: `${baseUrl.replace(/\/+$/, '')}/`,
    'X-Requested-With': 'XMLHttpRequest',
    Cookie: formatTeraBoxCookieHeader(cookie),
  };
}

export async function verifyTeraBoxSession(
  rawCookie: string,
  jsToken = '',
  baseUrlInput = TERABOX_DEFAULT_BASE_URL,
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneCloudVerifyResult> {
  const cookie = formatTeraBoxCookieHeader(rawCookie);
  if (!cookie) {
    throw new Error('Paste your TeraBox ndus cookie (or Cookie header) first.');
  }
  let baseUrl = baseUrlInput.trim().replace(/\/+$/, '') || TERABOX_DEFAULT_BASE_URL;
  const buildCheckUrl = (root: string) =>
    `${root}/api/check/login?app_id=${TERABOX_APP_ID}&channel=dubox&clienttype=0` +
    (jsToken.trim() ? `&jsToken=${encodeURIComponent(jsToken.trim())}` : '');

  let resp = await fetchImpl(buildCheckUrl(baseUrl), {
    headers: getTeraBoxRequestHeaders(cookie, baseUrl),
  });
  let data = (await resp.json().catch(() => null)) as Record<string, unknown> | null;
  const prefix = resp.headers?.get?.('url-domain-prefix') || resp.headers?.get?.('Url-Domain-Prefix') || '';

  if ((!data || Number(data.errno) === -6) && prefix) {
    const switched = resolveTeraBoxRegionalBaseUrl(baseUrl, prefix);
    if (switched !== baseUrl) {
      baseUrl = switched;
      resp = await fetchImpl(buildCheckUrl(baseUrl), {
        headers: getTeraBoxRequestHeaders(cookie, baseUrl),
      });
      data = (await resp.json().catch(() => null)) as Record<string, unknown> | null;
    }
  }

  if (!resp.ok || !data || Number(data.errno) !== 0) {
    const errNo = data?.errno !== undefined ? ` (errno ${data.errno})` : ` (HTTP ${resp.status})`;
    throw new Error(`TeraBox session is invalid or expired${errNo}. Please sign in again and copy a fresh ndus cookie.`);
  }

  const displayName = String(data.username || data.user_name || data.uname || 'TeraBox');
  let totalBytes = 0;
  let usedBytes = 0;
  try {
    const qResp = await fetchImpl(`${baseUrl}/api/quota?checkexpire=1&checkfree=1`, {
      headers: getTeraBoxRequestHeaders(cookie, baseUrl),
    });
    const qData = (await qResp.json().catch(() => null)) as { total?: number; used?: number } | null;
    if (qData) {
      totalBytes = Number(qData.total || 0);
      usedBytes = Number(qData.used || 0);
    }
  } catch {
    // Non-fatal quota lookup failure
  }

  return {
    displayName,
    emailOrId: data.uk ? String(data.uk) : undefined,
    totalBytes: Number.isFinite(totalBytes) ? totalBytes : 0,
    usedBytes: Number.isFinite(usedBytes) ? usedBytes : 0,
    resolvedBaseUrl: baseUrl,
  };
}

export async function listTeraBoxFiles(
  secret: StandaloneTeraBoxSecret,
  dirPath = '/',
  fetchImpl: typeof fetch = fetch
): Promise<StandaloneFileEntry[]> {
  const baseUrl = (secret.baseUrl || TERABOX_DEFAULT_BASE_URL).replace(/\/+$/, '');
  const cleanDir = dirPath.startsWith('/') ? dirPath : `/${dirPath}`;
  const qs = new URLSearchParams({
    app_id: TERABOX_APP_ID,
    dir: cleanDir,
    num: '100',
    order: 'name',
    desc: '0',
    clienttype: '0',
    channel: 'dubox',
  });
  if (secret.jsToken?.trim()) {
    qs.set('jsToken', secret.jsToken.trim());
  }
  const resp = await fetchImpl(`${baseUrl}/api/list?${qs.toString()}`, {
    headers: getTeraBoxRequestHeaders(secret.cookie, baseUrl),
  });
  const data = (await resp.json().catch(() => null)) as {
    errno?: number;
    list?: Array<{
      fs_id?: number | string;
      server_filename?: string;
      path?: string;
      isdir?: number;
      size?: number;
      server_mtime?: number;
      dlink?: string;
    }>;
  } | null;
  if (!resp.ok || !data || Number(data.errno) !== 0 || !Array.isArray(data.list)) {
    throw new Error(`Could not list TeraBox folder (errno ${data?.errno ?? resp.status}).`);
  }
  return data.list.map((item) => {
    const isDir = Number(item.isdir) === 1;
    const mtime = Number(item.server_mtime || 0);
    return {
      id: String(item.path || item.fs_id || item.server_filename || ''),
      name: String(item.server_filename || 'Untitled'),
      isDir,
      sizeBytes: isDir ? 0 : Number(item.size || 0),
      modifiedUtc: mtime > 0 ? new Date(mtime * 1000).toISOString() : undefined,
      downloadUrl: isDir ? undefined : item.dlink,
    };
  });
}
