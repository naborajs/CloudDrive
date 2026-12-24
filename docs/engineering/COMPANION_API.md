# NS Cloud Drive Companion API (`v1`)

Shared REST + optional WebSocket-ready event contract consumed by both the **Liquid-Glass Mobile Web / PWA** (`src/web/`) and the **Native Android Expo App** (`mobile/`).

## 1. Security & Trust Model

1. **Default Off & LAN-Only:** The Companion server is **disabled by default** (`CompanionEnabled = false`). When enabled, it binds to a random ephemeral port (`0` → OS-assigned) on LAN or loopback only. Internet access requires an explicit user-configured **Tailscale** (`100.64.0.0/10`) or **Cloudflare Tunnel** URL.
2. **Zero Secrets in QR Codes:** The QR payload encodes **only**:
   ```json
   {
     "v": 1,
     "pairingId": "<random-uuid>",
     "serverPubKey": "<base64url-x25519-raw-32B>",
     "endpoints": ["http://192.168.1.42:54321", "http://100.x.y.z:54321"],
     "expiresAt": "2026-12-24T12:02:00Z"
   }
   ```
   No OAuth tokens, TeraBox cookies, API keys, session bearer tokens, or confirmation PIN ever appear in the QR code. The 6-digit PIN is displayed **out-of-band** on the Desktop UI only.
3. **Short-Lived X25519 Handshake (2-min TTL):**
   - Mobile generates an ephemeral X25519 keypair and calls `POST /api/v1/pair/handshake` with `{ pairingId, clientPubKey, pin, deviceName, mode }`.
   - Server enforces **2-minute TTL**, **single-use replay rejection**, **RFC 7748 all-zero shared-secret rejection**, and **max 5 wrong-PIN attempts**.
   - Desktop UI displays an explicit **Allow / Deny** prompt showing `deviceName`, requested mode (`pc-bridge` or `e2ee-sync`), and the 6-digit PIN.
   - Loopback admin endpoints (`/pair/start`, `/pair/approve`, `/pair/deny`, `/devices`, `DELETE /devices/<id>`) require a per-run CSPRNG `X-NSCD-Admin-Token` header (written `0600` to `state/companion-admin.token`) plus strict loopback `Host`/`Origin`/`Sec-Fetch-Site` validation.
   - Only after Desktop calls `POST /api/v1/pair/approve`, the server derives a shared key (`HKDF-SHA256`), issues a random bearer token (`nscd_dev_<...>`) returned **once** to the phone via `GET /api/v1/pair/status/<pairingId>` (AES-256-GCM encrypted with purpose AAD `nsclouddrive-v1:grant`), and persists **only its SHA-256 hash** in `paired-devices.json` (`chmod 600` / DPAPI-ACL protected).
4. **Two Connection Modes:**
   - **Mode A — `pc-bridge` (Default, Recommended):** Phone accesses allowlisted PC folders and mounted cloud drives through the PC. Zero cloud credentials leave the PC.
   - **Mode B — `e2ee-sync` (Optional):** After explicit Desktop approval, the server sends a one-time **AES-256-GCM** encrypted account bundle (purpose AAD `nsclouddrive-v1:sync`) using the X25519-derived session key (5-minute TTL) so the phone can store accounts in Android Keystore for PC-off standalone mode.
5. **Allowlisted PC Folders & Path Traversal Defense:**
   - Every local path resolves through `realpath` + `commonpath` against the user's explicit `CompanionAllowedFolders` (re-validated immediately before final upload move to block TOCTOU symlink swaps).
   - OS system roots (`C:\Windows`, `C:\Program Files`, `C:\ProgramData`, env-derived roots, `/etc`, `/proc`, `/sys`, `/dev`, `/boot`, `/root`), `.ssh`, and NS Cloud Drive `credentials`/`config`/`state` directories are **hard-blocked** even if added manually.
6. **Instant Revocation:** `DELETE /api/v1/devices/<deviceId>` deletes the stored token hash immediately, and `authenticate_device()` also reloads `paired-devices.json` whenever its mtime/size changes on disk so desktop revocations apply instantly without restart.
7. **Browser PWA Access:** `companion_server.py` does not emit permissive CORS headers; the Mobile Web/PWA (`src/web/`) talks to its own same-origin server.

## 2. Endpoints

| Method | Path | Auth | Purpose |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/health` | Public | Server version, protocol `v1`, pairing enabled |
| `POST` | `/api/v1/pair/start` | Desktop loopback | Start 2-min X25519 pairing session; returns QR payload, 8-letter code & PIN |
| `POST` | `/api/v1/pair/handshake` | Pairing ID + PIN | Mobile submits ephemeral X25519 public key + device name |
| `POST` | `/api/v1/pair/code` | Active 8-letter code | Mobile pairs via 8-letter code (only valid while Desktop window is open) |
| `POST` | `/api/v1/pair/approve` | Desktop loopback | User approves pairing session (`pc-bridge` or `e2ee-sync`) |
| `POST` | `/api/v1/pair/deny` | Desktop loopback | User denies & burns pairing session |
| `GET` | `/api/v1/pair/status/<pairingId>` | Pairing ID | Mobile polls approval; receives encrypted session token once |
| `GET` | `/api/v1/devices` | Desktop loopback | Lists paired devices (never returns raw token hashes) |
| `DELETE` | `/api/v1/devices/<deviceId>` | Desktop loopback | Instantly revokes a paired device |
| `POST` | `/api/v1/devices/self/revoke` | Device Bearer | Mobile device revokes itself immediately |
| `GET` | `/api/v1/drives` | Device Bearer | Lists allowlisted PC roots + configured cloud accounts |
| `GET` | `/api/v1/files?drive=<id>&path=<rel>` | Device Bearer | Lists directory entries (strict traversal + allowlist check) |
| `GET` | `/api/v1/download?drive=<id>&path=<rel>` | Device Bearer | Streams file with HTTP `Range` (`206 Partial Content`) support |
| `POST` | `/api/v1/upload/init` | Device Bearer | Initializes chunked upload (`drive`, `path`, `size`, `sha256`) |
| `PUT` | `/api/v1/upload/chunk?uploadId=<id>&offset=<n>` | Device Bearer | Appends/writes verified byte chunk |
| `POST` | `/api/v1/upload/complete` | Device Bearer | Verifies final byte size & SHA-256 before atomic move |
| `GET` | `/api/v1/transfers` | Device Bearer | Returns live transfer queue summary |
| `GET` | `/api/v1/stats` | Device Bearer | Returns bandwidth totals, cache size, storage summary & share count |
| `POST` | `/api/v1/cache/clear` | Device Bearer | Clears temporary PC/server cache (`scope`: `pc` \| `server`) |
| `GET` / `POST` | `/api/v1/shares` | Device Bearer | List or create monitored revocable share links |
| `DELETE` | `/api/v1/shares/<shareId>` | Device Bearer | Instantly revokes a share link |
| `POST` | `/api/v1/sync/accounts` | Device Bearer (`e2ee-sync`) | Returns AES-256-GCM encrypted account bundle once |
| `GET` | `/api/v1/pair/pending` | Loopback Admin | Lists active `pending_approval` sessions for Desktop Allow/Deny modal |
| `POST` | `https://api.naborajs.me/functions/v1/clouddrive-pair` | Public (rate-limited) | Zero-secret 2-min rendezvous for 8-letter code lookup (`codeHash`, `pairingId`, `serverPubKey`, `endpoints`, `pcName`) |
