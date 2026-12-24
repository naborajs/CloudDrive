import { NativeModules, Platform } from 'react-native';

interface NativeTransferKeepAlive {
  start(title: string, body: string, progress: number): void;
  update(title: string, body: string, progress: number): void;
  stop(): void;
  showCompleteNotification(title: string, body: string): void;
  isIgnoringBatteryOptimizations(): Promise<boolean>;
  requestBatteryOptimizationExemption(): Promise<boolean>;
}

const nativeMod: NativeTransferKeepAlive | undefined =
  Platform.OS === 'android' ? (NativeModules.TransferKeepAlive as NativeTransferKeepAlive | undefined) : undefined;

export function startKeepAliveService(title: string, body: string, progressPct: number): void {
  try {
    nativeMod?.start(title, body, Math.max(-1, Math.min(100, Math.round(progressPct))));
  } catch {
    // Non-fatal on web/iOS/test
  }
}

export function updateKeepAliveService(title: string, body: string, progressPct: number): void {
  try {
    nativeMod?.update(title, body, Math.max(-1, Math.min(100, Math.round(progressPct))));
  } catch {
    // Non-fatal
  }
}

export function stopKeepAliveService(): void {
  try {
    nativeMod?.stop();
  } catch {
    // Non-fatal
  }
}

export function notifyTransferComplete(title: string, body: string): void {
  try {
    nativeMod?.showCompleteNotification(title, body);
  } catch {
    // Non-fatal
  }
}

export async function isIgnoringBatteryOptimizations(): Promise<boolean> {
  if (!nativeMod) return true;
  try {
    return await nativeMod.isIgnoringBatteryOptimizations();
  } catch {
    return false;
  }
}

export async function requestBatteryOptimizationExemption(): Promise<boolean> {
  if (!nativeMod) return false;
  try {
    return await nativeMod.requestBatteryOptimizationExemption();
  } catch {
    return false;
  }
}
