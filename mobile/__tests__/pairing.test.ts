import {
  formatEightLetterCode,
  isValidConfirmationPin,
  isValidEightLetterCode,
  validateQrPairingPayload,
} from '../src/lib/pairing';

describe('X25519 QR Pairing Validator', () => {
  const validPayload = {
    v: 1,
    pairingId: '11111111-2222-3333-4444-555555555555',
    serverPubKey: 'A'.repeat(43) + '=',
    endpoints: ['http://192.168.1.42:54321'],
    expiresAt: '2099-12-31T00:00:00Z',
    mode: 'pc-bridge',
  };

  it('accepts clean v1 QR payload without secrets', () => {
    const parsed = validateQrPairingPayload(JSON.stringify(validPayload), Date.parse('2026-12-24T00:00:00Z'));
    expect(parsed.pairingId).toBe(validPayload.pairingId);
    expect(parsed.endpoints).toEqual(['http://192.168.1.42:54321']);
  });

  it('rejects embedded pin, token, cookie, password, ndus, or nested secret keys', () => {
    for (const bad of [
      { ...validPayload, pin: '123456' },
      { ...validPayload, token: 'nscd_dev_abc' },
      { ...validPayload, cookie: 'ndus=xyz' },
      { ...validPayload, password: 'secret' },
      { ...validPayload, meta: { access_token: 'leak' } },
    ]) {
      expect(() => validateQrPairingPayload(JSON.stringify(bad))).toThrow(/Rejected/);
    }
  });

  it('rejects non-http(s) endpoints, embedded credentials/query strings, bad pubkey, and non-string/expired timestamps', () => {
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, endpoints: ['javascript:alert(1)'] }))
    ).toThrow(/http:/);
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, endpoints: ['http://user:pass@127.0.0.1:54321'] }))
    ).toThrow(/credentials/);
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, endpoints: ['http://127.0.0.1:54321?token=x'] }))
    ).toThrow(/query/);
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, serverPubKey: 'not-base64url!!!' }))
    ).toThrow(/base64url/);
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, expiresAt: 2099 }))
    ).toThrow(/expiresAt/);
    expect(() =>
      validateQrPairingPayload(JSON.stringify({ ...validPayload, expiresAt: '2020-01-01T00:00:00Z' }))
    ).toThrow(/expired/);
  });

  it('validates 6-digit numeric PINs and 8-letter pairing codes strictly', () => {
    expect(isValidConfirmationPin('042819')).toBe(true);
    expect(isValidConfirmationPin('12345')).toBe(false);
    expect(isValidConfirmationPin('12345a')).toBe(false);
    expect(formatEightLetterCode('abcdefgh')).toBe('ABCD-EFGH');
    expect(isValidEightLetterCode('ABCD-EFGH')).toBe(true);
    expect(isValidEightLetterCode('ABCI-EFGH')).toBe(false); // I excluded
    expect(isValidEightLetterCode('ABCO-EFGH')).toBe(false); // O excluded
    expect(isValidEightLetterCode('ABC-DEF')).toBe(false);
  });
});
