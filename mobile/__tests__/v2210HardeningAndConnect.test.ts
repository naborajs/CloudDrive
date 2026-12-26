import {
  CompanionApiClient,
  friendlyNetworkError,
} from '../src/lib/companionClient';
import {
  HONEYPOT_DECOY_CONFIG,
  inspectClientSecurity,
  redactSensitiveText,
} from '../src/lib/securityHardening';

describe('v2.2.10 auto-connect error handling, backups & security hardening', () => {
  it('translates Android abort/cancel fetch errors into friendly guidance', () => {
    expect(friendlyNetworkError(new Error('Fetch failed: Fetch request has been canceled'), 'probe')).toMatch(
      /timed out/i
    );
    expect(friendlyNetworkError(new Error('Aborted'), 'request')).toMatch(/try again/i);
    expect(friendlyNetworkError(new Error('Network request failed'))).toMatch(/port or IP/i);
    expect(friendlyNetworkError(new Error('Unauthorized or revoked device'))).toMatch(/revoked/i);
  });

  it('redacts sensitive tokens, keys, and cookies from diagnostics', () => {
    const sample =
      'Authorization: Bearer secret_abc_123 nscd_dev_xyz987 nscd_canary_7f9a2c1e NSCD_HONEY_API_9x4K7mQ2vL8pR5wZ cookie=ndus12345';
    const cleaned = redactSensitiveText(sample);
    expect(cleaned).not.toContain('secret_abc_123');
    expect(cleaned).not.toContain('nscd_dev_xyz987');
    expect(cleaned).not.toContain('nscd_canary_7f9a2c1e');
    expect(cleaned).not.toContain('NSCD_HONEY_API_9x4K7mQ2vL8pR5wZ');
    expect(cleaned).not.toContain('ndus12345');
    expect(cleaned).toContain('[REDACTED]');
  });

  it('keeps decoy honeypot values synthetic (never real third-party key formats)', () => {
    expect(HONEYPOT_DECOY_CONFIG.legacyBridgeToken).toMatch(/^nscd_canary_/);
    expect(HONEYPOT_DECOY_CONFIG.backupApiKey).toMatch(/^NSCD_HONEY_API_/);
    expect(HONEYPOT_DECOY_CONFIG.trapEndpoints.length).toBeGreaterThanOrEqual(2);
    const joined = JSON.stringify(HONEYPOT_DECOY_CONFIG);
    expect(joined).not.toMatch(/AIza[0-9A-Za-z_-]{30,}/);
    expect(joined).not.toMatch(/ghp_[0-9A-Za-z]{20,}/);
  });

  it('inspectClientSecurity returns baseline checks cleanly without native bridge', async () => {
    const report = await inspectClientSecurity();
    expect(report.overallOk).toBe(true);
    expect(report.checks.some((c) => c.id === 'zero-secrets' && c.ok)).toBe(true);
    expect(report.checks.some((c) => c.id === 'canary-tripwire' && c.ok)).toBe(true);
  });

  it('calls backups, delete, move, and securityStatus endpoints cleanly', async () => {
    const calls: Array<{ url: string; method: string; body?: string }> = [];
    const mockFetch = (async (url: string, init?: RequestInit) => {
      calls.push({ url, method: init?.method ?? 'GET', body: typeof init?.body === 'string' ? init.body : undefined });
      return {
        ok: true,
        status: 200,
        json: async () => ({ ok: true, folder: 'MobileBackups', totalCount: 0, totalBytes: 0, onlineTargets: 1, items: [] }),
      } as unknown as Response;
    }) as typeof fetch;

    const client = new CompanionApiClient({
      endpoint: 'http://192.168.1.9:58407',
      bearerToken: 'nscd_dev_test',
      fetchImpl: mockFetch,
    });
    await client.listBackups('MobileBackups');
    await client.deleteFile('pc_1', 'MobileBackups/old.jpg');
    await client.moveOrCopyFile({
      srcDrive: 'pc_1',
      srcPath: 'MobileBackups/a.jpg',
      dstDrive: 'pc_2',
      dstPath: 'MobileBackups/a.jpg',
    });
    await client.securityStatus();

    expect(calls[0].url).toContain('/api/v1/backups?folder=MobileBackups');
    expect(calls[1].url).toContain('/api/v1/files/delete');
    expect(calls[2].url).toContain('/api/v1/files/move');
    expect(calls[3].url).toContain('/api/v1/security/status');
  });
});
