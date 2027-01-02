import { computeSetupChecklist, formatSavingsBytes } from '../src/lib/habitProgress';

describe('habitProgress (Setup Checklist + Piggy Bank)', () => {
  it('handles fresh zero-data state honestly (0/3, zero metrics)', () => {
    const res = computeSetupChecklist({
      connectedCount: 0,
      pairedDevices: [],
      backupHistory: [],
      lastBackupAtUtc: null,
      bandwidthSentBytes: 0,
      dismissedSetupChecklist: false,
    });
    expect(res.doneCount).toBe(0);
    expect(res.allComplete).toBe(false);
    expect(res.loopPose).toBe('welcome');
    expect(res.summary.totalProtectedBytes).toBe(0);
    expect(res.summary.completedBackupsCount).toBe(0);
    expect(res.summary.protectedDays).toBe(0);
  });

  it('tracks partial progress accurately (1/3 and 2/3)', () => {
    const one = computeSetupChecklist({
      connectedCount: 1,
      pairedDevices: [],
      backupHistory: [],
      lastBackupAtUtc: null,
      bandwidthSentBytes: 0,
      dismissedSetupChecklist: false,
    });
    expect(one.doneCount).toBe(1);
    expect(one.loopPose).toBe('point-right');
    expect(one.headline).toContain('1/3');

    const two = computeSetupChecklist({
      connectedCount: 2,
      pairedDevices: [{ pairedAtUtc: '2027-01-01T10:00:00Z' }],
      backupHistory: [{ status: 'failed', sizeBytes: 5000 }],
      lastBackupAtUtc: null,
      bandwidthSentBytes: 0,
      dismissedSetupChecklist: false,
    });
    expect(two.doneCount).toBe(2);
    expect(two.allComplete).toBe(false);
    expect(two.summary.totalProtectedBytes).toBe(0);
    expect(two.summary.protectedDays).toBe(1);
  });

  it('marks 3/3 complete with thank-you pose and aggregates real savings', () => {
    const res = computeSetupChecklist({
      connectedCount: 3,
      pairedDevices: [{ pairedAtUtc: '2027-01-01T08:00:00Z' }],
      backupHistory: [
        { status: 'completed', sizeBytes: 1024 * 1024, backedUpAtUtc: '2027-01-01T09:00:00Z' },
        { status: 'completed', sizeBytes: 2 * 1024 * 1024, backedUpAtUtc: '2027-01-02T12:00:00Z' },
        { status: 'failed', sizeBytes: 999999, backedUpAtUtc: '2027-01-02T12:30:00Z' },
      ],
      lastBackupAtUtc: '2027-01-02T12:00:00Z',
      bandwidthSentBytes: 4 * 1024 * 1024,
      dismissedSetupChecklist: false,
    });
    expect(res.doneCount).toBe(3);
    expect(res.allComplete).toBe(true);
    expect(res.loopPose).toBe('thank-you');
    expect(res.summary.completedBackupsCount).toBe(2);
    expect(res.summary.totalProtectedBytes).toBe(3 * 1024 * 1024);
    expect(res.summary.protectedDays).toBe(2);
    expect(formatSavingsBytes(res.summary.totalProtectedBytes)).toBe('3.0 MB');
  });

  it('preserves dismissed flag cleanly', () => {
    const res = computeSetupChecklist({
      connectedCount: 0,
      pairedDevices: [],
      backupHistory: [],
      lastBackupAtUtc: null,
      bandwidthSentBytes: 0,
      dismissedSetupChecklist: true,
    });
    expect(res.dismissed).toBe(true);
  });
});
