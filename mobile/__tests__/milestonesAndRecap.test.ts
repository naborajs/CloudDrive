import {
  computeMobileRecap,
  detectNewMilestones,
  formatReliefBackupCopy,
} from '../src/lib/milestonesAndRecap';

describe('milestonesAndRecap', () => {
  it('formats warm relief-driven backup notification copy', () => {
    const txt = formatReliefBackupCopy({ fileCount: 14, bytes: 82 * 1024 * 1024, destination: 'TeraBox' });
    expect(txt).toContain('14 files');
    expect(txt).toContain('82.0 MB');
    expect(txt).toContain('TeraBox');
  });

  it('detects milestones once-only and stays silent on zero data', () => {
    expect(detectNewMilestones({ completedBackupsCount: 0, totalProtectedBytes: 0 }, [])).toHaveLength(0);
    const first = detectNewMilestones(
      { completedBackupsCount: 2, totalProtectedBytes: 150 * 1024 * 1024 },
      []
    );
    expect(first.map((m) => m.id)).toEqual(['first_backup', 'protected_100mb']);

    const repeat = detectNewMilestones(
      { completedBackupsCount: 2, totalProtectedBytes: 150 * 1024 * 1024 },
      first.map((m) => m.id)
    );
    expect(repeat).toHaveLength(0);
  });

  it('computes monthly and yearly recaps accurately from local history', () => {
    const history = [
      { status: 'completed' as const, sizeBytes: 1024 * 1024, driveName: 'TeraBox', backedUpAtUtc: '2027-01-02T10:00:00Z' },
      { status: 'failed' as const, sizeBytes: 99999, driveName: 'TeraBox', backedUpAtUtc: '2027-01-02T10:05:00Z' },
      { status: 'completed' as const, sizeBytes: 5 * 1024 * 1024, driveName: 'Google Drive', backedUpAtUtc: '2026-11-10T10:00:00Z' },
    ];
    const mo = computeMobileRecap(history, 'month', '2027-01-02T12:00:00Z');
    expect(mo.filesProtected).toBe(1);
    expect(mo.bytesProtected).toBe(1024 * 1024);
    expect(mo.topDrive).toBe('TeraBox');
    expect(mo.pose).toBe('monthly-recap');

    const yr = computeMobileRecap(history, 'year', '2026-12-01T00:00:00Z');
    expect(yr.filesProtected).toBe(1);
    expect(yr.topDrive).toBe('Google Drive');
    expect(yr.pose).toBe('yearly-recap');
  });
});
