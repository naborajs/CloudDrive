import { Platform } from 'react-native';
import * as FileSystem from 'expo-file-system/legacy';
import * as IntentLauncher from 'expo-intent-launcher';
import { guessMimeType } from './cacheManager';

const FLAG_GRANT_READ_URI_PERMISSION = 1;
const FLAG_ACTIVITY_NEW_TASK = 268435456;

export function isApkFileName(name: string): boolean {
  return /\.apk$/i.test(String(name || '').trim());
}

export async function installLocalApk(uri: string): Promise<{ ok: boolean; error?: string }> {
  try {
    if (Platform.OS !== 'android') {
      return { ok: false, error: 'APK installation is only available on Android.' };
    }
    const contentUri = uri.startsWith('content://') ? uri : await FileSystem.getContentUriAsync(uri);
    await IntentLauncher.startActivityAsync('android.intent.action.VIEW', {
      data: contentUri,
      type: 'application/vnd.android.package-archive',
      flags: FLAG_GRANT_READ_URI_PERMISSION | FLAG_ACTIVITY_NEW_TASK,
    });
    return { ok: true };
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : 'Could not launch Android installer.' };
  }
}

export async function saveFileToDeviceFolder(
  localUri: string,
  fileName: string
): Promise<{ ok: boolean; savedUri?: string; error?: string }> {
  try {
    if (Platform.OS !== 'android') {
      return { ok: false, error: 'Saving to a chosen folder is supported on Android.' };
    }
    const perm = await FileSystem.StorageAccessFramework.requestDirectoryPermissionsAsync();
    if (!perm.granted || !perm.directoryUri) {
      return { ok: false, error: 'Folder selection cancelled.' };
    }
    const mime = guessMimeType(fileName);
    const destUri = await FileSystem.StorageAccessFramework.createFileAsync(
      perm.directoryUri,
      fileName,
      mime === '*/*' ? 'application/octet-stream' : mime
    );
    const b64 = await FileSystem.readAsStringAsync(localUri, {
      encoding: FileSystem.EncodingType.Base64,
    });
    await FileSystem.writeAsStringAsync(destUri, b64, {
      encoding: FileSystem.EncodingType.Base64,
    });
    return { ok: true, savedUri: destUri };
  } catch (err) {
    return {
      ok: false,
      error: err instanceof Error ? err.message : 'Failed to save file to device folder.',
    };
  }
}
