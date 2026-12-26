# NS Cloud Drive — Security Hardening & Anti-Reverse-Engineering Guide

> **Honest security principle:** No client-side obfuscation can make reverse engineering *mathematically impossible* on hardware an attacker physically owns. Real security comes from **keeping zero real secrets in the client**, verifying every request on the server, and layering defense-in-depth protections so tampering yields **only useless decoy keys and locked-out IPs**.

## 1. Secretless Client Architecture (Real Protection)
- **Zero embedded real API keys:** The Android APK, JS/Hermes bundle, and desktop launcher contain **zero** real Google, TeraBox, Supabase service-role, or OAuth client secrets.
- **Per-device CSPRNG tokens:** Each paired phone receives a unique `nscd_dev_...` bearer token stored exclusively in **Android Keystore (`expo-secure-store`)**. The PC stores **only the SHA-256 hash** in `paired-devices.json` (`chmod 600` on Linux, DPAPI-protected profile on Windows).
- **One-time E2EE key sync:** When `Sync cloud keys (E2EE)` is enabled during pairing, real credentials are pushed to loopback-only RAM (`/api/v1/admin/sync-bundle`), encrypted with X25519 + HKDF-SHA256 + AES-256-GCM (AAD purpose-separated), and wiped immediately after a single fetch.

## 2. Anti-Reverse-Engineering Build Hardening (Android)
- **R8 / ProGuard shrinking & obfuscation (`minifyEnabled true`, `shrinkResources true`)** enabled in `mobile/android/app/build.gradle`, `mobile/plugins/withNsCloudNative.js`, and `mobile/plugins/android/proguard-rules.pro`.
- **Debug log stripping:** `-assumenosideeffects` strips `Log.v`, `Log.d`, and `Log.i` from release APKs.
- **Hermes bytecode:** Ships compiled Hermes bytecode instead of plain JavaScript source.
- **`android:allowBackup="false"`:** Prevents ADB backup extraction of local app metadata.
- **Runtime integrity diagnostics (`getSecuritySignals` + `inspectClientSecurity`):** Checks debuggable flag, attached debugger, common root binary paths, and APK signing certificate SHA-256 (honestly identifying dev debug keystores vs configured release certificates via `extra.releaseCertSha256`) — surfaced under **Settings → Security & Protection**.

## 3. Honeypot / Canary Decoy Tripwire
- `mobile/src/lib/securityHardening.ts` exposes **synthetic, zero-privilege decoy tokens** (`HONEYPOT_DECOY_CONFIG`: `nscd_canary_*`, `NSCD_HONEY_API_*`, decoy trap endpoints).
- These decoys **never** grant access to any real cloud provider, account, or database.
- On the Companion Server (`src/companion/companion_server.py`), presenting any canary token or hitting trap endpoints (`/api/v1/debug/keys`, `/api/v1/admin/export-secrets`, `/api/v1/keys/dump`, `/api/v1/internal/tokens`):
  1. Logs a **sanitized security event** (timestamp, IP, path, user-agent — zero secrets).
  2. **Blocks the source IP for 15 minutes** (loopback excluded for admin safety).
  3. Returns generic `401`/`404` responses without confirming the trap.
- General auth brute-force protection locks any non-loopback IP for 60s after 20 failed auth attempts inside 60s. Note: if traffic enters through a local reverse proxy (`cloudflared` / `nginx` on `127.0.0.1`), configure rate limiting at the proxy/WAF layer as well because loopback is excluded from automatic lockouts to prevent locking out the local Desktop admin UI.
- Hardened response headers on all JSON responses: `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`.

## 4. Safe LAN Auto-Discovery & Error Recovery
- Read-only UDP discovery responder (`0.0.0.0:58409`) answers exact `NSCD_DISCOVER_V1` probes with non-secret LAN JSON (`pcName`, `port`, `endpoints` — no tokens, secrets, or `tunnelUrl`), rate-limited to 5 replies / 10s per IP with bounded rate-limit memory.
- Android validates that discovered LAN endpoints use `http://` targeting private/link-local/CGNAT IPv4 matching the UDP packet's source IP.
- **Zero-exposure cryptographic proof before sending tokens:** Before sending `Authorization: Bearer` to any newly discovered LAN endpoint, the phone calls `POST /api/v1/health/prove` with `{ deviceId, nonce }`. Only the real paired PC holding that device's `tokenHash` can return the matching `HMAC-SHA256(tokenHash, "nscd-prove-v1:<deviceId>:<nonce>")`, preventing rogue LAN devices from stealing bearer tokens.
- Global `AppErrorBoundary` catches unexpected UI errors and offers `Try Again` + `Share Safe Diagnostic` with automatic `redactSensitiveText()` scrubbing.
