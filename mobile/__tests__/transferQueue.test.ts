import {
  computeTransferProgressPct,
  formatTransferBytes,
  formatTransferSpeed,
  isJobResumable,
  pruneStaleFinishedJobs,
  safeCacheFileName,
  summarizeActiveNotification,
  TransferJob,
} from '../src/lib/transferQueue';
import { classifyEndpointTransport, resolveBestEndpoint } from '../src/lib/companionClient';

describe('transferQueue helpers', () => {
  const baseJob: TransferJob = {
    id: 'tx_1',
    direction: 'upload',
    sourceKind: 'pc',
    fileName: 'movie.mp4',
    totalBytes: 100 * 1024 * 1024 * 1024, // 100 GiB
    bytesTransferred: 25 * 1024 * 1024 * 1024,
    speedBps: 15 * 1024 * 1024,
    status: 'running',
    createdAtMs: 1000,
    updatedAtMs: 1000,
  };

  it('computes accurate percentage and formatting for 100 GiB transfers', () => {
    expect(computeTransferProgressPct(baseJob)).toBe(25);
    expect(formatTransferBytes(100 * 1024 * 1024 * 1024)).toBe('100.00 GB');
    expect(formatTransferSpeed(15 * 1024 * 1024)).toBe('15.0 MB/s');
  });

  it('summarizes active foreground notification cleanly', () => {
    const notif = summarizeActiveNotification([baseJob]);
    expect(notif).not.toBeNull();
    expect(notif?.title).toContain('Uploading movie.mp4');
    expect(notif?.body).toContain('25%');
    expect(notif?.progress).toBe(25);
    expect(summarizeActiveNotification([{ ...baseJob, status: 'paused' }])).toBeNull();
  });

  it('marks paused and failed jobs resumable and prunes stale completed entries', () => {
    expect(isJobResumable({ ...baseJob, status: 'paused' })).toBe(true);
    expect(isJobResumable({ ...baseJob, status: 'failed' })).toBe(true);
    expect(isJobResumable(baseJob)).toBe(false);

    const many: TransferJob[] = [
      baseJob,
      ...Array.from({ length: 10 }, (_, idx) => ({
        ...baseJob,
        id: `done_${idx}`,
        status: 'completed' as const,
        updatedAtMs: idx * 100,
      })),
    ];
    const pruned = pruneStaleFinishedJobs(many, 3);
    expect(pruned.filter((j) => j.status === 'running').length).toBe(1);
    expect(pruned.filter((j) => j.status === 'completed').length).toBe(3);
  });

  it('sanitizes cache filenames', () => {
    expect(safeCacheFileName('../secret/my video?.mp4')).toBe('.._secret_my_video_.mp4');
  });
});

describe('remote endpoint transport & failover', () => {
  it('classifies LAN, Tailscale, Tunnel, and Offline endpoints accurately', () => {
    expect(classifyEndpointTransport('http://192.168.1.25:51838')).toBe('LAN');
    expect(classifyEndpointTransport('http://100.88.12.5:51838')).toBe('Tailscale');
    expect(classifyEndpointTransport('https://nscd.example.trycloudflare.com')).toBe('Tunnel');
    expect(classifyEndpointTransport('')).toBe('Offline');
  });

  it('fails over automatically from unreachable LAN to reachable Tailscale/Tunnel', async () => {
    const mockFetch = jest.fn(async (url: string) => {
      if (url.startsWith('http://192.168.1.10')) {
        throw new Error('LAN timeout');
      }
      return {
        ok: true,
        status: 200,
        json: async () => ({
          ok: true,
          protocol: 'v1',
          pcName: 'NABORAJ',
          cryptoAvailable: true,
          endpoints: ['http://192.168.1.10:51838', 'http://100.88.12.5:51838'],
        }),
      } as unknown as Response;
    });

    const best = await resolveBestEndpoint(
      ['http://192.168.1.10:51838', 'http://100.88.12.5:51838'],
      mockFetch as unknown as typeof fetch
    );
    expect(best.endpoint).toBe('http://100.88.12.5:51838');
    expect(best.transport).toBe('Tailscale');
    expect(best.pcName).toBe('NABORAJ');
  });
});
