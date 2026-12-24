export type StandaloneProviderId = 'gdrive' | 'terabox' | 'vps' | 's3' | 'mega' | 'proton';

export interface StandaloneProviderInfo {
  id: StandaloneProviderId;
  name: string;
  authFlow: string;
  storageKey: string;
  defaultCapacityLabel: string;
}

export const STANDALONE_PROVIDERS: StandaloneProviderInfo[] = [
  { id: 'gdrive', name: 'Google Drive', authFlow: 'OAuth 2.0 + PKCE', storageKey: 'nscd_cred_gdrive', defaultCapacityLabel: '15 GB free tier' },
  { id: 'terabox', name: 'TeraBox', authFlow: 'Embedded WebView session', storageKey: 'nscd_cred_terabox', defaultCapacityLabel: '1 TB free tier' },
  { id: 'vps', name: 'VPS (SSH/SFTP)', authFlow: 'Ed25519 key or password', storageKey: 'nscd_cred_vps', defaultCapacityLabel: 'Self-hosted' },
  { id: 's3', name: 'S3 Compatible', authFlow: 'Access key + secret', storageKey: 'nscd_cred_s3', defaultCapacityLabel: 'Bucket metered' },
  { id: 'mega', name: 'MEGA', authFlow: 'Session key', storageKey: 'nscd_cred_mega', defaultCapacityLabel: '20 GB free tier' },
  { id: 'proton', name: 'Proton Drive', authFlow: 'SRP encrypted session', storageKey: 'nscd_cred_proton', defaultCapacityLabel: '5 GB free tier' },
];
