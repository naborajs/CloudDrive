import { PermissionsAndroid, Platform } from 'react-native';

export type NotificationPermissionState = 'granted' | 'denied' | 'unsupported';

const POST_NOTIFICATIONS_PERMISSION = 'android.permission.POST_NOTIFICATIONS' as const;

export async function getNotificationPermissionState(): Promise<NotificationPermissionState> {
  if (Platform.OS !== 'android') return 'unsupported';
  const apiLevel = typeof Platform.Version === 'number' ? Platform.Version : parseInt(String(Platform.Version), 10);
  if (!Number.isFinite(apiLevel) || apiLevel < 33) return 'granted';
  try {
    const ok = await PermissionsAndroid.check(POST_NOTIFICATIONS_PERMISSION);
    return ok ? 'granted' : 'denied';
  } catch {
    return 'denied';
  }
}

export async function requestNotificationPermission(): Promise<NotificationPermissionState> {
  if (Platform.OS !== 'android') return 'unsupported';
  const apiLevel = typeof Platform.Version === 'number' ? Platform.Version : parseInt(String(Platform.Version), 10);
  if (!Number.isFinite(apiLevel) || apiLevel < 33) return 'granted';
  try {
    const res = await PermissionsAndroid.request(POST_NOTIFICATIONS_PERMISSION, {
      title: 'Enable Update & Backup Notifications',
      message: 'Allow NS Cloud Drive to notify you when new app updates arrive or background backups finish.',
      buttonPositive: 'Allow',
      buttonNegative: 'Not Now',
    });
    return res === PermissionsAndroid.RESULTS.GRANTED ? 'granted' : 'denied';
  } catch {
    return 'denied';
  }
}
