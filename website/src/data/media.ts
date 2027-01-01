export interface WalkthroughVideo {
  id: string;
  title: string;
  duration: string;
  caption: string;
  videoUrl: string;
  previewWebp: string;
  tag: string;
}

export const WALKTHROUGH_VIDEOS: WalkthroughVideo[] = [
  {
    id: 'full-walkthrough',
    title: 'Full End-to-End Walkthrough',
    duration: '2:11',
    caption: 'Complete tour at 1080p60: mounting 4 cloud drives, smart cache cleanup, live Explorer sync, and analytics.',
    videoUrl: 'https://github.com/user-attachments/assets/bede96e6-57cb-4fc8-b863-769e9b49e9d4',
    previewWebp: '/media/previews/01-full-walkthrough.webp',
    tag: 'Full Tour',
  },
  {
    id: 'providers-disks',
    title: 'Providers & Disks Dashboard',
    duration: '0:09',
    caption: 'Connect Google Drive, TeraBox, VPS SSH/SFTP, Proton Drive, MEGA, and S3 / R2 from one native dashboard.',
    videoUrl: 'https://github.com/user-attachments/assets/c98ab8a1-619f-4a9b-9447-fb379a0768fc',
    previewWebp: '/media/previews/02-providers-and-disks.webp',
    tag: 'Dashboard',
  },
  {
    id: 'cache-themes-logs',
    title: 'Smart Cache, Gaming Mode & Themes',
    duration: '0:22',
    caption: 'Configure verified SSD cache retention, adaptive bandwidth throttling, redacted logs, and live theme switching.',
    videoUrl: 'https://github.com/user-attachments/assets/5c5f393e-63c5-4537-a193-34f13d38657f',
    previewWebp: '/media/previews/03-options-themes-and-logs.webp',
    tag: 'Preferences',
  },
  {
    id: 'explorer-live-upload',
    title: 'Native Explorer Mounts & Live Sync',
    duration: '0:38',
    caption: 'Browse G:, I:, T:, and V: as native FUSE-NTFS disks, drop files directly, and watch live TeraBox sync.',
    videoUrl: 'https://github.com/user-attachments/assets/66dadc20-b672-4ad4-aeb6-737bfd82b200',
    previewWebp: '/media/previews/04-explorer-mounts-and-live-upload.webp',
    tag: 'Live Sync',
  },
  {
    id: 'live-analytics',
    title: 'On-Demand Live Analytics',
    duration: '0:13',
    caption: 'Zero idle CPU polling until clicked — displaying throughput, ICMP ping, SSD cache quota, and drive health.',
    videoUrl: 'https://github.com/user-attachments/assets/e3ada226-7363-4cf0-a74c-983a9a668fbc',
    previewWebp: '/media/previews/06-live-analytics-and-dashboard.webp',
    tag: 'Analytics',
  },
  {
    id: 'github-releases',
    title: 'Releases & SHA-256 Verification',
    duration: '0:20',
    caption: 'Download standalone Windows, Linux, and Android builds paired with verifiable SHA-256 checksums.',
    videoUrl: 'https://github.com/user-attachments/assets/086903cf-0b3d-42cf-8d85-70b5b985ab23',
    previewWebp: '/media/previews/05-github-release-download.webp',
    tag: 'Integrity',
  },
];

export interface ScreenshotSlide {
  id: string;
  src: string;
  label: string;
  title: string;
  caption: string;
  depth: number;
}

export const SCREENSHOT_SLIDES: ScreenshotSlide[] = [
  {
    id: 'explorer',
    src: '/media/screenshots/06_windows_explorer_mounts.png',
    label: 'Windows 11 Explorer',
    title: 'Real Local Disks with Live Capacity Bars',
    caption: 'Google Drive (G:, 5.00 TB) and dual TeraBox drives (I:, T:, 1.00 TB each) mounted simultaneously inside This PC.',
    depth: 1.0,
  },
  {
    id: 'disks',
    src: '/media/screenshots/01_disks_dashboard.png',
    label: 'Disks Dashboard',
    title: 'Unified Multi-Account Control Center',
    caption: 'Reorderable cards, persisted MountRequested state, one-click connect/disconnect, and drive-letter switching.',
    depth: 0.72,
  },
  {
    id: 'transfers',
    src: '/media/screenshots/05_transfer_center.png',
    label: 'Transfer Center',
    title: 'Cryptographically Confirmed Ledger',
    caption: 'Durable queue tracking MD5 / SHA-1 remote hashes, EMA speed smoothing, and safe non-destructive cancel.',
    depth: 0.56,
  },
  {
    id: 'analytics',
    src: '/media/screenshots/03_analytics_dashboard.png',
    label: 'On-Demand Analytics',
    title: 'Zero Idle Background Polling',
    caption: 'Per-mount latency probes, SSD cache pressure, and hardware footprint fetched strictly on demand.',
    depth: 0.85,
  },
  {
    id: 'options',
    src: '/media/screenshots/02_options_themes.png',
    label: 'Options & Themes',
    title: 'Smart Cache & Native Appearance',
    caption: 'Verified post-transfer retention policies, Windows startup toggle, and instant theme switching.',
    depth: 0.64,
  },
  {
    id: 'logs',
    src: '/media/screenshots/04_logs_diagnostics.png',
    label: 'Audit Logs',
    title: 'Secret-Redacted Local Diagnostics',
    caption: 'Bounded rotating logs with automatic scrubbing of tokens, cookies, and auth codes before disk write.',
    depth: 0.48,
  },
];
