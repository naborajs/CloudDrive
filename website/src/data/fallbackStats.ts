export interface PublicStats {
  total_installs: number;
  raw_installs: number;
  excluded_installs: number;
  returning_installs: number;
  loyal_installs: number;
  dau_clean: number;
  active_7d: number;
  active_30d: number;
  returning_7d: number;
  desktop_installs?: number;
  mobile_installs?: number;
  windows_installs: number;
  linux_installs: number;
  android_installs: number;
  ios_installs: number;
  unknown_installs: number;
  binary_downloads_total: number;
  raw_downloads_total: number;
  checksum_downloads_total: number;
  downloads_breakdown: {
    win_zip: number;
    win_exe: number;
    linux_tar: number;
    android_apk: number;
    checksum: number;
  };
  downloads_updated_at: string | null;
}

// Verified snapshot from clouddrive-stats on 2027-01-02T17:07:01+00:00
export const FALLBACK_STATS: PublicStats = {
  total_installs: 52,
  raw_installs: 60,
  excluded_installs: 8,
  returning_installs: 9,
  loyal_installs: 4,
  dau_clean: 13,
  active_7d: 44,
  active_30d: 52,
  returning_7d: 9,
  desktop_installs: 51,
  mobile_installs: 1,
  windows_installs: 51,
  linux_installs: 0,
  android_installs: 0,
  ios_installs: 0,
  unknown_installs: 1,
  binary_downloads_total: 773,
  raw_downloads_total: 897,
  checksum_downloads_total: 124,
  downloads_breakdown: {
    win_zip: 377,
    win_exe: 310,
    linux_tar: 57,
    android_apk: 29,
    checksum: 124,
  },
  downloads_updated_at: '2027-01-02T17:07:01+00:00',
};
