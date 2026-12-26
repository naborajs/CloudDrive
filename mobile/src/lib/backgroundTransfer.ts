import { NativeModules, Platform } from 'react-native';

interface NativeTransferKeepAlive {
  start(title: string, body: string, progress: number): void;
  update(title: string, body: string, progress: number): void;
  stop(): void;
  showCompleteNotification(title: string, body: string): void;
  isIgnoringBatteryOptimizations(): Promise<boolean>;
  requestBatteryOptimizationExemption(): Promise<boolean>;
  discoverCompanionOnLan?(timeoutMs: number): Promise<string>;
  getSecuritySignals?(): Promise<string>;
}

export interface DiscoveredCompanion {
  pcName: string;
  port?: number;
  endpoints: string[];
  tunnelUrl?: string;
}

export interface NativeSecuritySignals {
  isDebuggable: boolean;
  debuggerAttached: boolean;
  rootBinaryDetected: boolean;
  certSha256: string;
  buildTags: string;
}

const nativeMod: NativeTransferKeepAlive | undefined =
  Platform?.OS === 'android' ? (NativeModules?.TransferKeepAlive as NativeTransferKeepAlive | undefined) : undefined;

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

export async function discoverCompanionOnLan(timeoutMs = 1500): Promise<DiscoveredCompanion[]> {
  if (!nativeMod?.discoverCompanionOnLan) return [];
  try {
    const raw = await nativeMod.discoverCompanionOnLan(timeoutMs);
    const parsed = JSON.parse(raw || '[]');
    if (!Array.isArray(parsed)) return [];
    return parsed
      .filter((x): x is Record<string, unknown> => Boolean(x && typeof x === 'object'))
      .map((x) => ({
        pcName: String(x.pcName || 'Desktop PC').slice(0, 48),
        port: typeof x.port === 'number' ? x.port : undefined,
        endpoints: Array.isArray(x.endpoints)
          ? x.endpoints.filter(
              (e): e is string =>
                typeof e === 'string' &&
                /^http:\/\/(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|169\.254\.)\d{1,3}\.\d{1,3}:\d{1,5}$/.test(
                  e.trim()
                )
            )
          : [],
      }))
      .filter((x) => x.endpoints.length > 0);
  } catch {
    return [];
  }
}

export async function getNativeSecuritySignals(): Promise<NativeSecuritySignals | null> {
  if (!nativeMod?.getSecuritySignals) return null;
  try {
    const raw = await nativeMod.getSecuritySignals();
    const parsed = JSON.parse(raw || '{}');
    if (!parsed || typeof parsed !== 'object') return null;
    return {
      isDebuggable: Boolean(parsed.isDebuggable),
      debuggerAttached: Boolean(parsed.debuggerAttached),
      rootBinaryDetected: Boolean(parsed.rootBinaryDetected),
      certSha256: typeof parsed.certSha256 === 'string' ? parsed.certSha256.toLowerCase() : '',
      buildTags: typeof parsed.buildTags === 'string' ? parsed.buildTags : '',
    };
  } catch {
    return null;
  }
}
