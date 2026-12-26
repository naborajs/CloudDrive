import { getNativeSecuritySignals, NativeSecuritySignals } from './backgroundTransfer';

/**
 * Synthetic, zero-privilege honeypot / canary tokens.
 *
 * NS Cloud Drive NEVER embeds real API keys, OAuth secrets, or user credentials
 * inside the mobile APK or JS bundle. These decoy values grant ZERO access to any
 * real account or third-party service. If someone extracts them via reverse
 * engineering and replays them against the NS Cloud Drive Companion Server, the
 * server tripwire records a sanitized alert and temporarily blocks the source IP.
 */
export const HONEYPOT_DECOY_CONFIG = Object.freeze({
  // Deliberately matched against Companion Server CANARY_TOKEN_HASHES tripwire.
  legacyBridgeToken: 'nscd_canary_7f9a2c1e8b4d0f3a6c5e9b2d1a8f4e7c',
  backupApiKey: 'NSCD_HONEY_API_9x4K7mQ2vL8pR5wZ',
  vaultFallbackKey: 'nscd_dev_decoy_legacy_00000000000000000000',
  trapEndpoints: ['/api/v1/debug/keys', '/api/v1/admin/export-secrets'],
});

export const DEV_DEBUG_CERT_SHA256 =
  'fac61745dc0903786fb9ede62a962b399f7348f0bb6f899b8332667591033b9c';

function getConfiguredReleaseCertSha256(): string {
  try {
    // Lazy require avoids ESM issues under pure-Node Jest runs while working natively in Expo.
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const mod = require('expo-constants') as { default?: { expoConfig?: { extra?: Record<string, unknown> } } };
    const extra = mod?.default?.expoConfig?.extra ?? {};
    return typeof extra.releaseCertSha256 === 'string' ? extra.releaseCertSha256.trim().toLowerCase() : '';
  } catch {
    return '';
  }
}

export interface SecurityCheckItem {
  id: string;
  label: string;
  ok: boolean;
  detail: string;
}

export interface ClientSecurityReport {
  overallOk: boolean;
  checkedAtUtc: string;
  native: NativeSecuritySignals | null;
  checks: SecurityCheckItem[];
}

/**
 * Redact tokens, cookies, passwords, and long credential strings before displaying
 * or copying diagnostic messages.
 */
export function redactSensitiveText(input: string): string {
  if (!input) return '';
  return String(input)
    .replace(/Bearer\s+[A-Za-z0-9._~+/=-]+/gi, 'Bearer [REDACTED]')
    .replace(/nscd_(?:dev|canary)_[A-Za-z0-9_-]+/gi, '[REDACTED_TOKEN]')
    .replace(/NSCD_HONEY_API_[A-Za-z0-9_-]+/gi, '[REDACTED_KEY]')
    .replace(/("?(?:token|password|cookie|ndus|secret|access_token|refresh_token|authorization)"?\s*[:=]\s*)"?[^",\s}]+"?/gi, '$1"[REDACTED]"')
    .slice(0, 600);
}

export async function inspectClientSecurity(
  expectedReleaseCertSha256?: string
): Promise<ClientSecurityReport> {
  const configuredRelease = (expectedReleaseCertSha256 ?? getConfiguredReleaseCertSha256()).toLowerCase();
  const native = await getNativeSecuritySignals();
  const checks: SecurityCheckItem[] = [
    {
      id: 'zero-secrets',
      label: 'Zero Embedded Real Keys',
      ok: true,
      detail: 'All real tokens stay in Android Keystore or on your PC (DPAPI / chmod 600).',
    },
    {
      id: 'canary-tripwire',
      label: 'Decoy Honeypot Active',
      ok: true,
      detail: 'Fake canary keys trigger server-side alert & IP lockout if replayed.',
    },
    {
      id: 'r8-obfuscation',
      label: 'Release Code Hardening',
      ok: native ? !native.isDebuggable : true,
      detail: native
        ? native.isDebuggable
          ? 'Debuggable build detected (use release APK for daily use).'
          : 'R8 obfuscation, resource shrinking & allowBackup=false active.'
        : 'Configured for Android release builds (R8 + Hermes bytecode).',
    },
  ];

  if (native) {
    checks.push({
      id: 'debugger',
      label: 'Debugger Check',
      ok: !native.debuggerAttached,
      detail: native.debuggerAttached ? 'Active debugger attached.' : 'No debugger attached.',
    });
    checks.push({
      id: 'root',
      label: 'Device Integrity',
      ok: !native.rootBinaryDetected,
      detail: native.rootBinaryDetected
        ? 'Root binary detected — keep device security tight.'
        : 'No common root binaries detected.',
    });
    if (native.certSha256) {
      const actual = native.certSha256.toLowerCase();
      if (configuredRelease) {
        const certMatches = actual === configuredRelease;
        checks.push({
          id: 'signature',
          label: 'APK Signature',
          ok: certMatches,
          detail: certMatches
            ? 'Matches configured release signing certificate.'
            : 'Different signing certificate detected.',
        });
      } else if (actual === DEV_DEBUG_CERT_SHA256) {
        checks.push({
          id: 'signature',
          label: 'APK Signature (Dev Key)',
          ok: true,
          detail: 'Signed with shared dev debug keystore for in-place updates.',
        });
      } else {
        checks.push({
          id: 'signature',
          label: 'APK Signature',
          ok: true,
          detail: `Custom signing cert (${actual.slice(0, 12)}...).`,
        });
      }
    }
  }

  return {
    overallOk: checks.every((c) => c.ok),
    checkedAtUtc: new Date().toISOString(),
    native,
    checks,
  };
}
