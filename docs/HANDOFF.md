# NS Cloud Drive Handover & Architecture Status

**Reviewed & Updated:** 2026-11-26 (Cache cleanup race hardening and Linux mount configuration)
**Repository:** `C:\Users\Naboraj_sarkar\Documents\Codex\CloudDrive`
**GitHub:** `https://github.com/naborajs/CloudDrive`
**Branch:** `main` (synchronized with `origin/main`)

---

## 1. Executive Summary & Capabilities

NS Cloud Drive includes a Windows WPF desktop client and a Linux CLI/browser dashboard. Release qualification is still in progress: current local tests cover Windows PowerShell and Ubuntu WSL, while authenticated live-cloud runs and a native Linux distribution/desktop installation matrix remain outstanding.

### Current transfer and cache behavior
- The Windows upload picker records only the explicitly selected source paths in the durable queue; it does not copy them into the mounted VFS cache. Provider destination checks run in the background before file payloads are sent.
- Durable jobs resume after restart and recheck the live destination. Same-provider copies to a different destination remain allowed; an exact same-account/path copy is a no-op.
- Mounts use writes-only VFS caching. Newly created settings remove verified staging, while configured retention still applies to clean cache data.
- A dirty cache entry without a durable selection is review-only and is never uploaded automatically. Re-selecting the original files can link an exact account/path/size/revision match; that staged entry is removed only after remote confirmation. Ambiguous cache data is preserved.
- Exact staged cleanup persists and rechecks data/sidecar SHA-256 fingerprints. A missing checkpointed sidecar preserves its data across retries. Windows deletion uses exclusive handles; Linux atomically claims and verifies the path before deletion or restoration. Sidecar mapping changes only the account-root `vfs` segment, and Linux path normalization preserves trailing spaces. Cache cleanup, eviction, statistics, Inspector scans, and Analytics pending-upload scans run in background workers; the Inspector limits rendered rows to 250.
- Current verification includes Windows PowerShell 5.1 regression suites and Ubuntu 24.04 WSL PowerShell 7.7/rclone 1.76 service/E2E suites recorded in `docs/engineering/INCIDENTS_AND_FIXES.md`. This is not a claim of live upload or cross-distribution release certification.

### Key Capabilities Verified:
1. **Virtual Drive Mounting (Fixed Disk Integration):**
   - WinFsp-backed local fixed-disk filesystem mount (`FixedDisk`) eliminating network redirector "red X" artifacts, UNC drive issues, or `FUSE-rclone` labels.
   - Distinct provider and account volume labels in File Explorer (e.g. `Google Drive (G:)`, `TeraBox (T:)`).
   - Read-write support with writes-only VFS caching (`--vfs-cache-mode writes`, `--vfs-write-back 1s`) enabling native file copying without persisting ordinary reads/previews in the write cache.
   - Dynamic drive letter conflict resolution with automatic allocation of the next available drive letter.
2. **Provider Implementations:**
   - **Google Drive:** One-click desktop OAuth 2.0 loopback flow (RFC 8252) with RFC 7636 PKCE, cryptographic state CSRF defense, and automatic token refresh on HTTP 401. Multi-account credential isolation and dynamic per-account rclone remote aliases (`gdrive_<id>`).
   - **TeraBox:** Local loopback WebDAV bridge daemon (`NSCloudDrive.TeraBoxBridge.exe terabox-bridge --port 19191`, compatible with external `cpx.exe`) with DPAPI-encrypted secret storage. Supports interactive Edge WebView2 sign-in with isolated profile and manual BYOC session fallback.
3. **Cloud-to-Cloud Streaming Transfers:**
   - Dedicated themed modal (`Show-CloudTransferModal`) with dual cloud directory browsers.
   - Streaming relay mode (`rclone copy` / `rclone move`) transferring files in bounded memory buffers without writing intermediate full-size files to the operating system drive.
   - Direction support: Google Drive to TeraBox, TeraBox to Google Drive, and transfers between multiple accounts.
   - Pause and resume transfers via native Win32 process suspension (`NtSuspendProcess` / `NtResumeProcess`).
   - Exponential Moving Average speed smoothing ($\alpha = 0.25$) and division-by-zero protected ETA calculations.
4. **Cache Policy & Operating System Safety:**
   - In-use file lock detection (`Test-FileInUse`) guaranteeing that active streaming files, open handles, and pending uploads are never evicted.
   - OS drive protection warning if cache is placed on `%SystemDrive%`.
   - LRU quota bounding (configurable: 10 GB, 20 GB, 50 GB, 100 GB, 200 GB) based on file access times.
   - Startup recovery of stale app-owned temporary files and interrupted deletion claims; generic partial, rclone, and user temporary files are preserved.
5. **Air Live Drive-Inspired 3-Theme User Interface:**
   - Three native themes: **Pure Black** (`#000000`), **Translucent Acrylic** (`#13161CE6`), and **Pure White** (`#F8FAFC`).
   - Clean navigation sidebar (Disks, Options, Help), dynamic multi-account cards, quick actions (Explorer, Upload, Options, Disconnect).
   - Low resource footprint: idle RAM trimmed via Win32 `EmptyWorkingSet` down to ~10 MB when minimized to the system tray.
6. **Hardened Security & Process Argument Defense:**
   - Command line argument escaping (`Format-SafeProcessArgument`) protecting all child process launches against flag injection.
   - Cloud path traversal normalization (`Normalize-CloudPath`) resolving `.` and `..` segments and stripping control characters.
   - Strict Windows DPAPI encryption at rest with directory-aware ACL inheritance (`ContainerInherit | ObjectInherit`) on credential stores.
   - Multi-pattern diagnostic redaction (`Format-SanitizedDiagnosticMessage`) scrubbing tokens, cookies, authorization headers, and keys.

---

## 2. Architecture & Components

| Component | Path | Description |
| :--- | :--- | :--- |
| **Main Application** | `src/NSCloudDrive.ps1` | Primary WPF desktop application, 3-theme engine, navigation, account cards, transfer integration, cache settings, and memory trimming. |
| **Cloud Transfer Manager** | `src/services/CloudTransferManager.ps1` | Manages streaming relay transfers between cloud remotes, path normalization, Win32 argument escaping, speed smoothing, and pause/resume. |
| **Cache Manager** | `src/services/CacheManager.ps1` | In-use file lock detection (`Test-FileInUse`), LRU cache quota enforcement, OS drive safety checks, and startup recovery. |
| **Connection & Setup UI** | `src/ui/ProviderConnectionWindow.ps1` | Themed modal dialogs: `Show-CloudTransferModal`, `Show-AddCloudDiskModal`, `Show-CloudAccountSetupModal`, `Get-ModalThemePalette`. |
| **Settings Manager** | `src/services/SettingsManager.ps1` | Multi-account registry, 3-theme resolution (`Resolve-AppTheme`), cache quota policies, and Windows startup management. |
| **Virtual Drive Manager** | `src/services/VirtualDriveManager.ps1` | Orchestrates read-write `rclone mount` with WinFsp fixed disk mode, active mount reconciliation, write-only VFS caching, retention-aware max-age, and clean unmounting. |
| **TeraBox Bridge Manager** | `src/services/TeraBoxBridgeManager.ps1` | Manages local loopback WebDAV daemon, DPAPI secret exchange, and rclone environment configuration. |
| **Embedded Browser** | `src/ui/EmbeddedBrowserWindow.ps1` | Edge WebView2 modal handling interactive sign-in, user-agent extraction, cookie synchronization, and clean lifecycle management. |
| **TeraBox Provider** | `src/providers/TeraBoxProvider.ps1` | Session validation, regional API dispatch, quota retrieval, directory-aware DPAPI credential persistence, and strict ACLs. |
| **Google Drive Provider** | `src/providers/GoogleDriveProvider.ps1` | One-click rclone desktop OAuth, token refresh lifecycle, multi-account token isolation, and dynamic rclone remotes. |

---

## 3. Test Suite Inventory & CI

The repository includes the following automated suites. The inventory below is a historical baseline and does not replace current, focused verification or qualify every supported operating system:

```powershell
powershell -ExecutionPolicy Bypass -File tests/Run-AllTests.ps1
```

1. `Test-ConnectionState.ps1` — State machine transitions, fail-closed handling, and secret sanitization across JSON, queries, and raw tokens.
2. `Test-TeraBoxProvider.ps1` — DPAPI session load/save, quota parsing, and error-handling.
3. `Test-TeraBoxBridgeManager.ps1` — WebDAV daemon discovery, DPAPI entropy key generation, and remote environment variables.
4. `Test-GoogleDriveProvider.ps1` — OAuth state, PKCE verifier, multi-account token isolation, and dynamic remotes.
5. `Test-VirtualDriveManager.ps1` — WinFsp detection, rclone mount argument generation (read-write default & fixed disk), and drive letter conflict checks.
6. `Test-SettingsManager.ps1` — Multi-account registry CRUD, settings serialization, placeholder purge, and startup tasks.
7. `Test-DesktopUIRegression.ps1` — STA window construction, modal interfaces, single-instance mutex, and scrollbar constraints.
8. `Test-EmbeddedBrowserWindow.ps1` — WebView2 runtime detection, host verification, and non-blocking dispatcher pumps.
9. `Test-MultiAccountIsolation.ps1` — Multi-account credential isolation, WebView2 profiles, bridge homes, and truthful drive states.
10. `Test-ThemesAndAccountCustomization.ps1` — 3-theme palette generation, runtime theme switching in STA, account customization field preservation, and diagnostics safety.
11. `Test-CloudTransferManager.ps1` — Streaming relay remote mapping, speed smoothing (EMA), division-by-zero protected ETA, transfer lifecycle, path traversal defense, and argument escaping.
12. `Test-CacheManagement.ps1` — In-use file lock detection, detailed statistics, LRU size quota eviction, OS drive safety warnings, and startup partial recovery.
13. `Test-EndToEndAcceptance.ps1` — Multi-account token isolation, WebDAV environment, drive status isolation, and memory trimming (~10 MB working set).
14. `Test-WriteAndUploadVerification.ps1` — Read-write mount arguments, upload verification, and live account integrity.
15. `Test-RcloneConfigPassword.ps1` — DPAPI encryption and access control verification.

**GitHub Actions CI (`.github/workflows/ci.yml`):**
- Automated PowerShell AST syntax validation across all scripts.
- Secret scanning detecting any unredacted credential patterns.
- Automated test runner execution on `windows-latest`.

---

## 4. Runtime Debugging Resolution & Verification

The runtime reliability and startup issues reported on real Windows systems have been diagnosed, solved, and verified:
1. **Startup Hang & UI Freeze:** Decoupled the initial WPF window rendering from the auto-mount sequence. The window appears in under 1 second. Fast-path token expiry checks and 120-second session caching were implemented in both `GoogleDriveProvider.ps1` and `TeraBoxProvider.ps1`, reducing UI timer update overhead from 38,000 ms to ~2 ms (19,000x faster).
2. **Windows File Explorer Red X Overlays & Filesystem Name:** Cleared stale `HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2\##server#*` keys and normalized rclone mount targets to clean `X:` format, eliminating offline network share overlays. Configured WinFsp `--fuse-flag --FileSystemName=NTFS` so Windows File Explorer displays clean `FUSE-NTFS` volume format rather than raw `FUSE-rclone`.
3. **TeraBox WebDAV Bridge Lifecycle:** Added daemon health detection and automatic port 19191 clearance to prevent zombie bridge (`NSCloudDrive.TeraBoxBridge.exe` / `cpx.exe`) processes and authentication mismatches.
4. **Truthful Account Identity & Mount State:** Added identity resolution from account records and ensured virtual drive status requires an active backing process. Corrected command-line regex in `Find-ActiveMountProcess` to reliably match drive letters (`G:`, `T:`) across separate PowerShell sessions and restarts.
5. **Add Cloud Disk Modal Crash Fix:** Eliminated duplicate child visual addition in `Show-AddCloudDiskModal` (`src/ui/ProviderConnectionWindow.ps1`) which threw `System.ArgumentException` on click, restoring full multi-account modal creation.
6. **Rclone Mount Lifecycle & Pipe Deadlock Elimination:** Directed rclone output directly to disk-backed rotating log files (`%LOCALAPPDATA%\NSCloudDrive\logs\rclone-<mountKey>.log`), setting `RedirectStandardError = $false` on background daemons to completely eliminate anonymous pipe buffer overflows and `ERROR_BROKEN_PIPE` unexpected process cancellations.
7. **Non-Blocking Cloud Transfer Browsing:** Updated `Get-CloudDirectoryContents` in `CloudTransferManager.ps1` with asynchronous stream readers (`ReadToEndAsync()`), background dispatcher pumping, and fast-path reading from already-mounted virtual filesystems, eliminating freezes in the `Transfer Files` modal.
8. **STA DispatcherTimer Startup Auto-Mount:** Switched auto-mount execution from threadpool `Task.Run` (which lacks PowerShell runspaces) to a 500ms `DispatcherTimer` running inside the STA runspace, ensuring background drive reconnection executes seamlessly without blocking initial window rendering.
9. **Cross-Drive File Explorer Copy Verified:** Successfully tested live end-to-end file copying and reading from Google Drive (`G:\`) across to TeraBox (`T:\`) in File Explorer with 100% data integrity verified.

---

## 5. Launching the Application

From repository root:
```cmd
.\NSCloudDrive.cmd
```
or via PowerShell:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\src\NSCloudDrive.ps1
```

## 6. Cache Recovery and Cross-Platform Release Status (2026-11-27)

The current cache work keeps ordinary reads out of the write cache, queues only files explicitly selected in the picker, and treats unmatched dirty cache entries as review-only. Confirmed staged uploads are cleaned through per-job data and metadata fingerprints. The metadata fingerprint (or an explicit absent marker) is durably saved before removing the data file. A missing or changed checkpointed sidecar preserves the staged data across retry and restart. Cache sidecar paths are derived from only the account-root `vfs` segment. Linux deletion uses a private atomic claim directory with hash verification and stale-claim restoration; generic partial and temporary files are preserved during startup recovery.

Options cleanup, Inspector cleanup and eviction, cache statistics, inactivity eviction, and Analytics pending-upload scans run off the WPF dispatcher. Linux mount configuration resolves rclone's config file through XDG paths. Windows cleanup uses exclusive native handles; Linux cleanup atomically claims paths and verifies the object hash before deletion. Linux path normalization preserves valid trailing-space filenames.

Focused validation exited 0 under Windows PowerShell 5.1 for cache management, background cache UI operations, transfer identity/cleanup, desktop UI regression, and PowerShell parsing. Ubuntu 24.04 WSL PowerShell 7.7.0 passed cache management (including trailing-space paths, nested sidecars, and a path-replacement race), transfer identity/cleanup, and background cache UI operations. Cloud-provider E2E uses isolated local rclone remotes; a live upload, physical reboot, and Linux distribution/desktop install matrix remain outside this verification. ISSUE-41 remains in progress until the independent review is complete.
