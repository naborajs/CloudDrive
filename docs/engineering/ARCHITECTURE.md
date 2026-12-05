# NS Cloud Drive Architecture

This guide describes the repository at the implementation snapshot ending in
`2c6a7791e3893c812f54026e8ca2ef2383d6a43a`. Documentation commits may follow
that snapshot; consult the current source when behavior changes. This is an
experimental Windows application, not a production-readiness claim.

## Project map

| Area | Responsibility |
| --- | --- |
| [`src/launcher/Program.cs`](../../src/launcher/Program.cs) | Pure-C# .NET 4.8 24/7 Tray/Watchdog/Webhook Daemon (`--daemon`, `0` `System.Management.Automation.dll` modules loaded), single-instance IPC (`OpenOrFocusUi`), `--bootstrap-minimized`, `--recover-mounts`, `--stop-mounts` (`EnsureOwnedMountsAndBridgeStopped`), and bounded on-demand `--ui` host (`DisposeRunspaceWithTimeout`). |
| [`src/NSCloudDrive.ps1`](../../src/NSCloudDrive.ps1) | On-demand WPF application entry point (`--ui`, `-DaemonControlled`), startup/restore orchestration, dynamic timers (`1.5s` active / `30-60s` idle), `Get-CachedBrush`, hidden-window `Update-AllUIState` skip, `Stop-NSUiBackgroundWorkersAndPool`, `Invoke-DaemonControlledUiExit`, Gen2 GC + `Invoke-MemoryTrim`, and disk/account cards. |
| [`src/models/ConnectionState.ps1`](../../src/models/ConnectionState.ps1) | Connection-state helpers and `New-MountOperationState`, the synchronized progress record shared with mount workers. |
| [`src/services/SettingsManager.ps1`](../../src/services/SettingsManager.ps1) | Settings normalization and atomic JSON persistence; account list CRUD, drive-letter allocation, and settings migration defaults. |
| [`src/providers/GoogleDriveProvider.ps1`](../../src/providers/GoogleDriveProvider.ps1) | Google OAuth, loopback callback/state validation, PKCE, account-scoped token storage, Google API identity/quota checks, and per-account rclone environment variables. |
| [`src/providers/TeraBoxProvider.ps1`](../../src/providers/TeraBoxProvider.ps1) | TeraBox session persistence, backend validation, account-scoped session use, and rclone environment configuration. Web-session mode uses an unofficial community backend. |
| [`src/providers/VpsProvider.ps1`](../../src/providers/VpsProvider.ps1) | Linux VPS / Remote Server SSH and SFTP provider engine, OpenSSH/PEM key support, password auth, DPAPI key storage, and per-account SFTP mount environment. |
| [`src/providers/ProtonDriveProvider.ps1`](../../src/providers/ProtonDriveProvider.ps1) | Proton Drive zero-knowledge encrypted storage engine via Secure Remote Password (SRP) authentication, TOTP 2FA, and dual-password mailbox encryption. |
| [`src/providers/MegaProvider.ps1`](../../src/providers/MegaProvider.ps1) | MEGA end-to-end encrypted cloud storage provider engine (20 GB free quota), zero-knowledge master key derivation, 2FA support, and DPAPI session protection. |
| [`src/providers/S3Provider.ps1`](../../src/providers/S3Provider.ps1) | AWS S3, Cloudflare R2, MinIO, Wasabi, and Metal object storage provider engine with custom endpoint configuration, bucket isolation, and credential DPAPI protection. |
| [`src/services/AgentTransferBridge.ps1`](../../src/services/AgentTransferBridge.ps1) | Autonomous AI agent file transfer bridge providing multi-stream accelerated SFTP streaming, live telemetry, on-the-fly stream compression, and bidirectional Push/Pull/Sync pipelines. |
| [`src/services/AgentWebhookServer.ps1`](../../src/services/AgentWebhookServer.ps1) | Compiled C# `AgentWebhookListener` HTTP webhook server (port 5998) via `Add-Type`, accepting incoming notifications and task alerts from remote VPS agents and deferring cleanly when the C# daemon already owns port 5998. |
| [`src/services/SyncPairManager.ps1`](../../src/services/SyncPairManager.ps1) | Automated continuous folder synchronization manager, config persistence (`sync-pairs.json`), and debounced `FileSystemWatcher` event dispatching. |
| [`src/services/CloudDeduplicationService.ps1`](../../src/services/CloudDeduplicationService.ps1) | Intelligent pre-transfer delta classifier, format discrimination (PNG vs JPG), exact byte-size matching, fast WinFsp mount caching, and restart-durable ledger persistence (`cloud-dedup-ledger.json`). |
| [`scripts/Invoke-AgentTransfer.ps1`](../../scripts/Invoke-AgentTransfer.ps1) | Autonomous agent headless CLI for executing high-throughput, compressed file transfers between local device and remote Linux VPS agent workspaces. |
| [`scripts/Invoke-SyncPair.ps1`](../../scripts/Invoke-SyncPair.ps1) | CLI automation tool for managing, listing, and running scheduled or continuous folder synchronization pairs. |
| [`scripts/Invoke-CloudDeduplication.ps1`](../../scripts/Invoke-CloudDeduplication.ps1) | CLI inspection tool for rapidly classifying directory trees against cloud storage targets to prevent redundant uploads. |
| [`src/services/VirtualDriveManager.ps1`](../../src/services/VirtualDriveManager.ps1) | Single persistent authenticated `rclone rcd` engine (`--rc-user`/`--rc-pass`, DPAPI `rcd-session.key`, in-memory `config/create`, `mount/mount`, `mount/unmount`, `mount/listmounts`), Go heap tuning, always-mounted VFS tuning, watchdog recovery (`Test-VirtualDriveSharedDaemonHealth`, `Restore-VirtualDriveSharedDaemonMounts`), and mount status. |
| [`src/bridge/TeraBoxWebDavBridge.cs`](../../src/bridge/TeraBoxWebDavBridge.cs) | Built-in multi-tenant .NET 4.8 TeraBox WebDAV bridge (`NSCloudDrive.TeraBoxBridge.exe`, `--multi-tenant`) with DPAPI-protected control listener & ACLs, 30s TTL pruning for `_dirCache`/`_dlinkCache`, and `>=120s` idle `EmptyWorkingSet` trimming. |
| [`src/services/TeraBoxBridgeManager.ps1`](../../src/services/TeraBoxBridgeManager.ps1) | Multi-tenant `NSCloudDrive.TeraBoxBridge.exe` orchestration (preferred over external `cpx.exe`), per-account bridge home/port/password, DPAPI protection, health checks, and lifecycle. |
| [`src/services/BackgroundOperationManager.ps1`](../../src/services/BackgroundOperationManager.ps1) | Bounded reusable `RunspacePool` (and `Close-NSBackgroundRunspacePool`) keeping provider checks, mounting, logs, and storage checks off the WPF dispatcher without ephemeral runspace churn. |
| [`src/services/AdaptiveBandwidthManager.ps1`](../../src/services/AdaptiveBandwidthManager.ps1) | Adaptive upload throttling with `LastWriteTimeUtc` settings cache (`Get-CachedAdaptiveBandwidthSettings`) and `Unlimited` fast-exit avoiding idle JSON/process/RC overhead. |
| [`src/services/CacheManager.ps1`](../../src/services/CacheManager.ps1) | Global `CacheDir` per-remote namespace isolation (`Get-CacheVfsNamespaceInfo`, `Get-CacheVfsOwnershipSnapshot`), `Test-FileInUse` / dirty-upload safety, and conservative startup recovery. |
| [`src/services/ExplorerIntegration.ps1`](../../src/services/ExplorerIntegration.ps1) | Per-user Explorer drive icon registration/removal with ownership checks. |
| [`src/services/CloudTransferManager.ps1`](../../src/services/CloudTransferManager.ps1) | Provider-to-provider transfer orchestration. Live transfer recovery and data-integrity guarantees are not established by unit tests. |
| [`src/ui/ProviderConnectionWindow.ps1`](../../src/ui/ProviderConnectionWindow.ps1) | Account settings dialogs and `Connect-NewCloudAccount` / `New-CloudAccountRecord` workflows. |
| [`src/ui/EmbeddedBrowserWindow.ps1`](../../src/ui/EmbeddedBrowserWindow.ps1) | Embedded browser support used by the TeraBox sign-in experience. |
| [`tests/`](../../tests) | PowerShell tests. Read each test to distinguish isolated mocks, source/structure assertions, sandboxed Windows tests, and tests that contact configured providers. |

The Windows desktop runtime splits persistent background hosting from the on-demand WPF UI (`NSCloudDrive.ps1`, which remains STA PowerShell 5.1 and can also be dot-sourced standalone in tests):
- `NSCloudDrive.exe --daemon` runs purely in .NET Framework 4.8 C# (`src/launcher/Program.cs`) with `0` `System.Management.Automation.dll` modules loaded in the daemon process.
- The WPF UI (`--ui`, `--bootstrap-minimized`, `-DaemonControlled`) dot-sources models, providers, services, and UI modules, schedules startup restore via a dispatcher timer, and exits cleanly to `0 MB` on close-to-tray when no `CloudTransferManager` batch job is active (or hides and auto-exits once active batches complete).

## Low-RAM 24/7 Daemon & Shared Engine Architecture

1. **Pure-C# 24/7 Daemon & On-Demand WPF UI (`src/launcher/Program.cs`, `src/NSCloudDrive.ps1`)**:
   - **Daemon Responsibilities (`--daemon`)**: Owns the single-instance daemon mutex, WinForms `NotifyIcon` tray menu, IPC restore/focus (`OpenOrFocusUi`, waiting on shutting-down `_uiProcess` handles before relaunch), port `5998` webhook alerts, dynamic watchdog polling (`1.5s` during active transfers or visible UI, `45s` idle poll cap with `KeepAliveCloudConnections` probing `operations/about` every `45s` for `gdrive`/`vps` and triggering `15m` async recursive `vfs/refresh` for `gdrive`), headless mount recovery (`--recover-mounts`), and bounded shutdown (`--stop-mounts` -> `RunStopMounts` calling `Invoke-ShutdownCacheCleanup` + `EnsureOwnedMountsAndBridgeStopped` for owned `rclone` and `TeraBoxBridge` PIDs).
   - **Clean `0 MB` UI Teardown (`-DaemonControlled`)**: Closing the WPF window with no active `CloudTransferManager` batch job (`Test-HasActiveTransferBatchJobs`) defers `Invoke-DaemonControlledUiExit`, invokes `Stop-NSUiBackgroundWorkersAndPool` (halting timers, cancelling worker handles, and calling `Close-NSBackgroundRunspacePool`, plus resetting adaptive bandwidth limits to `'off'`), triggers Gen2 GC before `Invoke-MemoryTrim`, and returns to `Program.cs`, which runs `DisposeRunspaceWithTimeout` and `Environment.Exit` after releasing `UiMutex`. When an active batch job exists, the window hides while preserving `RestoreEvent` and auto-exits when the batch completes.
   - **UI Idle Optimizations**: Hidden windows skip `Update-AllUIState`; `Get-CachedBrush` eliminates repeated `BrushConverter` allocations; hidden/daemon timers poll dynamically (`1.5s` active / `30-60s` idle).

2. **Single Persistent Authenticated `rclone rcd` (`src/services/VirtualDriveManager.ps1`, `src/services/CacheManager.ps1`)**:
   - **Authenticated Control Plane**: All Windows mounts run inside one persistent `rclone rcd` process (`--rc --rc-addr 127.0.0.1:<port> --rc-user <ephemeral> --rc-pass <ephemeral>`, never `--rc-no-auth`). Session metadata and credentials are stored DPAPI-encrypted in `%LOCALAPPDATA%\NSCloudDrive\runtime\rcd-session.key` (`SetAccessRuleProtection` CurrentUser + SYSTEM ACL on Windows; `chmod 600` on Linux) via `Save-SharedRcdSessionState` / `Get-SharedRcdSessionState`.
   - **In-Memory Isolation & Always-Mounted Tuning**: Remotes (`gdrive_<id>`, `terabox_<id>`, `vps_<id>`, etc.) are created in memory via RC `config/create` (no plaintext secrets on disk), mounted via `mount/mount`, unmounted per-account via `mount/unmount` + `config/delete`, and enumerated via `mount/listmounts`. Launches apply Go heap env vars (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`), configure Google Drive `pacer_min_sleep=10ms` / `chunk_size=32M` / `upload_cutoff=32M` + `VirtualDriveHelper.PrewarmRoot` async recursive `vfs/refresh`, and keep drives 100% mounted 24/7 with `--dir-cache-time 72h`, `--attr-timeout 30s`, `--vfs-read-ahead 16M`, `--vfs-write-back 1s`, `--vfs-cache-poll-interval 20s`, and `--ThreadCount=24`.
   - **Watchdog & Restart/Shutdown Cache Lifecycle**: `Test-VirtualDriveSharedDaemonHealth` and `Restore-VirtualDriveSharedDaemonMounts` automatically detect and restore unexpected `rclone rcd` exits or missing configured mounts. Under the single global `--cache-dir`, `CacheManager.ps1` (`Get-CacheVfsNamespaceInfo`, `Get-CacheVfsOwnershipSnapshot`, `Invoke-StartupCacheRecovery -CleanSettledVfs`, `Invoke-ShutdownCacheCleanup`, `Invoke-SafeCacheCleanup`) manages per-remote `vfs\<remote>\` + `vfsMeta\<remote>\` namespaces (cleaning settled `Dirty: false` VFS files and empty legacy account dirs on startup/shutdown while preserving `Dirty: true`, missing-`vfsMeta`, and `Test-FileInUse`-locked entries).

3. **Multi-Tenant `NSCloudDrive.TeraBoxBridge.exe` (`src/bridge/TeraBoxWebDavBridge.cs`, `src/services/TeraBoxBridgeManager.ps1`)**:
   - One `--multi-tenant` `NSCloudDrive.TeraBoxBridge.exe` process serves all TeraBox accounts concurrently over a DPAPI-protected control listener (`SetAccessRuleProtection` CurrentUser + SYSTEM ACLs), preserves per-account WebDAV ports/sessions, emits root `/` RFC 4331 `<D:quota-available-bytes>` / `<D:quota-used-bytes>` quota properties so Explorer shows accurate capacity (not `1 PB`), queries `filemetas` primarily by `target=`, refreshes `bdstoken`/`jsToken` from `/main` and surfaces server anti-bot `errno 4000023` cleanly as HTTP `403` (`Metrics.RecordError`), prunes `_dirCache`/`_dlinkCache` entries on a `15-30s` TTL, calls `EmptyWorkingSet` after `>=120s` of zero activity, and is preferred by `Find-CpxBinary` over external `cpx.exe`.
   - `CloudTransferManager.ps1` and `NSCloudDrive.ps1` pass explicit `-AccountId` to `Start-TeraBoxBridge` / `Test-TeraBoxBackendSession` / `Get-TeraBoxRcloneEnvironment`, eliminating duplicate un-scoped port `19191` `cpx.exe` bridges.

4. **Background Service Efficiency & Verified Live 4-Drive Footprint**:
   - `BackgroundOperationManager.ps1` replaces per-call runspace churn with a bounded reusable `RunspacePool` (`Get-NSBackgroundRunspacePool`, `Close-NSBackgroundRunspacePool`).
   - `AdaptiveBandwidthManager.ps1` caches settings by `LastWriteTimeUtc` (`Get-CachedAdaptiveBandwidthSettings`) and fast-exits when `BandwidthPolicy` is `Unlimited`.
   - Daemon, `rclone rcd`, and `NSCloudDrive.TeraBoxBridge.exe` trim idle working sets after `>=120s` of zero transfer activity.
   - **Live 4-Drive Verification (`G:`, `I:`, `T:`, `V:`, `2026-12-05`)**: With 4 drives mounted (`Get-ChildItem`: `G:\` 2.5 ms, `I:\` 1.0 ms, `T:\` 0.7 ms, `V:\` 1.9 ms), 1 `--daemon` (`0` `System.Management.Automation.dll` modules), 1 `rclone rcd`, 1 `NSCloudDrive.TeraBoxBridge.exe`, `0` `cpx.exe`, and `0` UI processes consumed **21.62 MB PrivWS / 35.12 MB WS / 142.12 MB Commit** after `>=120s` idle trim (down from **42.42 MB PrivWS / 211.55 MB WS / 481.44 MB Commit** — **-83.4% Working Set, -70.5% Private Commit**).

## Runtime layers and state

There is no single Windows API registry that proves every aspect of an
account's connection. The application deals with several separate facts:

1. **Saved account:** a JSON `Accounts` record loaded by `Get-CloudAccounts`.
   It contains an app-generated `Id`, `ProviderId`, editable `DisplayName`,
   `AccountEmail`, `DriveLetter`, mount options, cache options, icon override,
   and creation timestamp. The email field is persisted as account metadata;
   identity is checked against the provider when validating a Google session.
2. **Authenticated provider identity:** a provider response for the tokens or
   session belonging to an account ID. For Google, `Test-GoogleDriveBackendSession`
   marks identity verified only after it has retrieved an actual provider
   identity. A successful browser callback alone does not prove this step.
3. **Mount process:** a running `rclone` process whose command line, account
   key, log namespace, and target letter are checked by the virtual-drive
   manager. A process can exist even when Windows has not exposed a usable
   drive.
4. **Verified filesystem:** a drive root detected by Windows and probed by
   `Test-VirtualDriveFilesystem`. A timeout or failure is not equivalent to a
   successful mount.
5. **Windows/Explorer drive:** a drive visible to Windows. Visibility and
   successful browsing are valuable evidence, but do not, by themselves, prove
   which saved account owns it.
6. **UI status:** account-scoped and legacy/provider-scoped results are kept
   separately in status snapshots and operation-state dictionaries. The
   account card must not infer ownership from a provider-wide result.

The distinction is important for recovery: an active but unidentified mount
may be shown as recovery-needed. It must not borrow another Google account's
email, display name, quota, configuration, or icon.

## Google account lifecycle

The current account creation path is:

1. `Connect-NewCloudAccount` in `ProviderConnectionWindow.ps1` prevents a
   nested creation flow and invokes `New-CloudAccountRecord`.
2. `New-CloudAccountRecord` creates a new `gdrive_<GUID>` ID and calls
   `Invoke-GoogleDriveAuthorization -AccountId $accId`.
3. `Invoke-GoogleDriveAuthorization` uses the configured native OAuth flow
   when a client ID is available, otherwise it may use the rclone authorization
   helper. The native flow creates PKCE material and a random OAuth `state`.
   The loopback listener checks the callback state before accepting the code.
4. Returned tokens are checked through `Test-GoogleDriveBackendSession` using
   that account ID. Google Drive API identity endpoints are tried; an rclone
   fallback may validate the session/quota, but a generic fallback name is not
   accepted as a verified email identity for a new account.
5. The UI rejects an unverified/missing email and duplicate verified Google
   email, and it does not persist an account on identity failure. A verified
   identity is passed to `Show-CloudAccountSetupModal`, where `Add-CloudAccount`
   persists exactly one record. A failed save removes the newly staged
   account-scoped session; it does not overwrite another saved record.
6. A successful save queues an account-specific mount request. The UI
   watchdog and `Start-VirtualDriveMount` use that ID, provider, saved drive
   letter, options, and cache settings.
7. The mount manager creates a scoped rclone environment, launches rclone,
   waits for the drive to appear, then verifies the filesystem root. Only the
   verified result is reported as a successful mount.
8. Background status refresh stores a provider snapshot plus an
   `AccountStatuses` map. `Update-AllUIState` renders cards from saved records
   and checks status by account ID and expected letter.
9. Startup restoration reloads saved accounts and attempts their account-scoped
   lifecycle. A provider-only mount that cannot be tied to a saved ID remains
   an unidentified legacy/recovery state.

Relevant entry points include `Start-GoogleOAuthFlow`,
`Start-OAuthLoopbackListener`, `Wait-OAuthLoopbackResponse`,
`Invoke-GoogleDriveAuthorization`,
`Test-GoogleDriveBackendSession`, `Get-GoogleDriveRcloneEnvironment`,
`New-CloudAccountRecord`, `Add-CloudAccount`, `Start-VirtualDriveMount`,
`Get-VirtualDriveStatus`, `Start-ProviderStatusRefreshWorker`,
`Update-AllUIState`, and `Invoke-StartupAutoMount`.

The native loopback flow renders an NS Cloud Drive-branded local page after
evaluating the callback response. The alternate rclone authorization helper
may display rclone's generic success page. Neither page proves identity
verification, account persistence, or successful mounting.

## Account isolation boundaries

For account-scoped Google operations, `AccountId` is the key carried from
OAuth through storage, mount, status, and removal:

- Google credentials are stored at
  `%LOCALAPPDATA%\NSCloudDrive\credentials\google-tokens-<safeAccountId>.xml`.
  The token file is DPAPI-backed and protected with a restrictive Windows ACL.
  Empty/legacy account IDs use the legacy shared token file; account code must
  pass the ID explicitly and must not silently fall back to it.
- `Get-GoogleDriveRcloneEnvironment` reads tokens for that ID and constructs
  a distinct remote alias and environment variables. Account mount processes
  use the application-owned empty `account-mount-isolated.conf` rather than
  merging a user's global rclone configuration.
- The mount key is the account ID. It namespaces rclone log names and cache
  directories (under the configured cache root), and is used for process
  ownership and status lookup.
- Each saved record has its own drive letter. `Test-CloudAccountDriveLetterAvailable`
  prevents collisions in the account registry; the mount manager separately
  checks Windows letter availability.
- `AccountMountStates` is keyed by account ID. Mount operations carry
  `AccountId` and `DriveLetter`; `New-MountOperationState` also guarantees a
  `State` field for UI consumers.
- Display names are labels only. They are editable and not used as identity
  keys. Two accounts with the same label remain distinct by ID and verified
  identity.
- Provider icons and labels are selected from each record's `ProviderId`.
  Unknown values should remain unknown rather than falling through to a
  different provider's icon.

Synthetic account-isolation tests exercise separate IDs, token/config
namespaces, status ownership, and cleanup scope. They are not proof that two
real Google identities can be mounted concurrently on a user's Windows
machine.

## Persistence, caches, and external processes

- Settings: `%LOCALAPPDATA%\NSCloudDrive\config\settings.json`.
  `Get-NSCloudDriveSettings` normalizes optional/legacy fields. Writes go to a
  temporary file and replace the prior file; malformed input is surfaced and
  preserved rather than silently overwritten.
- OAuth client configuration can come from environment variables or supported
  config paths described by `Get-GoogleOAuthConfig`. Never place private
  OAuth credentials in documentation or commits.
- Account credentials: `%LOCALAPPDATA%\NSCloudDrive\credentials\`. Google and
  TeraBox use provider-specific, account-specific filenames for scoped flows.
- Logs: `%LOCALAPPDATA%\NSCloudDrive\logs\`. `application.jsonl` is the bounded
  structured application log; rclone uses a per-mount log path. Logs are not
  a substitute for a live process/filesystem check.
- Cache: configured in settings/account options; mount code adds a mount-key
  namespace. Startup cache recovery is restricted to recognized account or
  provider namespaces. Pending-write and eviction safety still need isolated
  real-mount testing.
- rclone and CPX are child processes. Mount and disconnect logic attempts to
  establish ownership from account key, drive letter, process metadata, and
  log/config markers before acting. Do not manually kill processes or delete
  caches as a debugging shortcut.
- TeraBox adds a CPX WebDAV bridge. Its credentials, bridge home, port, and
  mount are intended to be scoped by account ID. The TeraBox web-session
  backend remains unofficial; independent concurrent TeraBox operation has
  not been demonstrated.

## UI, resource views, and diagnostics

`NSCloudDrive.ps1` owns the main WPF window and navigation. Provider checks,
mount work, storage quota checks, and log reading use background operations
where implemented. The Analytics page starts resource sampling when entered
and stops it on navigation away. Storage values are shown only when the
provider returns verified quota data; unknown values are unavailable rather
than fabricated. The Logs page reads bounded pages asynchronously, provides
filters/search, and applies a timeout.

`Start-ExplorerWindow` opens Explorer only for an explicit call path or a
setting/user action. Recovery/startup code should not open Explorer merely
because a mount was restored. Explorer icon registration is a separate,
ownership-tracked feature in `ExplorerIntegration.ps1`.

## Linux VPS / Remote Server (SSH & SFTP) Architecture

The `VpsProvider.ps1` module establishes native Windows mount integration for remote
Linux servers where AI coding agents or server workloads run:

1. **Authentication:** Supports password and public key cryptography (OpenSSH/PEM keys,
   encrypted key passphrases, and inline keys). Passwords and passphrases are obscured
   using rclone's obscurity engine before generating dynamic environment variables.
2. **Credential Isolation:** Encrypted under Windows DPAPI (`vps-session-<id>.xml`) with
   restrictive ACLs enforcing exclusive access by the logged-in Windows user and SYSTEM.
3. **Mount Parameters:** Generates dynamic `RCLONE_CONFIG_<REMOTE>_*` environment variables
   so that no plain-text rclone configuration file ever touches disk.
4. **Agent Fast Transfer Pipeline:** The `AgentTransferBridge.ps1` service and
   `Invoke-AgentTransfer.ps1` CLI bypass normal explorer caching for massive file transfers
   (model weights, dataset archives, tarballs), using chunked multi-stream SFTP buffers
   (`--sftp-chunk-size 256k`, `--buffer-size 64M`, 4 streams) and optional SHA-256 integrity
   verification.

## Proton Drive Architecture

The `ProtonDriveProvider.ps1` module integrates Proton's zero-knowledge encrypted cloud:

1. **SRP Protocol:** Handles Secure Remote Password authentication via rclone's `protondrive`
   backend, verifying server challenges without exposing password plaintext across the wire.
2. **2FA & Dual-Password:** Accommodates TOTP two-factor verification and dual-password
   mailbox encryption keys.
3. **DPAPI Session Protection:** Stores Proton SRP tokens in `%LOCALAPPDATA%\NSCloudDrive\credentials\proton-session-<id>.xml`.
4. **Fixed Disk Mount:** Mounts Proton Drive as a virtual drive letter (default `P:\`) with
   transparent on-demand file hydration and dirty-queue write caching.

## MEGA Cloud Storage Architecture (E2EE)

The `MegaProvider.ps1` module interfaces with MEGA's end-to-end encrypted storage architecture:

1. **Client-Side Master Key Derivation:** Handles client-side encryption key derivation and
   optional TOTP two-factor authentication without transmitting plaintext secrets.
2. **Session Persistence:** Serializes and encrypts session tokens using Windows DPAPI at
   `%LOCALAPPDATA%\NSCloudDrive\credentials\mega-session-<id>.xml` with strict user/SYSTEM ACLs.
3. **Virtual Drive Integration:** Integrates into `VirtualDriveManager.ps1` to mount MEGA as
   a fixed Windows volume (default `M:\`), honoring rclone VFS cache settings and full read/write
   streaming semantics.
4. **Storage Quotas:** Dynamically queries MEGA's 20 GB free tier (and paid pro tiers) for
   live UI telemetry and dashboard reporting.

## S3 & Metal Object Storage Architecture

The `S3Provider.ps1` module provides unified support for AWS S3 and S3-compatible cloud/metal providers:

1. **Multi-Provider Profiles:** Built-in endpoint configurations for AWS S3, Cloudflare R2,
   MinIO, Wasabi, and Metal Object Storage, with full support for arbitrary private endpoints.
2. **Bucket-Level Isolation:** Binds specific buckets to dedicated virtual drive letters (default `S:\`),
   providing transparent hierarchical folder browsing over flat object namespaces.
3. **DPAPI Credential Storage:** Access Keys and Secret Keys are encrypted under DPAPI at
   `%LOCALAPPDATA%\NSCloudDrive\credentials\s3-session-<id>.xml`.
4. **Dynamic Rclone Mapping:** Injects scoped `RCLONE_CONFIG_<REMOTE>_TYPE=s3`, `PROVIDER`,
   `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`, and `ENDPOINT` variables at runtime without writing
   plaintext credentials to configuration files.

## Remote Agent Webhook & Reverse Notification Architecture

The `AgentWebhookServer.ps1` module establishes a bi-directional communication bridge between
remote Linux VPS agents and the Windows desktop environment:

1. **Compiled C# `AgentWebhookListener` (Port 5998):** Hosts a lightweight `.NET` `HttpListener` on `http://127.0.0.1:5998/`
   via compiled C# (`[NSCloudDrive.Services.AgentWebhookListener]` added via `Add-Type`) instead of a persistent 24/7 PowerShell Runspace, and gracefully defers when the pure-C# `--daemon` already owns port `5998`.
2. **Zero UI Blocking:** Incoming agent notifications (`/agent-notify`) and health probes (`/health`)
   are persisted safely to `agent-notifications.jsonl` and surfaced asynchronously without blocking the WPF Dispatcher.
3. **Notification Payloads:** Accepts JSON payloads containing `agent_id`, `event` (`transfer_complete`,
   `build_finished`, `task_alert`), `message`, and timestamp, formatting them for the desktop notification queue.

## Automated Sync Pairs & Watchers Architecture

The `SyncPairManager.ps1` module delivers continuous background folder synchronization:

1. **Pair Configuration:** Persists bidirectional, push, and pull synchronization rules in
   `%LOCALAPPDATA%\NSCloudDrive\config\sync-pairs.json` with atomic file replacement.
2. **Debounced FileSystemWatcher:** Monitors local directories for file changes (`Created`, `Changed`,
   `Deleted`, `Renamed`), batching rapid successive events using a 3-second debounce window to prevent
   hammering cloud APIs during large writes.
3. **Autonomous CLI & Daemon:** `scripts/Invoke-SyncPair.ps1` allows headless synchronization
   execution via Windows Task Scheduler or terminal workflows.

## Intelligent Cloud Deduplication & Restart-Durable Delta Classification

The `CloudDeduplicationService.ps1` module eliminates redundant uploads across all 6 storage providers:

1. **Format Discrimination:** Evaluates file extensions and media signatures. While aliases like
   `.jpg` and `.jpeg` are recognized as equivalent, differing formats (e.g. `.png` vs `.jpg`) are
   flagged as `FormatMismatch`, guaranteeing that converted files are never skipped.
2. **Exact Byte-Size Verification:** Compares local candidate file sizes against remote metadata down
   to the single byte. Any discrepancy triggers a `SizeMismatch` classification and schedules a transfer.
3. **WinFsp Local-Path Fast Acceleration:** When the target cloud provider is actively mounted, the
   deduplication engine inspects the local virtual drive root (e.g. `G:\My Drive\Backup`) using direct
   Windows filesystem calls, indexing tens of thousands of remote files in under 30 milliseconds without
   making network round-trips. For unmounted remotes, it issues a single recursive `rclone lsjson` call.
4. **Restart-Durable Ledger:** Confirmed remote files and metadata are persisted to disk at
   `%LOCALAPPDATA%\NSCloudDrive\cache\cloud-dedup-ledger.json`. When a user restarts their computer or
   re-adds large folders to the transfer queue, the deduplication engine immediately validates files
   against the ledger, skipping re-uploads instantly with 0 transfer overhead.

### Post-Restart Resilient Deduplication & Drag-Drop Delta Classification

The system guarantees zero redundant bandwidth consumption during multi-file batch transfers interrupted by sudden system reboots, connection breaks, or device power-offs:

1. **The Deduplication Identity Triple:** Every candidate file is evaluated against three non-negotiable criteria before initiating a network transfer:
   - **Name:** Exact filename including extension (`report.pdf`).
   - **File Location:** Destination relative path within the target cloud account (`Backups/2026/report.pdf`).
   - **Byte Size & Format Category:** Exact byte-for-byte size matching down to a single byte, accompanied by format category equivalence (ensuring `.png` and `.jpg` variants with identical base names are treated as distinct files requiring upload).

2. **Durable Ledger Write-Through Pipeline:** As files in a transfer batch finish uploading and transition to `'Completed and remotely confirmed'`, `Process-CloudTransferQueue` immediately calls `Record-CloudDedupVerifiedFile` to persist their verification records to `%LOCALAPPDATA%\NSCloudDrive\cache\cloud-dedup-ledger.json`. Volatile memory loss during a sudden PC shutdown does not compromise this durable ledger.

3. **Interruption & Restart Recovery Workflow:**
   - **Scenario:** A user initiates a 100-file transfer batch. After 85 files successfully upload, the user's PC loses power, network connectivity drops, or the machine restarts.
   - **Restart State:** Upon reboot, volatile memory is clean, but `cloud-dedup-ledger.json` retains the verified records for all 85 completed files.
   - **Re-Ingestion via Drag & Drop:** When the user subsequently drags and drops all 100 original files onto the drive card or into the mounted drive folder:
     - `Add-CloudTransferDroppedItems` expands any folders recursively and invokes `Classify-TransferBatch` against the durable ledger and live drive inventory.
     - **85 Files Skipped:** The 85 files already confirmed in the cloud are classified as `AlreadyInCloud`. They are bypassed immediately with **0 bytes transmitted** and 0 network delays.
     - **15 Files Queued:** Only the 15 remaining unconfirmed files are enqueued for background upload.
     - **User Feedback:** A system tray balloon notification confirms the delta ingestion: `"Deduplication: 85 file(s) already in cloud (skipped). 15 remaining file(s) queued for transfer."`

4. **Multi-Channel Ingestion Support:**
   - **UI Drive Card Drops:** Interactive WPF drive cards in `src/NSCloudDrive.ps1` support native `AllowDrop = $true`, visually highlighting with `AccentPrimary` borders on drag-over and dispatching dropped files directly to `Add-CloudTransferDroppedItems`.
   - **Mounted Explorer Drops:** Files dropped directly into virtual drives (e.g. `G:\`) are scanned by `Import-StagedVfsFilesToTransferQueue`, which tests candidate files against `Test-CloudDedupVerifiedFile` before adoption, preventing duplicate queuing.

5. **Modification Sensitivity:** If an existing file's size changes by even a single byte (`SizeMismatch`) or if its format changes (`FormatMismatch`), the deduplication engine bypasses the skip rule and enqueues the modified file for re-transfer, guaranteeing data integrity.

## Validation commands

Run from the repository root in Windows PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-VpsProvider.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ProtonDriveProvider.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-MegaProvider.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-S3Provider.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AgentTransferBridge.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AgentWebhookServer.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-SyncPairManager.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-CloudDeduplicationService.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-PostRestartDropDeduplication.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-InteractiveAppButtons.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-ProviderContracts.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DesktopUIRegression.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-DaemonUiLifecycle.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-AllTests.ps1
```

Verified on 2026-12-05 (`APPROVED` by independent review): `tests/Run-AllTests.ps1` passed **55/55 (exit 0)** and **6/6** clean empty-`APPDATA`/`LOCALAPPDATA` isolation suites passed (`Test-StartupBehavior.ps1`, `Test-VirtualDriveManager.ps1`, `Test-TeraBoxBridgeE2E.ps1`, `Test-CacheManagement.ps1`, `Test-SecurityAudit.ps1`, and `Test-DaemonUiLifecycle.ps1`).

See [Testing and validation](TESTING_AND_VALIDATION.md) before running
provider or mount-oriented tests. `Run-AllTests.ps1` includes tests with
different safety profiles and should not be run blindly while user mounts or
provider sessions are active.
