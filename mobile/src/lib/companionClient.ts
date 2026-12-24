import { normalizeEndpoint, PairingMode } from './pairing';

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

export interface HandshakeRequest {
  pairingId: string;
  clientPubKey: string;
  pin: string;
  deviceName: string;
  mode: PairingMode;
}

export interface CompanionClientOptions {
  endpoint: string;
  bearerToken?: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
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
    } finally {
      clearTimeout(timer);
    }
  }

  health(): Promise<{ ok: boolean; protocol: string; cryptoAvailable: boolean }> {
    return this.requestJson('/api/v1/health');
  }

  handshake(payload: HandshakeRequest): Promise<{ status: string; pairingId: string; mode: PairingMode }> {
    return this.requestJson('/api/v1/pair/handshake', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
  }

  pairingStatus(pairingId: string): Promise<{ status: string; envelope?: { nonce: string; ciphertext: string; purpose?: string } }> {
    return this.requestJson(`/api/v1/pair/status/${encodeURIComponent(pairingId)}`);
  }

  listDrives(): Promise<{ drives: CompanionDrive[] }> {
    return this.requestJson('/api/v1/drives');
  }

  listFiles(driveId: string, relPath = ''): Promise<{ drive: string; path: string; entries: CompanionFileEntry[] }> {
    const qs = `drive=${encodeURIComponent(driveId)}&path=${encodeURIComponent(relPath)}`;
    return this.requestJson(`/api/v1/files?${qs}`);
  }

  listTransfers(): Promise<{ transfers: CompanionTransfer[] }> {
    return this.requestJson('/api/v1/transfers');
  }

  initUpload(drive: string, path: string, size: number, sha256: string): Promise<{ uploadId: string }> {
    return this.requestJson('/api/v1/upload/init', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ drive, path, size, sha256 }),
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
}
