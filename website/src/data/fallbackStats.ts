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

// Verified snapshot from clouddrive.get_public_stats() on 2027-01-01
export const FALLBACK_STATS: PublicStats = {
  total_installs: 43,
  raw_installs: 51,
  excluded_installs: 8,
  returning_installs: 7,
  loyal_installs: 4,
  dau_clean: 9,
  active_7d: 37,
  active_30d: 43,
  returning_7d: 7,
  windows_installs: 42,
  linux_installs: 0,
  android_installs: 0,
  ios_installs: 0,
  unknown_installs: 1,
  binary_downloads_total: 748,
  raw_downloads_total: 863,
  checksum_downloads_total: 115,
  downloads_breakdown: {
    win_zip: 362,
    win_exe: 300,
    linux_tar: 57,
    android_apk: 29,
    checksum: 115,
  },
  downloads_updated_at: '2027-01-01T11:07:01Z',
};
