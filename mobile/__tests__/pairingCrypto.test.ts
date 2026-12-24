import {
  base64UrlDecode,
  base64UrlEncode,
  decryptEnvelope,
  deriveSessionKey,
  encryptEnvelope,
  generateClientX25519KeyPair,
  sha256Hex,
} from '../src/lib/pairingCrypto';
import { validateQrPairingPayload } from '../src/lib/pairing';

describe('Pairing Crypto (X25519 + HKDF-SHA256 + AES-256-GCM)', () => {
  // Vector generated directly from src/companion/companion_server.py.
  const PYTHON_VECTOR = {
    serverPubB64u: 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9_AsrhtHHw',
    clientPubB64u: 'WGmv9FBUlzLLqu1eXfmzCm2jHLDldCutWtShp2jxpns',
    pairingId: '11111111-2222-3333-4444-555555555555',
    sessionKeyB64u: 'KvW0qgbapra8tvZdTz3R6WrsOIbu-tq8--W1CryJGgo',
    envelope: {
      nonce: 'KZRjspJiqFlBi01-',
      ciphertext:
        'ElEcqobt8ZyEg6_Ypmf2tQB0xXhpQ-ix9zxQT9gmp8x1XbtKVd0ZXpetw2CqPZh0aWtDo2fVx09_JlrnA34WPf5C6OFjNJ8fmUG3ChI8GMsFW1Y',
      purpose: 'grant',
    },
    sha256_hello: '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824',
  };

  it('roundtrips base64UrlEncode / base64UrlDecode including padding edge cases', () => {
    for (const len of [0, 1, 2, 3, 4, 5, 16, 32, 33]) {
      const input = new Uint8Array(len);
      for (let i = 0; i < len; i++) input[i] = (i * 37 + 13) & 0xff;
      const encoded = base64UrlEncode(input);
      expect(encoded).not.toMatch(/[+/=]/);
      expect(Array.from(base64UrlDecode(encoded))).toEqual(Array.from(input));
    }
    expect(() => base64UrlDecode('a')).toThrow(/length/);
    expect(() => base64UrlDecode('ab!d')).toThrow(/character/);
  });

  it('matches Python companion_server.py X25519 + HKDF-SHA256 + AES-256-GCM vector byte-for-byte', () => {
    const clientPriv = Uint8Array.from({ length: 32 }, (_, i) => i + 33);
    const derived = deriveSessionKey(clientPriv, PYTHON_VECTOR.serverPubB64u, PYTHON_VECTOR.pairingId);
    expect(base64UrlEncode(derived)).toBe(PYTHON_VECTOR.sessionKeyB64u);

    const decrypted = decryptEnvelope<{ deviceId: string; token: string; nested: { ok: boolean } }>(
      derived,
      PYTHON_VECTOR.envelope,
      'grant'
    );
    expect(decrypted).toEqual({
      deviceId: 'dev-1',
      token: 'nscd_test_token',
      nested: { ok: true },
    });
    expect(sha256Hex('hello')).toBe(PYTHON_VECTOR.sha256_hello);
  });

  it('generates valid X25519 keypairs with symmetric HKDF session key derivation', () => {
    const alice = generateClientX25519KeyPair();
    const bob = generateClientX25519KeyPair();
    expect(alice.privateKey.length).toBe(32);
    expect(base64UrlDecode(alice.publicKeyB64u).length).toBe(32);

    const k1 = deriveSessionKey(alice.privateKey, bob.publicKeyB64u, 'pair-abc');
    const k2 = deriveSessionKey(bob.privateKey, alice.publicKeyB64u, 'pair-abc');
    const kDifferentSalt = deriveSessionKey(alice.privateKey, bob.publicKeyB64u, 'pair-xyz');

    expect(Array.from(k1)).toEqual(Array.from(k2));
    expect(base64UrlEncode(k1)).not.toBe(base64UrlEncode(kDifferentSalt));
  });

  it('roundtrips AES-256-GCM envelopes and rejects purpose/AAD mismatch or tampering', () => {
    const alice = generateClientX25519KeyPair();
    const bob = generateClientX25519KeyPair();
    const key = deriveSessionKey(alice.privateKey, bob.publicKeyB64u, 'pair-env');

    const env = encryptEnvelope(key, { ok: true, label: 'NS-PC' }, 'sync');
    expect(env.purpose).toBe('sync');
    expect(decryptEnvelope(key, env, 'sync')).toEqual({ ok: true, label: 'NS-PC' });

    // Purpose field mismatch
    expect(() => decryptEnvelope(key, env, 'grant')).toThrow(/purpose mismatch/i);
    // Stripped purpose still fails due to AAD mismatch
    expect(() => decryptEnvelope(key, { nonce: env.nonce, ciphertext: env.ciphertext }, 'grant')).toThrow();
    // Tampered ciphertext fails authentication
    const ctBytes = base64UrlDecode(env.ciphertext);
    ctBytes[0] ^= 0xff;
    expect(() =>
      decryptEnvelope(key, { nonce: env.nonce, ciphertext: base64UrlEncode(ctBytes), purpose: 'sync' }, 'sync')
    ).toThrow();
  });

  it('rejects low-order all-zero X25519 public key and invalid key lengths', () => {
    const alice = generateClientX25519KeyPair();
    const zeroPub = base64UrlEncode(new Uint8Array(32));
    expect(() => deriveSessionKey(alice.privateKey, zeroPub, 'pair-zero')).toThrow(/shared secret/i);
    expect(() => deriveSessionKey(alice.privateKey, base64UrlEncode(new Uint8Array(16)), 'pair-short')).toThrow(
      /length/i
    );
    expect(() => deriveSessionKey(new Uint8Array(16), alice.publicKeyB64u, 'pair-badpriv')).toThrow(/length/i);
  });

  it('allows optional sanitized pcName in QR pairing payloads while blocking control chars', () => {
    const payload = {
      v: 1,
      pairingId: '11111111-2222-3333-4444-555555555555',
      serverPubKey: PYTHON_VECTOR.serverPubB64u,
      endpoints: ['http://192.168.1.42:54321'],
      pcName: '  Nishant\u0000\u0007-PC ' + 'X'.repeat(80),
    };
    const parsed = validateQrPairingPayload(JSON.stringify(payload));
    expect(parsed.pcName).toBeDefined();
    expect(parsed.pcName!.length).toBe(64);
    expect(parsed.pcName).not.toMatch(/[\u0000-\u001F\u007F]/);
    expect(parsed.pcName!.startsWith('Nishant-PC')).toBe(true);
  });
});
