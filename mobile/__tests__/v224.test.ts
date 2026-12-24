jest.mock('expo-crypto', () => ({
  getRandomBytes: (len: number) => {
    const out = new Uint8Array(len);
    for (let i = 0; i < len; i++) out[i] = (i * 37 + 13) & 0xff;
    return out;
  },
}));
jest.mock('expo-file-system/legacy', () => ({ cacheDirectory: 'file:///cache/' }));
jest.mock('expo-intent-launcher', () => ({ startActivityAsync: jest.fn() }));
jest.mock('react-native', () => ({ Platform: { OS: 'android' } }));

import { validateQrPairingPayload } from '../src/lib/pairing';
import { guessMimeType, selectLruEvictions } from '../src/lib/cacheManager';
import {
  extractSafEntryName,
  groupItemsByFolder,
  parseDevicePathLocation,
} from '../src/lib/pathGrouping';
import {
  buildGoogleOAuthUrl,
  formatTeraBoxCookieHeader,
  resolveTeraBoxRegionalBaseUrl,
} from '../src/lib/standaloneClouds';
import { getFileTypeBadge, getProviderBadge } from '../src/lib/sourceBadges';

describe('v2.2.4 QR challenge, standalone clouds & source badges', () => {
  test('accepts valid qrChallenge without PIN in QR payload', () => {
    const raw = JSON.stringify({
      v: 1,
      pairingId: 'pair-123',
      serverPubKey: 'A'.repeat(43),
      endpoints: ['http://192.168.1.50:54321'],
      pcName: 'Home PC',
      qrChallenge: 'AbCdEfGhIjKlMnOpQrStUv',
    });
    const parsed = validateQrPairingPayload(raw);
    expect(parsed.qrChallenge).toBe('AbCdEfGhIjKlMnOpQrStUv');
    expect(parsed.pcName).toBe('Home PC');
  });

  test('rejects malformed qrChallenge', () => {
    const raw = JSON.stringify({
      v: 1,
      pairingId: 'pair-123',
      serverPubKey: 'A'.repeat(43),
      endpoints: ['http://192.168.1.50:54321'],
      qrChallenge: 'bad space!',
    });
    expect(() => validateQrPairingPayload(raw)).toThrow(/qrChallenge/i);
  });

  test('buildGoogleOAuthUrl includes PKCE S256 & read-only scope', () => {
    const url = buildGoogleOAuthUrl({
      clientId: '12345.apps.googleusercontent.com',
      state: 'state_abc',
      codeChallenge: 'challenge_xyz',
    });
    expect(url).toContain('https://accounts.google.com/o/oauth2/v2/auth?');
    expect(url).toContain('code_challenge=challenge_xyz');
    expect(url).toContain('code_challenge_method=S256');
    expect(url).toContain('state=state_abc');
    expect(url).toContain('drive.readonly');
  });

  test('TeraBox cookie formatting & regional prefix resolution', () => {
    expect(formatTeraBoxCookieHeader('abc123')).toBe('ndus=abc123');
    expect(formatTeraBoxCookieHeader('Cookie: ndus=xyz; foo=bar')).toBe('ndus=xyz; foo=bar');
    expect(resolveTeraBoxRegionalBaseUrl('https://www.terabox.com', 'dm')).toBe('https://dm.terabox.com');
    expect(resolveTeraBoxRegionalBaseUrl('https://www.terabox.com', 'bad/host')).toBe('https://www.terabox.com');
  });

  test('Provider and file-type badges return cohesive tags', () => {
    expect(getProviderBadge('gdrive', true).label).toBe('GDRIVE');
    expect(getProviderBadge('terabox', false).label).toBe('TERABOX');
    expect(getProviderBadge('local-pc', true).label).toBe('PC');
    expect(getFileTypeBadge('notes', true, true).label).toBe('DIR');
    expect(getFileTypeBadge('vacation.mp4', false, true).label).toBe('MP4');
    expect(getFileTypeBadge('report.pdf', false, false).label).toBe('PDF');
  });

  test('guessMimeType and selectLruEvictions behave accurately', () => {
    expect(guessMimeType('movie.mp4')).toBe('video/mp4');
    expect(guessMimeType('song.mp3')).toBe('audio/mpeg');
    expect(guessMimeType('app.apk')).toBe('application/vnd.android.package-archive');
    expect(guessMimeType('notes.pdf')).toBe('application/pdf');
    const items = [
      { name: 'old.bin', uri: 'file:///old.bin', sizeBytes: 60, modificationTimeMs: 100, mimeType: '*/*' },
      { name: 'mid.bin', uri: 'file:///mid.bin', sizeBytes: 60, modificationTimeMs: 200, mimeType: '*/*' },
      { name: 'new.bin', uri: 'file:///new.bin', sizeBytes: 60, modificationTimeMs: 300, mimeType: '*/*' },
    ];
    const victims = selectLruEvictions(items, 120);
    expect(victims.map((v) => v.name)).toEqual(['old.bin']);
    expect(selectLruEvictions(items, 200)).toEqual([]);
  });

  test('parseDevicePathLocation & groupItemsByFolder separate Internal, SD Card, and rank visual folders first', () => {
    const intInfo = parseDevicePathLocation('file:///storage/emulated/0/DCIM/Camera/IMG_001.jpg');
    expect(intInfo.storageLabel).toBe('Internal Storage');
    expect(intInfo.folderPath).toBe('DCIM/Camera');

    const sdInfo = parseDevicePathLocation('file:///storage/4A2B-1C0D/Movies/clip.mp4');
    expect(sdInfo.storageLabel).toBe('SD Card (4A2B-1C0D)');
    expect(sdInfo.folderPath).toBe('Movies');

    const grouped = groupItemsByFolder([
      { uri: 'file:///storage/emulated/0/Audio/voice1.m4a', mediaType: 'audio' },
      { uri: 'file:///storage/emulated/0/DCIM/Camera/IMG_1.jpg', mediaType: 'photo' },
      { uri: 'file:///storage/4A2B-1C0D/Download/doc.pdf', mediaType: 'unknown' },
    ]);
    expect(grouped[0].folderPath).toBe('DCIM/Camera');
    expect(grouped[1].folderPath).toBe('Download');
    expect(grouped[2].folderPath).toBe('Audio');
    expect(extractSafEntryName('content://com.android.externalstorage.documents/document/primary%3ADownload%2Freport.pdf')).toBe('report.pdf');
  });
});
