# Privacy Policy — NS Cloud Drive

**Last updated:** January 2027  
**Project:** [NS Cloud Drive](https://github.com/naborajs/CloudDrive) (GNU GPL-3.0)  
**Maintainer:** NABORAJ SARKAR (`nishant.ns.business@gmail.com`)

NS Cloud Drive is built to be **local-first, transparent, and open source**. You can inspect every line of code in this repository to verify every claim on this page.

---

## 1. What We Do NOT Collect

NS Cloud Drive **never** collects, uploads, or sells:

- File names, folder structures, file contents, or transfer histories
- Cloud account emails, usernames, display names, or profile photos
- OAuth access tokens, refresh tokens, passwords, session cookies (`ndus`, `BDUSS`, etc.), or SSH keys
- Paired PC hostnames, LAN/public IP addresses, or device serial numbers
- Keystrokes, clipboard contents, or browsing activity

---

## 2. Where Your Data & Credentials Live

| Platform | Storage Mechanism | Notes |
| --- | --- | --- |
| **Windows Desktop** | Windows DPAPI-encrypted `PSCredential` / per-user ACLs | Decryptable only by your Windows user account. |
| **Linux Desktop** | Per-user config under `~/.config/nsclouddrive` (`chmod 600`) | Restricted strictly to your OS user. |
| **Android Mobile** | Android Keystore (`expo-secure-store`) | Tokens and session keys never leave encrypted storage; `allowBackup=false`. |

When you pair a mobile device with your PC:
- Pairing codes and QR sessions are short-lived (**2-minute TTL**) and require active approval on your PC.
- **PC-Bridge Mode (default):** Your cloud credentials stay strictly on your PC; mobile browses files through the encrypted/paired session.
- **Optional E2EE Account Sync:** Only runs when explicitly enabled by you so synced tokens can be stored inside your mobile Keystore for PC-off access.

---

## 3. Device Permissions (Mobile)

| Permission | Purpose | Stored / Uploaded? |
| --- | --- | --- |
| **Camera** | Scanning Desktop QR pairing codes | No images or frames are saved or uploaded. |
| **Biometrics / Fingerprint** | Unlocking your local Personal Vault | Handled by Android OS; biometric data never enters app storage. |
| **Storage / Media** | Browsing, opening, downloading, and backing up folders you choose | Only transmitted directly to your chosen PC or cloud provider. |
| **Notifications** | Download, upload, and update progress alerts | Local OS notifications only. |

---

## 4. Optional Anonymous Usage Telemetry (Opt-Out)

To show accurate open-source adoption counts (total downloads and active desktop/mobile installs), NS Cloud Drive sends a minimal, **aggregate-only** heartbeat unless disabled:

- **What may be sent:** an anonymous random install ID (SHA-256 hashed), app version, platform (`windows`, `linux`, `android`, `ios`, or `unknown`), and optional release channel (`stable` / `beta` / `dev`).
- **What is never sent:** files, paths, account emails, tokens, IP logs for profiling, or personal data.
- **Accuracy & deduplication:** public download totals snapshot GitHub Releases hourly and exclude `.sha256`/`.sha512`/`.sig` checksum sidecars. Same-day repeat pings do not inflate distinct active-day counts, and sudden automated bursts (`>=3` new install hashes from one day-rotated IP bucket within 10 minutes) are automatically quarantined until an install returns on a second distinct UTC day. CI runners (`CI`, `GITHUB_ACTIONS`, `TF_BUILD`) never send pings.
- **Backend isolation:** aggregate counters run through rate-limited public endpoints in an isolated database schema with Row-Level Security (RLS). No `service_role` key or privileged secret is ever embedded in any client or repository.

### How to Opt Out
- **Desktop:** Open **Options → Privacy, Data & Updates** and toggle off **Share anonymous usage count**.
- **Mobile:** Open **Settings → Anonymous Usage Count** and toggle it off.
- **Environment variables (Desktop / CLI / CI):** set `NSCD_NO_TELEMETRY=1` or `DO_NOT_TRACK=1`.

### Local Usage Ledger, Weekly Greeting & Leaderboard (Phase 1: Local Only)
- **What is stored locally:** Only numeric totals and rolling 90-day daily buckets (`UploadedBytes`, `DownloadedBytes`, `VerifiedBackedUpBytes`, `MountedCapacityBytes`, `DuplicatesSavedBytes`, `CacheReclaimedBytes`, and `LastGreetingWeekKey`) in `state/usage-ledger.json`. Zero file names, folder paths, tokens, emails, or transfer contents are ever stored in this ledger.
- **Low SSD wear:** Counters remain in memory and flush atomically at most once every 5 minutes when modified (or when closing the app).
- **Leaderboard sharing (opt-in, OFF by default):** Phase 1 performs **zero** server uploads. `ShareLeaderboardStats` defaults to `false`, and public display names reject email addresses (falling back to a random anonymous alias such as `Swift Otter #4821`). You can disable the **Weekly Greeting Card** or click **Reset Local Usage Stats** anytime under **Options → Privacy, Data & Updates**.
- **Future Phase 2 (when enabled):** Only opted-in users will send `{ storageBytes, bandwidthBytes, safeAlias }` (never file names or contents) to the isolated self-hosted endpoint, with one-click opt-out and deletion.

---

## 5. In-App "Report a Problem"

When you use **Report a Problem** inside the Desktop or Mobile app:
- Nothing is submitted automatically in the background.
- The app builds a **redacted** pre-filled GitHub Issue URL containing only your problem summary, steps, app version, OS/platform, and non-sensitive diagnostic booleans/counts.
- Sensitive strings (tokens, cookies, Bearer headers, passwords, decoy canary values, and private keys) are stripped before opening your browser.
- You can review and edit the entire issue on GitHub before choosing to submit it publicly.

---

## 6. Third-Party Services & Links

- **GitHub Releases / API:** Used solely to check for new versions and verify SHA-256 checksums before updates.
- **Your Cloud Providers:** When you connect Google Drive, TeraBox, VPS (SSH/SFTP), Proton Drive, MEGA, or S3-compatible storage, your device communicates directly with those providers under their respective privacy policies.

---

## 7. Contact

If you have questions about privacy or want to request review of a privacy concern, email **[nishant.ns.business@gmail.com](mailto:nishant.ns.business@gmail.com)** or open a question in [GitHub Discussions](https://github.com/naborajs/CloudDrive/discussions/1).
