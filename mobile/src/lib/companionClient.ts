import { normalizeEndpoint, PairingMode } from './pairing';
import { sha256Hex } from './pairingCrypto';

export interface CompanionDrive {
  id: string;
  provider: string;
  name: string;
  totalBytes: number;
  usedBytes: number;
  freeBytes: number;
  online: boolean;
}

export interface CompanionFileEntry {
  name: string;
  isDir: boolean;
  sizeBytes: number;
  modifiedUtc: string;
}

export interface CompanionTransfer {
  id: string;
  status: string;
  fileName?: string;
  destinationPath?: string;
  sizeBytes?: number;
  percentage?: number;
  sha256?: string;
}

export interface CompanionStats {
  bytesSent: number;
  bytesReceived: number;
  cacheBytes: number;
  totalStorageBytes: number;
  freeStorageBytes: number;
  pairedDeviceCount: number;
  activeShareCount: number;
}

export interface CompanionBackupItem {
  driveId: string;
  driveName: string;
  provider: string;
  name: string;
  path: string;
  sizeBytes: number;
  modifiedUtc: string;
  online: boolean;
}

export interface CompanionBackupsResponse {
  folder: string;
  totalCount: number;
  totalBytes: number;
  onlineTargets: number;
  items: CompanionBackupItem[];
}

export interface CompanionSecurityStatus {
  canaryTripwireActive: boolean;
  rateLimitingActive: boolean;
  canaryHits: number;
  activeBlockedIps: number;
  recentEventCount: number;
  zeroEmbeddedSecrets: boolean;
}

export function friendlyNetworkError(err: unknown, context: 'probe' | 'request' = 'request'): string {
  const raw = err instanceof Error ? err.message : String(err ?? '');
  const lower = raw.toLowerCase();
  if (
    lower.includes('fetch request has been canceled') ||
    lower.includes('fetch request has been cancelled') ||
    lower.includes('aborted') ||
    lower.includes('abort') ||
    lower.includes('timed out') ||
    lower.includes('timeout')
  ) {
    return context === 'probe'
      ? 'PC timed out on the current address — checking Wi-Fi automatically.'
      : 'Request timed out while contacting your PC. Please try again.';
  }
  if (lower.includes('network request failed') || lower.includes('econnrefused') || lower.includes('connection refused')) {
    return 'PC address refused connection (port or IP may have changed).';
  }
  if (lower.includes('unauthorized') || lower.includes('revoked')) {
    return 'This phone was revoked on the PC. Please pair again.';
  }
  return raw || 'Could not reach PC.';
}

export interface HandshakeRequest {
  pairingId: string;
  clientPubKey: string;
  pin?: string;
  qrChallenge?: string;
  deviceName: string;
  mode: PairingMode;
}

export interface CodeHandshakeRequest {
  pairingCode: string;
  clientPubKey: string;
  deviceName: string;
  mode: PairingMode;
}

export interface RelayResolveResult {
  pairingId: string;
  serverPubKey: string;
  endpoints: string[];
  pcName: string;
  expiresAt: string;
}

export interface CompanionClientOptions {
  endpoint: string;
  bearerToken?: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
}

const DEFAULT_PAIR_RELAY_URL = 'https://api.naborajs.me/functions/v1/clouddrive-pair';

export async function resolvePairingCodeViaRelay(
  pairingCode: string,
  fetchImpl: typeof fetch = fetch,
  relayUrl: string = DEFAULT_PAIR_RELAY_URL,
  timeoutMs = 10000
): Promise<RelayResolveResult> {
  const cleanCode = pairingCode.replace(/[^A-Za-z]/g, '').toUpperCase();
  if (cleanCode.length !== 8) {
    throw new Error('Pairing code must be 8 letters (excluding I and O).');
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const codeHash = sha256Hex(`nscd-pair-code:${cleanCode}`);
    const resp = await fetchImpl(relayUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify({ action: 'resolve', codeHash }),
      signal: controller.signal,
    });
    let data: Record<string, unknown> | null = null;
    try {
      data = (await resp.json()) as Record<string, unknown>;
    } catch {
      data = null;
    }
    if (!resp.ok || !data?.ok) {
      const msg = typeof data?.error === 'string' ? data.error : `Pairing lookup failed (HTTP ${resp.status}).`;
      throw new Error(msg);
    }
    const endpoints = Array.isArray(data.endpoints)
      ? data.endpoints.filter((e): e is string => typeof e === 'string' && /^https?:\/\//i.test(e))
      : [];
    if (endpoints.length === 0) {
      throw new Error('No reachable PC endpoint was registered for that code.');
    }
    return {
      pairingId: String(data.pairingId || ''),
      serverPubKey: String(data.serverPubKey || ''),
      endpoints,
      pcName: String(data.pcName || 'Desktop PC'),
      expiresAt: String(data.expiresAt || ''),
    };
  } finally {
    clearTimeout(timer);
  }
}

export type EndpointTransport = 'LAN' | 'Tailscale' | 'Tunnel' | 'Offline';

export function classifyEndpointTransport(endpoint: string): EndpointTransport {
  const clean = String(endpoint || '').trim().toLowerCase();
  if (!clean) return 'Offline';
  if (clean.startsWith('https://')) return 'Tunnel';
  try {
    const match = clean.match(/^https?:\/\/(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?::|\/|$)/);
    if (match) {
      const a = Number(match[1]);
      const b = Number(match[2]);
      if (a === 100 && b >= 64 && b <= 127) return 'Tailscale';
      return 'LAN';
    }
  } catch {
    // ignore
  }
  return clean.startsWith('http://') ? 'LAN' : 'Offline';
}

export async function resolveBestEndpoint(
  endpoints: string[],
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 6000
): Promise<{ endpoint: string; pcName: string; endpoints: string[]; transport: EndpointTransport }> {
  const unique = Array.from(
    new Set(endpoints.map((e) => normalizeEndpoint(e)).filter((e) => /^https?:\/\//i.test(e)))
  );
  if (unique.length === 0) {
    throw new Error('No saved PC endpoints.');
  }
  const probeOnce = async (ep: string) => {
    const client = new CompanionApiClient({ endpoint: ep, fetchImpl, timeoutMs });
    const h = await client.health();
    if (!h.ok) throw new Error('unhealthy');
    return {
      endpoint: ep,
      pcName: h.pcName || 'Desktop PC',
      endpoints:
        Array.isArray(h.endpoints) && h.endpoints.length > 0
          ? Array.from(
              new Set(
                h.endpoints
                  .filter((e): e is string => typeof e === 'string' && /^https?:\/\//i.test(e.trim()))
                  .map((e) => normalizeEndpoint(e))
              )
            )
          : unique,
      transport: classifyEndpointTransport(ep),
    };
  };
  const rank: Record<EndpointTransport, number> = { LAN: 0, Tailscale: 1, Tunnel: 2, Offline: 9 };
  const attempt = async () => {
    const results = await Promise.allSettled(unique.map((ep) => probeOnce(ep)));
    const ok = results
      .filter((r): r is PromiseFulfilledResult<{ endpoint: string; pcName: string; endpoints: string[]; transport: EndpointTransport }> => r.status === 'fulfilled')
      .map((r) => r.value)
      .sort((a, b) => rank[a.transport] - rank[b.transport]);
    if (ok.length > 0) return ok[0];
    const firstErr = results.find((r): r is PromiseRejectedResult => r.status === 'rejected');
    throw new Error(friendlyNetworkError(firstErr?.reason, 'probe'));
  };
  try {
    return await attempt();
  } catch (first) {
    // One short retry helps when Android wakes Wi-Fi just after foregrounding.
    await new Promise((r) => setTimeout(r, 600));
    try {
      return await attempt();
    } catch {
      throw first instanceof Error ? first : new Error(friendlyNetworkError(first, 'probe'));
    }
  }
}

export async function findReachableEndpoint(
  endpoints: string[],
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 4500
): Promise<{ endpoint: string; pcName: string }> {
  let lastErr = 'No reachable endpoint found.';
  for (const ep of endpoints) {
    const client = new CompanionApiClient({ endpoint: ep, fetchImpl, timeoutMs });
    try {
      const h = await client.health();
      if (h.ok) {
        return { endpoint: normalizeEndpoint(ep), pcName: h.pcName || 'Desktop PC' };
      }
    } catch (err) {
      lastErr = err instanceof Error ? err.message : String(err);
    }
  }
  throw new Error(
    `Could not reach your PC (${endpoints.join(', ')}). Make sure your phone and PC are on the same Wi-Fi (or Tailscale) and Windows Firewall allows Python. (${lastErr})`
  );
}

export class CompanionApiClient {
  private readonly baseUrl: string;
  private readonly bearerToken?: string;
  private readonly fetchImpl: typeof fetch;
  private readonly timeoutMs: number;

  constructor(opts: CompanionClientOptions) {
    this.baseUrl = normalizeEndpoint(opts.endpoint);
    this.bearerToken = opts.bearerToken;
    this.fetchImpl = opts.fetchImpl ?? fetch;
    this.timeoutMs = opts.timeoutMs ?? 15000;
  }

  private async requestJson<T>(path: string, init: RequestInit = {}): Promise<T> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    const headers: Record<string, string> = {
      Accept: 'application/json',
      ...(init.headers as Record<string, string> | undefined),
    };
    if (this.bearerToken) {
      headers.Authorization = `Bearer ${this.bearerToken}`;
    }
    try {
      const resp = await this.fetchImpl(`${this.baseUrl}${path}`, {
        ...init,
        headers,
        signal: controller.signal,
      });
      let data: unknown = null;
      try {
        data = await resp.json();
      } catch {
        data = null;
      }
      if (!resp.ok) {
        const errObj = data && typeof data === 'object' ? (data as { error?: unknown }) : null;
        const msg = (errObj && typeof errObj.error === 'string' ? errObj.error : null) ?? `HTTP ${resp.status}`;
        throw new Error(msg);
      }
      return data as T;
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err ?? '');
      if (
        msg.toLowerCase().includes('fetch request has been cancel') ||
        msg.toLowerCase().includes('aborted')
      ) {
        throw new Error(friendlyNetworkError(err));
      }
      throw err;
    } finally {
      clearTimeout(timer);
    }
  }

  health(): Promise<{
    ok: boolean;
    protocol: string;
    pcName?: string;
    fullAccess?: boolean;
    cryptoAvailable: boolean;
    endpoints?: string[];
    tunnelUrl?: string;
    canControlDrives?: boolean;
  }> {
    return this.requestJson('/api/v1/health');
  }

  handshake(payload: HandshakeRequest): Promise<{ status: string; pairingId: string; mode: PairingMode }> {
    return this.requestJson('/api/v1/pair/handshake', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
  }

  handshakeByCode(
    payload: CodeHandshakeRequest
  ): Promise<{ status: string; pairingId: string; mode: PairingMode; serverPubKey: string; endpoints: string[] }> {
    return this.requestJson('/api/v1/pair/code', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
  }

  pairingStatus(pairingId: string): Promise<{ status: string; envelope?: { nonce: string; ciphertext: string; purpose?: string } }> {
    return this.requestJson(`/api/v1/pair/status/${encodeURIComponent(pairingId)}`);
  }

  syncAccounts(): Promise<{ envelope: { nonce: string; ciphertext: string; purpose?: string } }> {
    return this.requestJson('/api/v1/sync/accounts', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: '{}',
    });
  }

  selfRevoke(): Promise<{ ok: boolean; revoked: string }> {
    return this.requestJson('/api/v1/devices/self/revoke', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: '{}',
    });
  }

  clearCache(scope: 'pc' | 'server' = 'pc'): Promise<{ ok: boolean; scope: string; clearedBytes: number }> {
    return this.requestJson('/api/v1/cache/clear', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ scope }),
    });
  }

  stats(): Promise<CompanionStats> {
    return this.requestJson('/api/v1/stats');
  }

  listDrives(): Promise<{ drives: CompanionDrive[] }> {
    return this.requestJson('/api/v1/drives');
  }

  listFiles(driveId: string, relPath = ''): Promise<{ drive: string; path: string; entries: CompanionFileEntry[] }> {
    const qs = `drive=${encodeURIComponent(driveId)}&path=${encodeURIComponent(relPath)}`;
    return this.requestJson(`/api/v1/files?${qs}`);
  }

  controlDrive(
    driveId: string,
    action: 'connect' | 'disconnect' | 'pause' | 'resume'
  ): Promise<{ ok: boolean; commandId: string; driveId: string; action: string; status: string }> {
    return this.requestJson(`/api/v1/drives/${encodeURIComponent(driveId)}/control`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action }),
    });
  }

  listTransfers(): Promise<{ transfers: CompanionTransfer[] }> {
    return this.requestJson('/api/v1/transfers');
  }

  listBackups(folder = 'MobileBackups'): Promise<CompanionBackupsResponse> {
    return this.requestJson(`/api/v1/backups?folder=${encodeURIComponent(folder)}`);
  }

  deleteFile(driveId: string, relPath: string): Promise<{ ok: boolean; deleted: string; kind: string }> {
    return this.requestJson('/api/v1/files/delete', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ drive: driveId, path: relPath }),
    });
  }

  moveOrCopyFile(opts: {
    srcDrive: string;
    srcPath: string;
    dstDrive: string;
    dstPath: string;
    copyOnly?: boolean;
  }): Promise<{
    ok: boolean;
    moved: boolean;
    copied: boolean;
    sizeBytes: number;
    sha256?: string;
    dstDrive: string;
    dstPath: string;
  }> {
    return this.requestJson('/api/v1/files/move', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        srcDrive: opts.srcDrive,
        srcPath: opts.srcPath,
        dstDrive: opts.dstDrive,
        dstPath: opts.dstPath,
        copyOnly: Boolean(opts.copyOnly),
      }),
    });
  }

  proveIdentity(deviceId: string, nonce: string): Promise<{ ok: boolean; proof: string }> {
    return this.requestJson('/api/v1/health/prove', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ deviceId, nonce }),
    });
  }

  securityStatus(): Promise<CompanionSecurityStatus> {
    return this.requestJson('/api/v1/security/status');
  }

  initUpload(
    drive: string,
    path: string,
    size: number,
    sha256: string,
    opts?: { streaming?: boolean }
  ): Promise<{ uploadId: string }> {
    return this.requestJson('/api/v1/upload/init', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        drive,
        path,
        size,
        sha256: opts?.streaming ? sha256 || '' : sha256,
        streaming: Boolean(opts?.streaming),
      }),
    });
  }

  uploadStatus(uploadId: string): Promise<{ uploadId: string; bytesWritten: number; expectedSize: number }> {
    return this.requestJson(`/api/v1/upload/status/${encodeURIComponent(uploadId)}`);
  }

  cancelUpload(uploadId: string): Promise<{ ok: boolean; cancelled: boolean }> {
    return this.requestJson('/api/v1/upload/cancel', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ uploadId }),
    });
  }

  async uploadChunk(uploadId: string, offset: number, bytes: Uint8Array): Promise<{ ok: boolean; bytesWritten: number }> {
    const qs = `uploadId=${encodeURIComponent(uploadId)}&offset=${offset}`;
    return this.requestJson(`/api/v1/upload/chunk?${qs}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/octet-stream' },
      body: bytes as unknown as BodyInit,
    });
  }

  completeUpload(uploadId: string): Promise<{ ok: boolean; sizeBytes: number; sha256: string }> {
    return this.requestJson('/api/v1/upload/complete', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ uploadId }),
    });
  }

  downloadUrl(driveId: string, relPath: string): string {
    return `${this.baseUrl}/api/v1/download?drive=${encodeURIComponent(driveId)}&path=${encodeURIComponent(relPath)}`;
  }

  getAuthHeaders(): Record<string, string> {
    return this.bearerToken ? { Authorization: `Bearer ${this.bearerToken}` } : {};
  }
}
