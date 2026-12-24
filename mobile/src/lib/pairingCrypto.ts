import { gcm } from '@noble/ciphers/aes.js';
import { x25519 } from '@noble/curves/ed25519.js';
import { hkdf } from '@noble/hashes/hkdf.js';
import { sha256 } from '@noble/hashes/sha2.js';

const HKDF_INFO = 'nsclouddrive-companion-v1';
const ENVELOPE_AAD_PREFIX = 'nsclouddrive-v1:';
const BASE64URL_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const BASE64URL_LOOKUP = new Uint8Array(128).fill(255);
for (let i = 0; i < BASE64URL_CHARS.length; i++) {
  BASE64URL_LOOKUP[BASE64URL_CHARS.charCodeAt(i)] = i;
}

export interface ClientX25519KeyPair {
  privateKey: Uint8Array;
  publicKeyB64u: string;
}

export interface EncryptedEnvelope {
  nonce: string;
  ciphertext: string;
  purpose?: string;
}

function getRandomBytesCompat(length: number): Uint8Array {
  if (!Number.isInteger(length) || length < 0) {
    throw new RangeError('Random byte length must be a non-negative integer.');
  }
  if (length === 0) return new Uint8Array(0);
  try {
    // Prefer native expo-crypto CSPRNG on device (Hermes builds may omit crypto.getRandomValues).
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const expoCrypto = require('expo-crypto') as { getRandomBytes?: (byteCount: number) => Uint8Array };
    if (typeof expoCrypto?.getRandomBytes === 'function') {
      const out = expoCrypto.getRandomBytes(length);
      if (out.length === length) return out;
    }
  } catch {
    // Fall through to Web Crypto (Node / Jest / Web).
  }
  const webCrypto = (globalThis as { crypto?: { getRandomValues?: (arr: Uint8Array) => Uint8Array } }).crypto;
  if (typeof webCrypto?.getRandomValues === 'function') {
    const out = new Uint8Array(length);
    webCrypto.getRandomValues(out);
    return out;
  }
  throw new Error('No cryptographically secure random byte source available.');
}

function utf8Encode(text: string): Uint8Array {
  if (typeof TextEncoder !== 'undefined') {
    return new TextEncoder().encode(text);
  }
  const bytes: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code = text.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const next = text.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        code = ((code - 0xd800) << 10) + (next - 0xdc00) + 0x10000;
        i++;
      }
    }
    if (code <= 0x7f) {
      bytes.push(code);
    } else if (code <= 0x7ff) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code <= 0xffff) {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      bytes.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f)
      );
    }
  }
  return new Uint8Array(bytes);
}

function utf8Decode(bytes: Uint8Array): string {
  if (typeof TextDecoder !== 'undefined') {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  }
  let out = '';
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i++];
    if (b0 <= 0x7f) {
      out += String.fromCharCode(b0);
    } else if ((b0 & 0xe0) === 0xc0) {
      const b1 = bytes[i++];
      if ((b1 & 0xc0) !== 0x80) throw new Error('Invalid UTF-8 sequence.');
      out += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
    } else if ((b0 & 0xf0) === 0xe0) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80) throw new Error('Invalid UTF-8 sequence.');
      out += String.fromCharCode(((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f));
    } else if ((b0 & 0xf8) === 0xf0) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      const b3 = bytes[i++];
      if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80 || (b3 & 0xc0) !== 0x80) {
        throw new Error('Invalid UTF-8 sequence.');
      }
      const cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
      const adj = cp - 0x10000;
      out += String.fromCharCode(0xd800 + (adj >> 10), 0xdc00 + (adj & 0x3ff));
    } else {
      throw new Error('Invalid UTF-8 sequence.');
    }
  }
  return out;
}

function asciiEncode(text: string): Uint8Array {
  const out = new Uint8Array(text.length);
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code > 0x7f) {
      throw new Error('Envelope purpose must be ASCII.');
    }
    out[i] = code;
  }
  return out;
}

function isAllZero(bytes: Uint8Array): boolean {
  let acc = 0;
  for (let i = 0; i < bytes.length; i++) {
    acc |= bytes[i];
  }
  return acc === 0;
}

function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const has1 = i + 1 < bytes.length;
    const has2 = i + 2 < bytes.length;
    const b1 = has1 ? bytes[i + 1] : 0;
    const b2 = has2 ? bytes[i + 2] : 0;

    out += BASE64URL_CHARS[b0 >> 2];
    out += BASE64URL_CHARS[((b0 & 0x03) << 4) | (b1 >> 4)];
    if (has1) out += BASE64URL_CHARS[((b1 & 0x0f) << 2) | (b2 >> 6)];
    if (has2) out += BASE64URL_CHARS[b2 & 0x3f];
  }
  return out;
}

export function base64UrlDecode(text: string): Uint8Array {
  if (typeof text !== 'string') {
    throw new Error('Invalid base64url input.');
  }
  const clean = text.replace(/=+$/, '');
  if (clean.length === 0) return new Uint8Array(0);
  if (clean.length % 4 === 1) {
    throw new Error('Invalid base64url length.');
  }
  const outLen = Math.floor((clean.length * 3) / 4);
  const out = new Uint8Array(outLen);
  let outIdx = 0;

  for (let i = 0; i < clean.length; i += 4) {
    const c0 = clean.charCodeAt(i);
    const c1 = clean.charCodeAt(i + 1);
    const v0 = c0 < 128 ? BASE64URL_LOOKUP[c0] : 255;
    const v1 = c1 < 128 ? BASE64URL_LOOKUP[c1] : 255;
    if (v0 === 255 || v1 === 255) {
      throw new Error('Invalid base64url character.');
    }

    const has2 = i + 2 < clean.length;
    const has3 = i + 3 < clean.length;
    let v2 = 0;
    let v3 = 0;
    if (has2) {
      const c2 = clean.charCodeAt(i + 2);
      v2 = c2 < 128 ? BASE64URL_LOOKUP[c2] : 255;
      if (v2 === 255) throw new Error('Invalid base64url character.');
    }
    if (has3) {
      const c3 = clean.charCodeAt(i + 3);
      v3 = c3 < 128 ? BASE64URL_LOOKUP[c3] : 255;
      if (v3 === 255) throw new Error('Invalid base64url character.');
    }

    out[outIdx++] = (v0 << 2) | (v1 >> 4);
    if (has2 && outIdx < outLen) {
      out[outIdx++] = ((v1 & 0x0f) << 4) | (v2 >> 2);
    }
    if (has3 && outIdx < outLen) {
      out[outIdx++] = ((v2 & 0x03) << 6) | v3;
    }
  }
  return out;
}

export function generateClientX25519KeyPair(): ClientX25519KeyPair {
  const privateKey = getRandomBytesCompat(32);
  const publicKey = x25519.getPublicKey(privateKey);
  return {
    privateKey,
    publicKeyB64u: base64UrlEncode(publicKey),
  };
}

export function deriveSessionKey(
  clientPriv: Uint8Array,
  serverPubB64u: string,
  pairingId: string
): Uint8Array {
  if (!(clientPriv instanceof Uint8Array) || clientPriv.length !== 32) {
    throw new Error('Invalid X25519 private key length.');
  }
  const serverRaw = base64UrlDecode(serverPubB64u);
  if (serverRaw.length !== 32) {
    throw new Error('Invalid X25519 public key length.');
  }
  if (typeof pairingId !== 'string' || !pairingId) {
    throw new Error('Missing pairingId for key derivation.');
  }
  let sharedSecret: Uint8Array;
  try {
    sharedSecret = x25519.getSharedSecret(clientPriv, serverRaw);
  } catch {
    throw new Error('Invalid X25519 shared secret.');
  }
  // Reject low-order points (RFC 7748 all-zero check).
  if (sharedSecret.length !== 32 || isAllZero(sharedSecret)) {
    throw new Error('Invalid X25519 shared secret.');
  }
  return hkdf(sha256, sharedSecret, utf8Encode(pairingId), utf8Encode(HKDF_INFO), 32);
}

function envelopeAad(purpose: string): Uint8Array {
  return asciiEncode(`${ENVELOPE_AAD_PREFIX}${purpose}`);
}

export function encryptEnvelope(
  sessionKey: Uint8Array,
  obj: unknown,
  purpose = 'grant'
): EncryptedEnvelope {
  if (!(sessionKey instanceof Uint8Array) || sessionKey.length !== 32) {
    throw new Error('Invalid AES-256-GCM session key length.');
  }
  const nonce = getRandomBytesCompat(12);
  const raw = utf8Encode(JSON.stringify(obj));
  const ct = gcm(sessionKey, nonce, envelopeAad(purpose)).encrypt(raw);
  return {
    nonce: base64UrlEncode(nonce),
    ciphertext: base64UrlEncode(ct),
    purpose,
  };
}

export function decryptEnvelope<T = Record<string, unknown>>(
  sessionKey: Uint8Array,
  envelope: EncryptedEnvelope,
  expectedPurpose = 'grant'
): T {
  if (!(sessionKey instanceof Uint8Array) || sessionKey.length !== 32) {
    throw new Error('Invalid AES-256-GCM session key length.');
  }
  if (!envelope || typeof envelope !== 'object') {
    throw new Error('Invalid encrypted envelope.');
  }
  if (envelope.purpose !== undefined && envelope.purpose !== expectedPurpose) {
    throw new Error('Envelope purpose mismatch.');
  }
  const nonce = base64UrlDecode(envelope.nonce);
  if (nonce.length !== 12) {
    throw new Error('Invalid envelope nonce length.');
  }
  const ciphertext = base64UrlDecode(envelope.ciphertext);
  const raw = gcm(sessionKey, nonce, envelopeAad(expectedPurpose)).decrypt(ciphertext);
  return JSON.parse(utf8Decode(raw)) as T;
}

export function sha256Hex(text: string): string {
  return bytesToHex(sha256(utf8Encode(text)));
}
