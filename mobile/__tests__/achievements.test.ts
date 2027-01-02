import { buildLocalAchievements } from '../src/lib/achievements';

describe('buildLocalAchievements', () => {
  const now = new Date('2027-01-02T12:00:00Z');

  it('handles zero-data state cleanly', () => {
    const res = buildLocalAchievements([], 0, now);
    expect(res.heatmap).toHaveLength(28);
    expect(res.unlockedCount).toBe(0);
    expect(res.currentStreak).toBe(0);
    expect(res.totalFiles).toBe(0);
    expect(res.todayBytes).toBe(0);
  });

  it('computes 28-day heatmap levels, streak, and badges from real completed history', () => {
    const history = [
      { status: 'completed' as const, sizeBytes: 40 * 1024 * 1024, backedUpAtUtc: '2026-12-31T08:00:00Z' },
      { status: 'completed' as const, sizeBytes: 80 * 1024 * 1024, backedUpAtUtc: '2027-01-01T08:00:00Z' },
      { status: 'completed' as const, sizeBytes: 20 * 1024 * 1024, backedUpAtUtc: '2027-01-02T08:00:00Z' },
      { status: 'failed' as const, sizeBytes: 500 * 1024 * 1024, backedUpAtUtc: '2027-01-02T09:00:00Z' },
    ];
    const res = buildLocalAchievements(history, 0, now);
    expect(res.totalFiles).toBe(3);
    expect(res.currentStreak).toBe(3);
    expect(res.todayBytes).toBe(20 * 1024 * 1024);
    expect(res.heatmap[27].level).toBe(2);
    expect(res.heatmap[26].level).toBe(4);
    expect(res.badges.find((b) => b.id === 'first_backup')?.unlocked).toBe(true);
    expect(res.badges.find((b) => b.id === 'storage_100mb')?.unlocked).toBe(true);
    expect(res.badges.find((b) => b.id === 'streak_3')?.unlocked).toBe(true);
    expect(res.badges.find((b) => b.id === 'five_files')?.unlocked).toBe(false);
  });
});
