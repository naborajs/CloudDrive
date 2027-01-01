export interface ReleaseAssetInfo {
  name: string;
  kind: 'win_zip' | 'win_exe' | 'linux_tar' | 'android_apk' | 'checksum' | 'other';
  label: string;
  platform: 'Windows x64' | 'Linux x64' | 'Android' | 'Checksum' | 'Other';
  description: string;
  downloadUrl: string;
  sizeBytes: number;
  downloadCount: number;
  sha256Url?: string;
}

export interface ReleaseInfo {
  tagName: string;
  version: string;
  name: string;
  publishedAt: string;
  htmlUrl: string;
  body: string;
  zipballUrl?: string;
  tarballUrl?: string;
  assets: ReleaseAssetInfo[];
}

export const FALLBACK_RELEASE: ReleaseInfo = {
  tagName: 'v2.2.13',
  version: '2.2.13',
  name: 'NS Cloud Drive v2.2.13',
  publishedAt: '2026-12-30T20:08:00Z',
  htmlUrl: 'https://github.com/naborajs/CloudDrive/releases/tag/v2.2.13',
  body: 'Telemetry v2 accuracy (true binary downloads, returning users, native Android/iOS platform pings), Azure Blue (Light/Dark) theme across desktop, mobile & web, NishDrop P2P Protocol v1, in-app Report a Problem, and SHA-256 verified auto-updates.',
  zipballUrl: 'https://github.com/naborajs/CloudDrive/archive/refs/tags/v2.2.13.zip',
  tarballUrl: 'https://github.com/naborajs/CloudDrive/archive/refs/tags/v2.2.13.tar.gz',
  assets: [
    {
      name: 'NSCloudDrive-v2.2.13-Windows-x64.zip',
      kind: 'win_zip',
      label: 'Windows Portable ZIP',
      platform: 'Windows x64',
      description: 'Desktop WPF app + pure-C# 24/7 daemon + built-in TeraBoxWebDavBridge.',
      downloadUrl: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Windows-x64.zip',
      sha256Url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Windows-x64.zip.sha256',
      sizeBytes: 0,
      downloadCount: 362,
    },
    {
      name: 'NSCloudDrive.exe',
      kind: 'win_exe',
      label: 'Windows Launcher EXE',
      platform: 'Windows x64',
      description: '64-bit native .NET 4.8 launcher & 24/7 tray/watchdog/webhook daemon.',
      downloadUrl: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive.exe',
      sha256Url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive.exe.sha256',
      sizeBytes: 0,
      downloadCount: 300,
    },
    {
      name: 'NSCloudDrive-v2.2.13-Linux-x64.tar.gz',
      kind: 'linux_tar',
      label: 'Linux CLI + Web UI',
      platform: 'Linux x64',
      description: 'Headless pwsh CLI, FUSE 3 mounts, systemd user units & local Python Web UI.',
      downloadUrl: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Linux-x64.tar.gz',
      sha256Url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Linux-x64.tar.gz.sha256',
      sizeBytes: 0,
      downloadCount: 57,
    },
    {
      name: 'NSCloudDrive-v2.2.13-Android.apk',
      kind: 'android_apk',
      label: 'Android Companion APK',
      platform: 'Android',
      description: 'Signed arm64-v8a companion app: QR pairing, standalone E2EE clouds & P2P.',
      downloadUrl: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Android.apk',
      sha256Url: 'https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Android.apk.sha256',
      sizeBytes: 0,
      downloadCount: 29,
    },
  ],
};
