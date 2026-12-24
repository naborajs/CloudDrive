import * as SecureStore from 'expo-secure-store';

const STORE_OPTIONS: SecureStore.SecureStoreOptions = {
  keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
};

function sanitizeKeySegment(raw: string): string {
  const cleaned = String(raw ?? '').replace(/[^A-Za-z0-9._-]/g, '_');
  if (!cleaned) {
    throw new Error('SecureStore key identifier must not be empty.');
  }
  return cleaned.slice(0, 128);
}

function deviceTokenKey(deviceId: string): string {
  return `nscd.device.token.${sanitizeKeySegment(deviceId)}`;
}

function syncedAccountsKey(deviceId: string): string {
  return `nscd.device.accounts.${sanitizeKeySegment(deviceId)}`;
}

function standaloneCredKey(accountId: string): string {
  return `nscd.cloud.cred.${sanitizeKeySegment(accountId)}`;
}

export async function saveDeviceToken(deviceId: string, token: string): Promise<void> {
  await SecureStore.setItemAsync(deviceTokenKey(deviceId), token, STORE_OPTIONS);
}

export async function getDeviceToken(deviceId: string): Promise<string | null> {
  return SecureStore.getItemAsync(deviceTokenKey(deviceId), STORE_OPTIONS);
}

export async function deleteDeviceToken(deviceId: string): Promise<void> {
  await SecureStore.deleteItemAsync(deviceTokenKey(deviceId), STORE_OPTIONS);
}

export async function saveSyncedAccounts(deviceId: string, accountsJson: string): Promise<void> {
  await SecureStore.setItemAsync(syncedAccountsKey(deviceId), accountsJson, STORE_OPTIONS);
}

export async function getSyncedAccounts(deviceId: string): Promise<string | null> {
  return SecureStore.getItemAsync(syncedAccountsKey(deviceId), STORE_OPTIONS);
}

export async function deleteSyncedAccounts(deviceId: string): Promise<void> {
  await SecureStore.deleteItemAsync(syncedAccountsKey(deviceId), STORE_OPTIONS);
}

export async function saveStandaloneCredential(accountId: string, secretJson: string): Promise<void> {
  await SecureStore.setItemAsync(standaloneCredKey(accountId), secretJson, STORE_OPTIONS);
}

export async function getStandaloneCredential(accountId: string): Promise<string | null> {
  return SecureStore.getItemAsync(standaloneCredKey(accountId), STORE_OPTIONS);
}

export async function deleteStandaloneCredential(accountId: string): Promise<void> {
  await SecureStore.deleteItemAsync(standaloneCredKey(accountId), STORE_OPTIONS);
}
