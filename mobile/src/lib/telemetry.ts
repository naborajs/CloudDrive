import * as Crypto from 'expo-crypto';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';

const TELEMETRY_ENDPOINT = 'https://api.naborajs.me/functions/v1/clouddrive-ping';
const STATE_KEY = 'nscd_mobile_telemetry_state';
const MIN_INTERVAL_MS = 24 * 60 * 60 * 1000;

interface TelemetryState {
  installId: string;
  lastPingUtc?: string;
}

export interface TelemetryPingResult {
  sent: boolean;
  reason: 'ok' | 'disabled' | 'cooldown' | 'network_error' | 'rejected';
}

export async function buildTelemetryPayload(
  installId: string,
  version: string,
  platformOverride?: string
): Promise<{ hash: string; version: string; platform: string }> {
  const cleanVer = /^[0-9A-Za-z._-]{1,24}$/.test(version.trim()) ? version.trim() : 'unknown';
  const rawPlat = (platformOverride ?? Platform.OS).toLowerCase();
  // Match backend allowlist cleanly (windows | linux | unknown; backend also ready for android/ios if enabled)
  const plat = ['android', 'ios', 'windows', 'linux'].includes(rawPlat) ? rawPlat : 'unknown';
  const hash = (
    await Crypto.digestStringAsync(Crypto.CryptoDigestAlgorithm.SHA256, `nscd-install:${installId.trim()}`)
  ).toLowerCase();
  return { hash, version: cleanVer, platform: plat };
}

export async function sendAnonymousUsagePing(
  version: string,
  enabled: boolean,
  fetchImpl: typeof fetch = fetch,
  force = false
): Promise<TelemetryPingResult> {
  if (!enabled) return { sent: false, reason: 'disabled' };

  let st: TelemetryState | null = null;
  try {
    const raw = await AsyncStorage.getItem(STATE_KEY);
    if (raw) st = JSON.parse(raw) as TelemetryState;
  } catch {
    st = null;
  }
  let installId = '';
  if (st && typeof st.installId === 'string' && st.installId.trim()) {
    installId = st.installId;
  } else {
    const rnd = await Crypto.getRandomBytesAsync(16);
    installId = Array.from(rnd)
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');
  }

  if (!force && st?.lastPingUtc) {
    const lastMs = Date.parse(st.lastPingUtc);
    if (Number.isFinite(lastMs) && Date.now() - lastMs < MIN_INTERVAL_MS) {
      return { sent: false, reason: 'cooldown' };
    }
  }

  const payload = await buildTelemetryPayload(installId, version);
  const primaryBody = JSON.stringify(payload);
  const fallbackBody = JSON.stringify({ ...payload, platform: 'unknown' });

  // Retry transient network/429/5xx errors with the original payload and backoff.
  // Fall back to platform='unknown' only if the backend rejects the mobile platform name (400/422).
  let ok = false;
  let lastReason: 'network_error' | 'rejected' = 'network_error';
  let triedPlatformFallback = false;

  for (let attempt = 1; attempt <= 2; attempt++) {
    const bodyToSend = triedPlatformFallback ? fallbackBody : primaryBody;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 7000);
    try {
      const resp = await fetchImpl(TELEMETRY_ENDPOINT, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: bodyToSend,
        signal: controller.signal,
      });
      if (resp.ok) {
        ok = true;
        break;
      }
      if (
        !triedPlatformFallback &&
        (resp.status === 400 || resp.status === 422) &&
        (payload.platform === 'android' || payload.platform === 'ios')
      ) {
        triedPlatformFallback = true;
        lastReason = 'rejected';
        continue;
      }
      if ((resp.status === 429 || resp.status >= 500) && attempt < 2) {
        lastReason = 'rejected';
        await new Promise((r) => setTimeout(r, 350));
        continue;
      }
      lastReason = 'rejected';
      break;
    } catch {
      lastReason = 'network_error';
      if (attempt < 2) {
        await new Promise((r) => setTimeout(r, 350));
      }
    } finally {
      clearTimeout(timer);
    }
  }

  if (!ok) return { sent: false, reason: lastReason };

  try {
    await AsyncStorage.setItem(
      STATE_KEY,
      JSON.stringify({ installId, lastPingUtc: new Date().toISOString() })
    );
  } catch {
    // Non-fatal
  }
  return { sent: true, reason: 'ok' };
}
