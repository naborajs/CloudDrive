export interface ProviderSpec {
  id: 'gdrive' | 'terabox' | 'vps' | 'proton' | 'mega' | 's3';
  name: string;
  shortName: string;
  defaultDrive: string;
  secondaryDrive?: string;
  icon: string;
  auth: string;
  backend: string;
  highlight: string;
  color: string;
  orbitAngle: number;
  orbitRadius: number;
  orbitHeight: number;
  defaultUsedGB: number;
  defaultTotalGB: number;
  warning?: string;
}

export const CLOUD_PROVIDERS: ProviderSpec[] = [
  {
    id: 'gdrive',
    name: 'Google Drive',
    shortName: 'GDrive',
    defaultDrive: 'G:',
    icon: '/media/logos/googledrive.png',
    auth: 'OAuth 2.0 PKCE Loopback (127.0.0.1:53682)',
    backend: 'rclone gdrive + live API quota bars',
    highlight: 'Multi-account isolated DPAPI tokens with 32M chunk tuning.',
    color: '#3B82F6',
    orbitAngle: 0,
    orbitRadius: 2.48,
    orbitHeight: 0.48,
    defaultUsedGB: 20,
    defaultTotalGB: 5000,
  },
  {
    id: 'terabox',
    name: 'TeraBox',
    shortName: 'TeraBox',
    defaultDrive: 'T:',
    secondaryDrive: 'I:',
    icon: '/media/logos/terabox.png',
    auth: 'Built-in multi-tenant TeraBoxBridge.exe (WebDAV)',
    backend: 'No external cpx.exe needed on Windows; direct rclone on Linux',
    highlight: 'Concurrent multi-account serving with 30s cache TTL pruning.',
    color: '#22C55E',
    orbitAngle: Math.PI / 3,
    orbitRadius: 2.58,
    orbitHeight: -0.32,
    defaultUsedGB: 10,
    defaultTotalGB: 1024,
    warning: 'Free tier enforces a 4.0 GB single-file upload limit.',
  },
  {
    id: 'vps',
    name: 'Linux VPS / SFTP',
    shortName: 'VPS',
    defaultDrive: 'V:',
    icon: '/media/logos/vps.png',
    auth: 'SSH / SFTP (PEM/OpenSSH key or password)',
    backend: '4-stream SFTP + AgentTransferBridge.ps1',
    highlight: 'Mount remote servers locally with direct AI agent transfer hooks.',
    color: '#06B6D4',
    orbitAngle: (2 * Math.PI) / 3,
    orbitRadius: 2.45,
    orbitHeight: 0.62,
    defaultUsedGB: 42,
    defaultTotalGB: 200,
  },
  {
    id: 'proton',
    name: 'Proton Drive',
    shortName: 'Proton',
    defaultDrive: 'P:',
    icon: '/media/logos/protondrive.png',
    auth: 'Zero-knowledge SRP + TOTP 2FA',
    backend: 'ProviderContract.ps1 unified restore path',
    highlight: 'End-to-end encrypted storage with DPAPI-secured credentials.',
    color: '#8B5CF6',
    orbitAngle: Math.PI,
    orbitRadius: 2.55,
    orbitHeight: -0.45,
    defaultUsedGB: 1.8,
    defaultTotalGB: 5,
  },
  {
    id: 'mega',
    name: 'MEGA',
    shortName: 'MEGA',
    defaultDrive: 'M:',
    icon: '/media/logos/mega.png',
    auth: 'Native rclone MEGA backend (E2EE)',
    backend: 'Multi-account safe, DPAPI-protected',
    highlight: '20 GB free end-to-end encrypted cloud storage mounted as M:.',
    color: '#EF4444',
    orbitAngle: (4 * Math.PI) / 3,
    orbitRadius: 2.48,
    orbitHeight: 0.36,
    defaultUsedGB: 6.4,
    defaultTotalGB: 20,
  },
  {
    id: 's3',
    name: 'S3 / R2 / MinIO',
    shortName: 'S3 / R2',
    defaultDrive: 'S:',
    icon: '/media/logos/s3.png',
    auth: 'Access key + custom endpoint & bucket',
    backend: 'AWS S3, Cloudflare R2, MinIO, Wasabi, Metal',
    highlight: 'Compatible with any S3 API object bucket worldwide.',
    color: '#F59E0B',
    orbitAngle: (5 * Math.PI) / 3,
    orbitRadius: 2.58,
    orbitHeight: -0.2,
    defaultUsedGB: 185,
    defaultTotalGB: 1000,
  },
];

export const VERIFIED_BENCHMARK = {
  before: {
    privWsMB: 42.42,
    wsMB: 211.55,
    commitMB: 481.44,
  },
  after: {
    privWsMB: 21.62,
    wsMB: 35.12,
    commitMB: 142.12,
  },
  wsReductionPct: 83.4,
  commitReductionPct: 70.5,
  drivesTested: ['G:', 'I:', 'T:', 'V:'],
  latenciesMs: [
    { drive: 'G:\\', provider: 'Google Drive', ms: 2.5 },
    { drive: 'I:\\', provider: 'TeraBox #1', ms: 1.0 },
    { drive: 'T:\\', provider: 'TeraBox #2', ms: 0.7 },
    { drive: 'V:\\', provider: 'Linux VPS', ms: 1.9 },
  ],
};
