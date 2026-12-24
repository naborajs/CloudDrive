export type PairingMode = 'pc-bridge' | 'e2ee-sync';

export interface QrPairingPayload {
  v: 1;
  pairingId: string;
  serverPubKey: string;
  endpoints: string[];
  expiresAt?: string;
  mode?: PairingMode;
  pcName?: string;
  qrChallenge?: string;
}

export interface PairedDesktop {
  deviceId: string;
  deviceName: string;
  endpoint: string;
  mode: PairingMode;
  pairedAt: string;
}

const FORBIDDEN_QR_KEY_RE = /(token|cookie|pin|password|ndus|secret)/i;
const ALLOWED_QR_KEYS = new Set(['v', 'pairingId', 'serverPubKey', 'endpoints', 'expiresAt', 'mode', 'pcName', 'qrChallenge']);

function assertNoForbiddenKeys(val: unknown): void {
  if (!val || typeof val !== 'object') return;
  if (Array.isArray(val)) {
    for (const item of val) assertNoForbiddenKeys(item);
    return;
  }
  for (const key of Object.keys(val as Record<string, unknown>)) {
    if (FORBIDDEN_QR_KEY_RE.test(key)) {
      throw new Error(`Rejected: QR payload must never contain forbidden field "${key}".`);
    }
    assertNoForbiddenKeys((val as Record<string, unknown>)[key]);
  }
}

export function validateQrPairingPayload(rawJson: string, nowMs: number = Date.now()): QrPairingPayload {
  let parsed: unknown;
  try {
    parsed = JSON.parse(rawJson);
  } catch {
    throw new Error('QR payload must be valid JSON.');
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new Error('QR payload must be a JSON object.');
  }
  const obj = parsed as Record<string, unknown>;
  if (obj.v !== 1) {
    throw new Error('Unsupported QR protocol version.');
  }
  assertNoForbiddenKeys(obj);
  for (const key of Object.keys(obj)) {
    if (!ALLOWED_QR_KEYS.has(key)) {
      throw new Error(`Rejected: Unexpected field "${key}" in QR payload.`);
    }
  }
  if (typeof obj.pairingId !== 'string' || !obj.pairingId.trim()) {
    throw new Error('Missing pairingId.');
  }
  if (typeof obj.serverPubKey !== 'string') {
    throw new Error('Invalid X25519 serverPubKey.');
  }
  const serverPubKey = obj.serverPubKey.trim();
  if (!/^[A-Za-z0-9_-]{43}=?$/.test(serverPubKey)) {
    throw new Error('Invalid X25519 serverPubKey format (expected 32-byte base64url).');
  }
  if (!Array.isArray(obj.endpoints) || obj.endpoints.length === 0) {
    throw new Error('Missing Companion API endpoints.');
  }
  const endpoints: string[] = [];
  for (const ep of obj.endpoints) {
    if (typeof ep !== 'string') {
      throw new Error('Invalid endpoint URL in QR payload.');
    }
    const cleanEp = normalizeEndpoint(ep);
    let urlObj: URL;
    try {
      urlObj = new URL(cleanEp);
    } catch {
      throw new Error('Endpoint must be a valid URL.');
    }
    if (urlObj.protocol !== 'http:' && urlObj.protocol !== 'https:') {
      throw new Error('Endpoint must use http: or https:.');
    }
    if (urlObj.username || urlObj.password || urlObj.search || urlObj.hash) {
      throw new Error('Rejected: Endpoint URL must not contain credentials, query params, or fragments.');
    }
    endpoints.push(cleanEp);
  }
  if (obj.expiresAt !== undefined) {
    if (typeof obj.expiresAt !== 'string') {
      throw new Error('Invalid expiresAt timestamp.');
    }
    const expMs = Date.parse(obj.expiresAt);
    if (!Number.isFinite(expMs)) {
      throw new Error('Invalid expiresAt timestamp.');
    }
    if (expMs <= nowMs) {
      throw new Error('QR pairing session has expired.');
    }
  }
  if (obj.mode !== undefined && obj.mode !== 'pc-bridge' && obj.mode !== 'e2ee-sync') {
    throw new Error('Invalid pairing mode.');
  }
  let pcName: string | undefined;
  if (obj.pcName !== undefined) {
    if (typeof obj.pcName !== 'string') {
      throw new Error('Invalid pcName.');
    }
    const sanitized = obj.pcName.replace(/[\u0000-\u001F\u007F]/g, '').trim().slice(0, 64);
    if (sanitized) {
      pcName = sanitized;
    }
  }
  let qrChallenge: string | undefined;
  if (obj.qrChallenge !== undefined) {
    if (typeof obj.qrChallenge !== 'string' || !/^[A-Za-z0-9_-]{16,64}$/.test(obj.qrChallenge.trim())) {
      throw new Error('Invalid qrChallenge format.');
    }
    qrChallenge = obj.qrChallenge.trim();
  }
  return {
    v: 1,
    pairingId: obj.pairingId.trim(),
    serverPubKey,
    endpoints,
    ...(typeof obj.expiresAt === 'string' ? { expiresAt: obj.expiresAt } : {}),
    ...(obj.mode ? { mode: obj.mode } : {}),
    ...(pcName ? { pcName } : {}),
    ...(qrChallenge ? { qrChallenge } : {}),
  };
}

export function isValidConfirmationPin(pin: string): boolean {
  return /^[0-9]{6}$/.test(pin.trim());
}

const PAIRING_CODE_RE = /^[ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$/;

export function normalizeEightLetterCode(raw: string): string {
  return raw.replace(/[^A-Za-z]/g, '').toUpperCase();
}

export function formatEightLetterCode(raw: string): string {
  const clean = raw.replace(/[^A-Za-z]/g, '').toUpperCase().slice(0, 8);
  if (clean.length <= 4) return clean;
  return `${clean.slice(0, 4)}-${clean.slice(4)}`;
}

export function isValidEightLetterCode(raw: string): boolean {
  return PAIRING_CODE_RE.test(normalizeEightLetterCode(raw));
}

export function normalizeEndpoint(url: string): string {
  return url.trim().replace(/\/+$/, '');
}
