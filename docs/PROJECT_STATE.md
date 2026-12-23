# NS Cloud Drive — Project Technical State & Architectural Map

- **Last Updated:** 2026-12-23
- **Target / Current Release:** `v2.1.3` (Previous releases: [`v2.1.2`](https://github.com/naborajs/CloudDrive/releases/tag/v2.1.2), [`v2.1.1`](https://github.com/naborajs/CloudDrive/releases/tag/v2.1.1), [`v2.1.0`](https://github.com/naborajs/CloudDrive/releases/tag/v2.1.0), [`v2.0.0`](https://github.com/naborajs/CloudDrive/releases/tag/v2.0.0), [`v1.0.0`](https://github.com/naborajs/CloudDrive/releases/tag/v1.0.0))
- **Repository Root:** `C:\Users\Naboraj_sarkar\Documents\Codex\CloudDrive`
- **Current Git Branch:** `main`
- **Application Entry Point:** `NSCloudDrive.exe` (`src/launcher/Program.cs`, `AssemblyVersion` `2.1.3.0`) -> `src/NSCloudDrive.ps1` (Windows) | `scripts/nsclouddrive` -> `src/cli/nsclouddrive.ps1` (Linux / CLI)
- **Author / Developer:** NABORAJ SARKAR

---

## 1. Executive Summary & v2.1.3 Operational State

NS Cloud Drive mounts remote cloud storage providers and remote servers as native Windows virtual drives (`G:`, `T:`, `V:`, `P:`, `M:`, `S:`) via WinFsp and rclone VFS, and as directory mounts (`~/CloudDrives/<account>`) via a headless `pwsh` CLI + FUSE 3 on Linux.

### Operational Pillars (`v2.1.0` -> `v2.1.3`):
1. **6 Startup Provider Paths & Multi-Provider Ecosystem (`src/providers/ProviderContract.ps1`)**:
   - **Google Drive (`gdrive`)**: Native OAuth PKCE authorization, loopback listener, per-account DPAPI token encryption, API quota inspection.
   - **TeraBox (`terabox`)**: Direct web-session token authorization, built-in WebDAV bridge (`NSCloudDrive.TeraBoxBridge.exe`, with optional external `cpx.exe` override) on Windows or direct rclone TeraBox environment on Linux, bounded concurrency ceiling (2 workers max).
   - **Linux VPS / Remote Server (`vps`)**: Direct SSH/SFTP filesystem mount (`V:\`), PEM/OpenSSH private key and password authentication, DPAPI key storage.
   - **Proton Drive (`proton`)**: Zero-knowledge end-to-end encrypted storage via SRP authentication, TOTP 2FA, and dual-password mailbox security.
   - **MEGA (`mega`)**: 20 GB free end-to-end encrypted cloud storage via rclone native MEGA backend, DPAPI credential security (`M:\`).
   - **S3 / Metal Object Storage (`s3`)**: Object storage buckets (AWS S3, Cloudflare R2, MinIO, Wasabi, Metal) with customizable endpoints (`S:\`).
   - **Unified Startup & Reconnect Coverage**: Both `Invoke-StartupAutoMount` and `Invoke-AutoReconnectWatchdog` in `src/NSCloudDrive.ps1` evaluate all 6 provider paths (`gdrive`, `terabox`, and the unified provider-contract path for `vps`, `proton`, `mega`, `s3`) inside background runspaces that dot-source `VirtualDriveManager.ps1` (which loads `ProviderContract.ps1` and all external providers). Legacy account-less fallback remains limited to `gdrive` and `terabox`.
2. **Persisted Connection Intent (`MountRequested`) & Transaction-Safe Settings (`src/services/SettingsManager.ps1`)**:
   - Each saved account separates `AutoMount` (startup preference) from `MountRequested` (explicit connection intent, persisted via `Set-CloudAccountMountRequested` inside `Invoke-NSCloudDriveSettingsTransaction`).
   - Clicking **Disconnect** persists `MountRequested = $false` (rolling back if disconnect fails to start); clicking **Connect** persists `MountRequested = $true`. Startup auto-mount and reconnect check `$account.AutoMount -and $account.MountRequested` so intentionally disconnected drives stay disconnected across restarts.
   - `Set-NSCloudDriveUiSettings` patches only changed preference keys against freshly loaded `settings.json` inside `Invoke-NSCloudDriveSettingsTransaction`, preventing UI preference saves from erasing newer accounts or connection intent.
3. **Verified Cache Retention (`src/services/CacheManager.ps1`, `src/services/StagedCacheCleanupWorker.ps1`, `src/services/VirtualDriveManager.ps1`)**:
   - Mounts use `--vfs-cache-mode writes` so ordinary browsing and previews do not fill the local VFS write cache.
   - `PostTransferCachePolicy` defaults to `RemoveAfterVerifiedUpload` (`PostTransferCachePolicyVersion = 1`, active mount `--vfs-cache-max-age 5m`), while unversioned legacy `KeepCache` preferences are preserved. `KeepCache` retains up to `45m`, and `CustomRetention` accepts `PostTransferRetentionMinutes` (`1`–`43200`).
   - `StagedCacheCleanupWorker` / `Invoke-ConfirmedStagedVfsSourceCleanup` deletes only explicitly linked staged payloads and paired `vfsMeta` sidecars after remote upload confirmation, verifying account namespace, live mount ownership, reparse-point safety, file size, UTC modification time, SHA-256 content + metadata fingerprints, and exclusive file handles (`Remove-SafeCacheFileEntry`).
4. **Detached Dirty Cache Review (`src/services/CacheManager.ps1`, `src/NSCloudDrive.ps1`)**:
   - Dirty or unverified VFS files (`Dirty: true` or missing/malformed `vfsMeta`) outside any active mount cache root are preserved as **review-only** (never auto-uploaded without an explicit user selection and never bulk-deleted).
   - `Invoke-SafeCacheCleanup` tracks them separately (`SkippedDetachedDirtyCount` / `SkippedDetachedDirtyBytes`) from mount-owned entries (`SkippedMountOwnedCount`), and `Format-CacheCleanupSummary` notes that an empty current transfer queue does not prove detached uploads finished.
   - `Get-DetailedCacheFileList` (Cache Inspector) marks them `Upload state unknown or pending` (`IsEvictable = $false`); re-dropping/re-selecting the original source files lets `Start-SelectedStagedCacheLinkWorker` and `Test-RemoteCloudFileDeduplication` verify or resume them safely.
5. **Autonomous AI Agent File Transfer System & Cloud Deduplication**:
   - **Bridge & CLI Tools**: `src/services/AgentTransferBridge.ps1`, `src/services/AgentWebhookServer.ps1` (HTTP port 5998), `src/services/SyncPairManager.ps1`, `scripts/Invoke-AgentTransfer.ps1`, `scripts/Invoke-SyncPair.ps1`.
   - **Cloud Deduplication & Durable Queue (`CloudDeduplicationService.ps1`, `CloudTransferManager.ps1`)**: Exact path/format/byte-size verification against remote inventories, `cloud-dedup-ledger.json`, and durable `transfer-jobs.json` queue with lease watchdogs and retry backoff.
6. **Windows Desktop vs. Linux CLI / Web UI Scope**:
   - **Windows Desktop**: Native C# launcher (`NSCloudDrive.exe`), PowerShell 5.1 WPF GUI (`src/NSCloudDrive.ps1`), WinFsp 2.0+ NTFS drives, DPAPI + user/SYSTEM NTFS ACLs, and built-in `NSCloudDrive.TeraBoxBridge.exe` TeraBox WebDAV bridge (`src/bridge/TeraBoxWebDavBridge.cs`).
   - **Linux & Cross-Platform CLI (`src/cli/nsclouddrive.ps1`, `scripts/nsclouddrive`)**: Headless `pwsh` CLI (`app`/`gui`, `login`, `status`, `accounts`, `mount`, `unmount`, `transfer`, `cloud-copy`, `queue`, `clear-queue`, `recover`, `ui`, `daemon`), FUSE 3 directory mounts (`~/CloudDrives/<account>`), XDG paths (`~/.config/nsclouddrive`, `~/.local/share/nsclouddrive`, `~/CloudCache`), POSIX `chmod 600`/`700`, direct rclone TeraBox remote, `systemd` user units, and optional Python Web UI (`src/web/app.py` on `127.0.0.1:8899`) + Chromium CDP login (`src/web/cdp_interceptor.py`).
7. **Low-RAM 24/7 Daemon & Shared Engine Architecture**:
   - **Pure-C# 24/7 Daemon + On-Demand WPF UI (`src/launcher/Program.cs`, `src/NSCloudDrive.ps1`)**: `NSCloudDrive.exe --daemon` runs purely in .NET 4.8 C# (`0` `System.Management.Automation.dll` modules loaded), owning tray UI, port `5998` webhook alerts, dynamic `1.5s` active / `30-60s` idle watchdog polling, `--recover-mounts`, and bounded `--stop-mounts` (`EnsureOwnedMountsAndBridgeStopped`). The PowerShell 5.1 + WPF UI launches on demand (`--ui`, `--bootstrap-minimized`, `-DaemonControlled`) and exits cleanly to `0 MB` on close-to-tray via `Stop-NSUiBackgroundWorkersAndPool` and `DisposeRunspaceWithTimeout` when no `CloudTransferManager` batch job is active (or hides and auto-exits after active batches complete), with `OpenOrFocusUi` handling relaunches.
   - **Single Persistent Authenticated `rclone rcd` (`src/services/VirtualDriveManager.ps1`, `src/services/CacheManager.ps1`)**: Consolidates all active mounts into one `rclone rcd` process using `--rc-user`/`--rc-pass`, DPAPI-encrypted `rcd-session.key` (`SetAccessRuleProtection` CurrentUser+SYSTEM ACL / `chmod 600`), in-memory `config/create`, `mount/mount`, `mount/unmount`, and `mount/listmounts`, Go heap env vars (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`), always-mounted responsiveness (`--dir-cache-time 72h`, `--attr-timeout 30s`, `--vfs-read-ahead 16M`, `--vfs-write-back 1s`, `--vfs-cache-poll-interval 20s`, `--ThreadCount=24`), watchdog helpers (`Test-VirtualDriveSharedDaemonHealth`, `Restore-VirtualDriveSharedDaemonMounts`), and global `CacheDir` per-remote namespace isolation with `Test-FileInUse` / dirty-upload safety.
   - **Multi-Tenant TeraBox Bridge (`src/bridge/TeraBoxWebDavBridge.cs`, `src/services/TeraBoxBridgeManager.ps1`)**: One multi-tenant `NSCloudDrive.TeraBoxBridge.exe` serves all TeraBox accounts concurrently with DPAPI-protected control listener & ACLs, 30s TTL pruning for `_dirCache`/`_dlinkCache`, `>=120s` idle `EmptyWorkingSet`, preference over external `cpx.exe`, and scoped `-AccountId` calls in `CloudTransferManager.ps1` and `NSCloudDrive.ps1` (eliminating duplicate port `19191` `cpx.exe` processes).
   - **Service & UI Idle Optimizations (`BackgroundOperationManager.ps1`, `AdaptiveBandwidthManager.ps1`, `AgentWebhookServer.ps1`)**: Bounded `RunspacePool`, `LastWriteTimeUtc` settings cache + `Unlimited` fast-exit, compiled C# `AgentWebhookListener`, dynamic `1.5s` / `30-60s` polling, `Get-CachedBrush`, skipping `Update-AllUIState` when hidden, Gen2 GC before `Invoke-MemoryTrim`, and `>=120s` idle working-set trimming.
8. **Automated Verification Harness & Scope Limits**:
   - `tests/Run-AllTests.ps1` runs **57** Windows PowerShell 5.1 regression scripts (including `tests/Test-UsageTelemetry.ps1` and `tests/Test-UpdateChecker.ps1`, alongside **6/6** clean empty-`APPDATA`/`LOCALAPPDATA` isolation suites including `tests/Test-DaemonUiLifecycle.ps1`, plus AST syntax and secret scans in `.github/workflows/ci.yml`). Additional standalone Linux, Python (`tests/test_linux_web_dashboard.py`), and E2E scripts reside in `tests/`.
   - Suites primarily use isolated sandboxes, mocks, or `:local:` rclone remotes; authenticated live uploads across Proton/MEGA/S3, physical reboots, and a multi-distro Linux install matrix are not certified by automated tests alone.

---

## 2. Repository & Working Environment Inspection

### 2.1 Git Status & Architecture Summary
- **Branch:** `main`
- **Registered Providers (`Get-RegisteredCloudProviders`):** `gdrive`, `terabox`, `vps`, `proton`, `mega`, `s3`.
- **Published Releases & Target Build:** Prior releases are `v1.0.0`, `v2.0.0`, `v2.1.0`, `v2.1.1`, and `v2.1.2`; `v2.1.3` adds automatic in-app GitHub Releases update checking & tray notifications (`UpdateCheckerClient` in `Program.cs`, `UpdateCheckerService.ps1`, Disks update banner, `Check for Updates` button, `nsclouddrive update` CLI), SHA-256 verified Windows self-update staging with Zip-Slip protection, and a subtle dismissible `Star on GitHub` touch.
- **Packaging (`scripts/Package-Release.ps1`):** The script's `-Version` parameter defaults to `'2.1.3'` (`.\scripts\Package-Release.ps1` or `.\scripts\Package-Release.ps1 -Version 2.1.3`), producing `dist/NSCloudDrive-v2.1.3-Windows-x64.zip` and `dist/NSCloudDrive-v2.1.3-Linux-x64.tar.gz` with `.sha256` checksums.
- **Automated Tests:** 57 scripts registered in `tests/Run-AllTests.ps1` (run by `.github/workflows/ci.yml` on Windows); additional standalone cross-platform, Python, and E2E scripts live in `tests/`.

### 2.2 System & Runtime Dependencies
- **Windows Desktop:** Windows 10/11 x64, Windows PowerShell 5.1 (`Set-StrictMode -Version Latest`), .NET Framework 4.8, externally installed WinFsp 2.0+, separately sourced Rclone (`RCLONE_EXE_PATH`, `%LOCALAPPDATA%\NSCloudDrive\tools\rclone\rclone.exe`, or `PATH`), built-in `NSCloudDrive.TeraBoxBridge.exe` for Windows TeraBox (bundled in release archives and auto-compiled via `.NET 4.8` `csc.exe`, with optional `CPX_EXE_PATH` / `%LOCALAPPDATA%\NSCloudDrive\tools\cpx\cpx.exe` / `PATH` override), Microsoft Edge WebView2 Runtime, Windows DPAPI (`System.Security.Cryptography.ProtectedData`) with User + SYSTEM NTFS ACLs (`icacls` DACL fallback).
- **Linux CLI & Optional Web UI:** Linux (`x86_64`, `arm64`, `arm32`), PowerShell Core (`pwsh`), `rclone`, `fuse3` (`fusermount3` / `/dev/fuse`), POSIX `chmod 600` / `700` permissions under XDG roots; `python3` (`src/web/app.py`) and Chromium-based browser (`src/web/cdp_interceptor.py`) for optional Web UI / automated TeraBox browser login.

---

## 3. Communication & Transfer Pipeline Architecture

```
[ Windows File Explorer ]             [ Autonomous AI Agent CLI ]         [ UI / Cloud-to-Cloud Modal ]
         |                                         |                                     |
         v (File Write)                            v (Invoke-AgentTransfer.ps1)           v (Batch Ingest)
+------------------------+                +-------------------------------+      +--------------------------------+
| WinFsp / FUSE Mount    |                | AgentTransferBridge.ps1       |      | CloudTransferManager Queue     |
| (--vfs-cache-mode      |                | (Multi-Stream SFTP 256k / 64M)|      | (Add-CloudTransferDroppedItems)|
|  writes)               |                +---------------+---------------+      +---------------+----------------+
            |                                             |                                      |
            v                                             v                                      v
+------------------------+                +-------------------------------+      +--------------------------------+
| Local NVMe Cache       |                | Direct SFTP to Linux VPS      |      | transfer-jobs.json (Durable)   |
| (D:\CloudCache\vfs\*)  |                | (Agent Workspace / Remote)    |      +---------------+----------------+
| vfsMeta: {Dirty: true} |                +-------------------------------+                      |
+-----------+------------+                                                                       v
            |                                                                    +--------------------------------+
            v                                                                    | Process-CloudTransferQueue     |
+------------------------+                                                       | (Named Mutex, Worker Leases,   |
| Rclone Streaming Flush |                                                       | Concurrency Caps, Retries)     |
| (--vfs-write-back 1s)  |                                                       +---------------+----------------+
+-----------+------------+                                                                       |
            |                                                                                    v
            +------------------------------------------------------------------->+--------------------------------+
                                                                                 | Cloud Storage Providers        |
                                                                                 | (GDrive, TeraBox, VPS, Proton) |
                                                                                 +--------------------------------+
```

---

## 4. Requirement Verification & Gap Analysis (Historical Pre-v1.1 Baseline — 2026-11-12)

| Requirement | Current Code Status | Verification Evidence | Status |
| :--- | :--- | :--- | :--- |
| **1. Durable Folder Queue** | Implemented in `CloudTransferManager.ps1` | `tests/Test-TransferBandwidthAndQueue.ps1` passed | Verified |
| **2. Continuous Queue Progression** | Implemented in `Process-CloudTransferQueue` | 120-item stress test passed | Verified |
| **3. Non-Blocking Failure Progression** | Implemented (`Test-IsPermanentTransferError`) | Unit test passed (exit code 0) | Verified |
| **4. Restart Recovery** | Implemented (`Invoke-StartupTransferQueueRecovery`) | Unit tested in isolation | Verified |
| **5. Automatic Background Worker** | Implemented (HKCU Run key + CLI `-Minimized`) | `Test-StartupBehavior.ps1` passed | Verified |
| **6. Explorer Independence** | Verified (rclone runs detached from Explorer) | Process hierarchy audit confirmed | Verified |
| **7. Safe Staged-Data Retention** | Implemented (zero-eviction on dirty/locked files) | `Test-CacheManagement.ps1` passed | Verified |
| **8. User Bandwidth Limits** | Implemented (Unlimited default, presets, RC API) | `Test-TransferBandwidthAndQueue.ps1` passed | Verified |
| **9. Provider Concurrency & Chunk Tuning** | Implemented (32M GDrive, 2 transfers TeraBox, 4 streams SFTP) | Mount argument tests passed | Verified |
| **10. Honest Progress & Completion** | Implemented ("Awaiting remote confirmation...") | UI ASCII & regex audit passed | Verified |
| **11. Linux VPS SSH / SFTP Mount** | Implemented (`VpsProvider.ps1`, DPAPI keys) | `Test-VpsProvider.ps1` passed | Verified |
| **12. Proton Drive Integration** | Implemented (`ProtonDriveProvider.ps1`, SRP auth) | `Test-ProtonDriveProvider.ps1` passed | Verified |
| **13. MEGA E2EE Storage Provider** | Implemented (`MegaProvider.ps1`, 20 GB free) | `Test-MegaProvider.ps1` passed | Verified |
| **14. S3 / Metal Object Storage** | Implemented (`S3Provider.ps1`, AWS/R2/MinIO) | `Test-S3Provider.ps1` passed | Verified |
| **15. Autonomous Agent Webhook Server** | Implemented (`AgentWebhookServer.ps1`, port 5998) | `Test-AgentWebhookServer.ps1` passed | Verified |
| **16. Pre-Transfer Stream Compression** | Implemented (`-Compress` in agent transfer & UI) | `Test-AgentTransferBridge.ps1` passed | Verified |
| **17. Automated Sync Pairs & Watchers** | Implemented (`SyncPairManager.ps1`, CLI runner) | `Test-SyncPairManager.ps1` passed | Verified |
| **18. Intelligent Cloud Deduplication** | Implemented (`CloudDeduplicationService.ps1`) | `Test-CloudDeduplicationService.ps1` passed | Verified |
| **19. Interactive UI Button Testing** | Implemented (`Test-InteractiveAppButtons.ps1` in STA) | All views, buttons, dialogs passed | Verified |
| **20. Regression Test Coverage** | 50 test suites (50 passed, 0 failed) | `tests/Run-AllTests.ps1` exit code 0 | Verified |
| **21. Documentation Integrity** | Maintained across `docs/`, `README.md`, `task-ledger.json` | 1:1 GitHub commit/push enforced | Verified |

---

## 5. Confirmed Root Causes of Historical Transfer Defects

1. **Premature Completion & UI Disappearance During Gaps**:
   - *Root Cause:* In `Update-LiveTransferActivity`, when rclone completed one file and waited 1-2 seconds before picking up the next dirty file, `$allActiveTransfers` momentarily became empty. The UI immediately executed the `else` branch, setting status to *"All files synchronized and confirmed"*, and collapsing the live card after 6 seconds.
   - *Remediation:* `Update-LiveTransferActivity` must inspect `Get-VirtualDrivePendingUploads` and `$script:CloudTransferQueue`. If pending items remain, it must display *"Resuming Background Sync • Queued for upload"* rather than declaring false completion.

2. **10-Second to 15-Second Idle Gaps Between Files**:
   - *Root Cause:* Rclone default `--vfs-cache-poll-interval` was 15s and `--vfs-write-back` was 5s. After writing a file, rclone waited up to 15s before scanning the cache directory for the next dirty file.
   - *Remediation:* Tuned to `--vfs-cache-poll-interval 2s` and `--vfs-write-back 1s` in `Build-RcloneMountArguments`.

3. **Queue Stalling After ~3 Files (TeraBox 429 Lockout)**:
   - *Root Cause:* Rclone defaulted to 4 concurrent transfers (`--transfers 4`). TeraBox WebDAV bridge and web endpoints enforce a strict concurrency ceiling of 2. Parallel requests triggered HTTP 429 (Too Many Requests), stalling or killing the transfer workers.
   - *Remediation:* Bounded TeraBox mounts and queue workers to `--transfers 2`.

4. **100% "Starting upload..." Display Confusion**:
   - *Root Cause:* When all bytes were transmitted across the socket (`bytesTransferred == fileSizeBytes`), rclone waited for cloud API response and checksum commit. The UI had fallback text defaulting to `"Starting upload..."` when bytes remaining was 0.
   - *Remediation:* Replaced with honest lifecycle status: `"All bytes transmitted • Awaiting cloud verification"` and `"Awaiting remote confirmation..."`.

5. **Transfer Queue Inaction in Background UI**:
   - *Root Cause:* While `CloudTransferManager.ps1` had full durable queue logic (`Process-CloudTransferQueue`), neither the background dispatcher timer nor the application startup sequence ever called it.
   - *Remediation:* Wire `Process-CloudTransferQueue` into the background dispatcher loop and `Invoke-StartupTransferQueueRecovery` into `Start-ApplicationStartupSequence`.

---

## 6. v2.1.0 Hardening & Open Release Qualification Scope

For detailed post-`v1.0.0` / `v2.0.0` engineering incident records and exact per-commit test scopes, see [INCIDENTS_AND_FIXES.md](engineering/INCIDENTS_AND_FIXES.md).

- **Completed Code Hardening on `main` for `v2.1.0`:**
  - **Low-RAM 24/7 Architecture & Responsiveness Hardening (2026-12-05)**: Pure-C# .NET 4.8 daemon (`--daemon`, `0` `System.Management.Automation.dll` modules) + On-Demand WPF UI (`--ui -DaemonControlled` exiting cleanly to `0 MB` when no batch job is active), single persistent authenticated `rclone rcd` with DPAPI `rcd-session.key`, Go heap tuning (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`), `45s` `operations/about` keep-alive + async recursive `vfs/refresh` pre-warming for Google Drive, multi-tenant `NSCloudDrive.TeraBoxBridge.exe` with root RFC 4331 quota reporting (`1 TB` instead of `1 PB`) and `/main` token refresh / HTTP `403` `errno 4000023` verification surfacing, global `CacheDir` namespace isolation with startup/shutdown settled-clean VFS + empty legacy directory recovery (`Dirty: true` and `Test-FileInUse` preserved), pooled `BackgroundOperationManager`, `AdaptiveBandwidthManager` upload-only gating (`${Rate}:off` when uploading), compiled C# `AgentWebhookListener`, and `>=120s` idle `EmptyWorkingSet` trimming.
  - **Verified Test & Live 4-Drive Evidence (`G:`, `I:`, `T:`, `V:`)**: `tests/Run-AllTests.ps1` **55 Passed, 0 Failed (exit 0)** and `tests/Test-DaemonUiLifecycle.ps1` **PASSED (exit 0)**; live 4-drive check measured `NSCloudDrive` **12.82 MB** WS, `NSCloudDrive.TeraBoxBridge` **36.31 MB** WS, `rclone` **68.59 MB** WS, `1 TB` quota on `I:` & `T:`, `G:\` **9 ms** / `G:\Certificates` **4 ms** / `I:\` **1 ms** / `T:\` **1 ms** / `V:\` **3 ms**, and preserved pending `Dirty: true` cache while sweeping empty legacy directories.
  - Transaction-safe preference patching (`Set-NSCloudDriveUiSettings`) and persisted per-account connection intent (`MountRequested` via `Set-CloudAccountMountRequested`).
  - All 6 provider paths wired into startup auto-mount (`Invoke-StartupAutoMount`) and auto-reconnect (`Invoke-AutoReconnectWatchdog`).
  - Write-mode VFS mounts (`--vfs-cache-mode writes`), policy-driven cache retention (`RemoveAfterVerifiedUpload` default, legacy `KeepCache` preservation, `CustomRetention`), SHA-256 verified staged source cleanup (`StagedCacheCleanupWorker`), and separate reporting/protection for detached dirty/unknown cache entries (`SkippedDetachedDirtyCount` / `SkippedDetachedDirtyBytes`).
  - Linux `pwsh` CLI (`src/cli/nsclouddrive.ps1`), FUSE 3 mount handling, XDG roots, `systemd` user units, and optional Python Web UI (`src/web/app.py`).
- **Open Qualification Items:**
  - Provider-backed live verification for Proton Drive, MEGA, and S3 when real accounts are configured.
  - Physical machine reboot verification and broader Linux desktop/distribution installation matrix testing.
  - Completed releases: `v1.0.0`, `v2.0.0`, `v2.1.0`, `v2.1.1`, and `v2.1.2` are published on GitHub Releases ([`releases/latest`](https://github.com/naborajs/CloudDrive/releases/latest)).
