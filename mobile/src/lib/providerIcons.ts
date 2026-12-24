const GDRIVE_ICON: number = require('../../assets/providers/googledrive.png');
const TERABOX_ICON: number = require('../../assets/providers/terabox.png');
const VPS_ICON: number = require('../../assets/providers/vps.png');
const MEGA_ICON: number = require('../../assets/providers/mega.png');
const PROTON_ICON: number = require('../../assets/providers/protondrive.png');
const S3_ICON: number = require('../../assets/providers/s3.png');
const PC_ICON: number = require('../../assets/providers/harddrive.png');
const APP_ICON: number = require('../../assets/providers/clouddrive.png');

export function getProviderIconSource(providerId: string): number {
  const key = String(providerId || '').toLowerCase();
  if (key.includes('google') || key === 'gdrive' || key === 'gd') return GDRIVE_ICON;
  if (key.includes('tera') || key === 'tb') return TERABOX_ICON;
  if (key.includes('vps') || key.includes('sftp') || key.includes('ssh')) return VPS_ICON;
  if (key.includes('mega')) return MEGA_ICON;
  if (key.includes('proton')) return PROTON_ICON;
  if (key === 's3' || key.includes('aws') || key.includes('bucket')) return S3_ICON;
  if (key.includes('pc') || key.includes('local') || key.includes('disk') || key === 'phone' || key === 'sd') {
    return PC_ICON;
  }
  return APP_ICON;
}
