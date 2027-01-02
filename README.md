<div align="center">

<img src="assets/logos/clouddrive.png" alt="NS Cloud Drive — Virtual Cloud Drive Manager for Windows and Linux" width="112" />

# NS Cloud Drive

**A lightweight Cloud Drive & virtual filesystem for Windows & Linux.**
Mount **Google Drive**, **TeraBox**, **Proton Drive**, **MEGA**, **S3 / R2 / MinIO**, and **Linux VPS (SSH/SFTP)** as native local drives inside **File Explorer** and Linux **FUSE 3** — powered by `rclone` + `WinFsp`.

<p>
  <a href="#system-requirements"><img src="https://img.shields.io/badge/Windows-10%20%2F%2011%20x64%20WPF-0078D4.svg?logo=windows&logoColor=white" alt="Windows 10/11 64-bit WPF Desktop App" /></a>
  <a href="#windows-vs-linux-cli-scope"><img src="https://img.shields.io/badge/Linux-pwsh%20CLI%20%2B%20FUSE%203-0f766e.svg?logo=linux&logoColor=white" alt="Linux CLI and FUSE 3 Mounts" /></a>
  <a href="#architecture--technology-stack"><img src="https://img.shields.io/badge/Engine-rclone%20%2B%20WinFsp%20%2F%20FUSE-ea580c.svg" alt="rclone WinFsp FUSE Virtual Filesystem Engine" /></a>
  <a href="https://github.com/naborajs/CloudDrive/releases/latest"><img src="https://img.shields.io/badge/Release-v2.2.13-2ea44f.svg" alt="Latest Release v2.2.13" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="GNU General Public License v3.0" /></a>
</p>

<p>
  <a href="https://github.com/naborajs/CloudDrive/releases"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.naborajs.me%2Ffunctions%2Fv1%2Fclouddrive-stats%3Fmetric%3Ddownloads" alt="Binary Downloads (excluding checksums)" /></a>
  <a href="#privacy--anonymous-usage-telemetry"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.naborajs.me%2Ffunctions%2Fv1%2Fclouddrive-stats%3Fmetric%3Dinstalls" alt="Active Installs (filtered)" /></a>
  <a href="#privacy--anonymous-usage-telemetry"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.naborajs.me%2Ffunctions%2Fv1%2Fclouddrive-stats%3Fmetric%3Dreturning" alt="Returning Users (2+ distinct days)" /></a>
  <a href="#privacy--anonymous-usage-telemetry"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.naborajs.me%2Ffunctions%2Fv1%2Fclouddrive-stats%3Fmetric%3Dactive7d" alt="Active Users (7d)" /></a>
  <a href="#automated-test-suites"><img src="https://img.shields.io/badge/Tests-59%20CI%20Suites-0969da.svg" alt="Windows PowerShell CI Test Suites" /></a>
</p>

<p>
  <a href="#download--quick-launch"><strong>Download</strong></a> &middot;
  <a href="#supported-cloud-providers"><strong>Providers</strong></a> &middot;
  <a href="#visual-tour--interface"><strong>Video Tour</strong></a> &middot;
  <a href="#key-features"><strong>Features</strong></a> &middot;
  <a href="#quick-start-packaging--installation"><strong>Quick Start</strong></a> &middot;
  <a href="#privacy--anonymous-usage-telemetry"><strong>Privacy</strong></a> &middot;
  <a href="#troubleshooting--faq"><strong>FAQ</strong></a> &middot;
  <a href="https://github.com/naborajs/CloudDrive/discussions/1"><strong>Community</strong></a> &middot;
  <a href="SUPPORT.md"><strong>Support</strong></a>
</p>

<br />

<a href="assets/screenshots/06_windows_explorer_mounts.png">
  <img src="assets/screenshots/06_windows_explorer_mounts.png" alt="NS Cloud Drive — Mount Google Drive (G:) and TeraBox (I:, T:) as Native Local Drives in Windows 11 File Explorer" width="920" />
</a>
<br />
<sub><strong>Live Windows 11 File Explorer:</strong> Google Drive (<code>G:</code>, 4.98 TB) and dual TeraBox accounts (<code>I:</code>, <code>T:</code>, 1.00 TB each) mounted simultaneously as native local disks with real storage bars and provider branding.</sub>

</div>

---

<div align="center">

## Download & Quick Launch

> [!NOTE]
> **Latest release (`v2.2.13`):** See the [release notes](https://github.com/naborajs/CloudDrive/releases/tag/v2.2.13) — includes **Windows Desktop, Linux CLI + Web UI, and Android companion APK**, plus NishDrop P2P Protocol v1, in-app **Report a Problem**, SHA-256 verified auto-updates, Azure Blue Light/Dark theme support, and privacy-first telemetry accuracy.

[![Download Latest Release](https://img.shields.io/badge/Latest%20Release-v2.2.13-2ea44f?style=for-the-badge&logo=github&logoColor=white)](https://github.com/naborajs/CloudDrive/releases/latest)
&nbsp;&nbsp;
[![Download v2.2.13 Windows ZIP](https://img.shields.io/badge/Windows%20x64-Portable%20ZIP-0969da?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Windows-x64.zip)
&nbsp;&nbsp;
[![Download v2.2.13 Linux TAR.GZ](https://img.shields.io/badge/Linux%20x64-CLI%20%2B%20Web%20UI-0f766e?style=for-the-badge&logo=linux&logoColor=white)](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Linux-x64.tar.gz)
&nbsp;&nbsp;
[![Download v2.2.13 Android APK](https://img.shields.io/badge/Android-Companion%20APK-16a34a?style=for-the-badge&logo=android&logoColor=white)](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Android.apk)

| Package | Description | Direct Link | Integrity |
| :--- | :--- | :--- | :--- |
| **`NSCloudDrive-v2.2.13-Windows-x64.zip`** | Portable Windows 10/11 desktop app + built-in TeraBox bridge | [**Download ZIP**](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Windows-x64.zip) | `.sha256` on release |
| **`NSCloudDrive.exe`** | 64-bit Windows launcher & 24/7 pure-C# daemon | [**Download EXE**](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive.exe) | `.sha256` on release |
| **`NSCloudDrive-v2.2.13-Linux-x64.tar.gz`** | Headless Linux CLI (`pwsh` + FUSE 3) & optional Web UI | [**Download TAR.GZ**](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Linux-x64.tar.gz) | `.sha256` on release |
| **`NSCloudDrive-v2.2.13-Android.apk`** | Android companion app (standalone cloud + PC bridge) | [**Download APK**](https://github.com/naborajs/CloudDrive/releases/download/v2.2.13/NSCloudDrive-v2.2.13-Android.apk) | `.sha256` on release |
| **Community & Support** | Feature requests, Q&A, bug reports | [**Discussions**](https://github.com/naborajs/CloudDrive/discussions/1) &middot; [**Issues**](https://github.com/naborajs/CloudDrive/issues/new) | Active |

> [!TIP]
> **First-time Windows setup:** Install [`rclone`](https://rclone.org/) and [`WinFsp`](https://winfsp.dev/) (2.0+), extract `NSCloudDrive-v2.2.13-Windows-x64.zip` to a folder like `C:\Tools\NSCloudDrive`, and launch **`NSCloudDrive.exe`**. Future updates notify you right inside the app.

</div>

---

## Why NS Cloud Drive?

Running out of SSD space while browser tabs and separate cloud sync clients burn gigabytes of RAM? **NS Cloud Drive** unifies your cloud accounts and remote servers into native local disk drives — **without syncing your entire cloud to disk** or keeping bloated background apps open.

| Highlight | What It Gives You |
| :--- | :--- |
| **Ultra-Low Idle RAM** | **21.62 MB PrivWS / 35.12 MB WS** measured across 4 active drives (`G:`, `I:`, `T:`, `V:`) with the pure-C# 24/7 daemon; WPF UI exits cleanly to **0 MB** when closed. |
| **Native OS Mounts** | Real drive letters in **Windows File Explorer** (`WinFsp` NTFS with live storage bars) and **Linux FUSE 3** (`~/CloudDrives/<account>`). |
| **6 Providers, One App** | Multi-account **Google Drive**, **TeraBox**, **Linux VPS (SSH/SFTP)**, **Proton Drive**, **MEGA**, and **S3-compatible** storage with independent drive letters & credentials. |
| **Smart Verified Caching** | Write-mode VFS (`--vfs-cache-mode writes`) keeps read browsing at **0 B** on disk; staged uploads clean up only after remote confirmation & SHA-256 verification. |
| **Zero-Hassle Security** | DPAPI-encrypted tokens with User/SYSTEM NTFS ACLs (Windows) and `chmod 600`/`700` (Linux), secret-redacted logs, and optional opt-out anonymous counting. |
| **Cross-Platform & Scriptable** | Desktop GUI on Windows, headless `pwsh` CLI + `systemd` user units + optional local Python Web UI on Linux. |

---

## Supported Cloud Providers

| Provider | Default Drive | Auth / Backend | Platform Notes |
| :--- | :---: | :--- | :--- |
| **Google Drive** (`gdrive`) | `G:` | OAuth 2.0 PKCE loopback (`127.0.0.1:53682`) | Multi-account isolated DPAPI tokens, live API quota bars |
| **TeraBox** (`terabox`) | `T:` / `I:` | Built-in multi-tenant `NSCloudDrive.TeraBoxBridge.exe` (WebDAV) | No external `cpx.exe` required on Windows; direct rclone env on Linux; 4.0 GB free-tier file limit warning |
| **Linux VPS / Server** (`vps`) | `V:` | SSH / SFTP (PEM/OpenSSH key or password) | Mount remote servers as local drives + direct agent transfer bridge |
| **Proton Drive** (`proton`) | `P:` | Zero-knowledge SRP + TOTP 2FA | Encrypted credential storage & provider-contract startup restore |
| **MEGA** (`mega`) | `M:` | Native rclone MEGA backend (E2EE) | Multi-account safe, DPAPI-protected credentials |
| **S3 / Object Storage** (`s3`) | `S:` | AWS S3, Cloudflare R2, MinIO, Wasabi, Metal | Custom endpoint & bucket configuration |

---

## Table of Contents
1. [Download & Quick Launch](#download--quick-launch)
2. [Why NS Cloud Drive?](#why-ns-cloud-drive)
3. [Supported Cloud Providers](#supported-cloud-providers)
4. [Overview](#overview)
5. [Visual Tour & Interface](#visual-tour--interface)
6. [Key Features](#key-features)
7. [Windows vs Linux CLI Scope](#windows-vs-linux-cli-scope)
8. [Architecture & Technology Stack](#architecture--technology-stack)
9. [System Requirements](#system-requirements)
10. [Quick Start, Packaging & Installation](#quick-start-packaging--installation)
11. [Windows SmartScreen & Unsigned Binary Notice](#windows-smartscreen--unsigned-binary-notice)
12. [Cloud Account Setup Guide](#cloud-account-setup-guide)
    - [Google Drive (OAuth 2.0 PKCE)](#google-drive-setup)
    - [TeraBox (Bridge Mode)](#terabox-setup)
13. [Transfer Engine & Telemetry](#transfer-engine--telemetry)
14. [On-Demand Analytics & Performance Monitoring](#on-demand-analytics--performance-monitoring)
15. [Adaptive Bandwidth & Gaming Optimization](#adaptive-bandwidth--gaming-optimization)
16. [Cache Management, Verified Retention & Detached Dirty Cache Review](#cache-management-verified-retention--detached-dirty-cache-review)
17. [Desktop UI & Theme System](#desktop-ui--theme-system)
18. [Memory Optimization & System Tray](#memory-optimization--system-tray)
19. [Security, Privacy & DPAPI Storage](#security-privacy--dpapi-storage)
20. [Automated Test Suites](#automated-test-suites)
21. [Troubleshooting & FAQ](#troubleshooting--faq)
22. [Known Limitations](#known-limitations)
23. [Contributing](#contributing)
24. [License & Permitted Use](#license--permitted-use)
25. [Questions, Suggestions, and Contact](#questions-suggestions-and-contact)

---

## Overview

**NS Cloud Drive** (`v2.2.13`) merges **Google Drive**, **TeraBox**, **Proton Drive**, **MEGA**, **S3 / Metal Object Storage**, and **Linux VPS (SSH/SFTP)** accounts into native local drives right inside **File Explorer** (WinFsp NTFS) and Linux **FUSE 3** (`~/CloudDrives/<account>`). Files appear like local hardware with capacity bars, folder browsing, on-demand streaming downloads, and a verified SSD staging cache (`D:\CloudCache`) for live uploads — running across 4 active drives at **21.62 MB PrivWS / 35.12 MB WS** under the low-RAM daemon architecture introduced in `v2.1.0`.

Key architectural pillars shipped through **`v2.2.13`**:
- **In-App Update Checker & SHA-256 Verified Updater**: Checks GitHub Releases every 12h (daemon & UI, opt-out via **Options -> General** or `NSCD_NO_UPDATE_CHECK=1`), notifies once per release via tray balloon & Disks banner, enforces HTTPS-only trusted GitHub hosts, verifies `.sha256` checksums + Zip-Slip safety before staging, and updates cleanly without touching user settings, credentials, or cache. Linux CLI adds `nsclouddrive update`.
- **Low-RAM 24/7 Daemon & On-Demand UI Architecture**: A pure-C# .NET 4.8 24/7 Tray/Watchdog/Webhook Daemon (`NSCloudDrive.exe --daemon`, loading `0` PowerShell `System.Management.Automation.dll` modules) paired with an On-Demand PowerShell 5.1 + WPF UI (`--ui`, `--bootstrap-minimized`, `-DaemonControlled`) that exits cleanly to `0 MB` on close-to-tray when no `CloudTransferManager` batch job is active (and hides + auto-exits when an active batch completes).
- **Single Persistent Authenticated `rclone rcd` & Multi-Tenant `NSCloudDrive.TeraBoxBridge.exe`**: All mounted drives run inside one authenticated `rclone rcd` engine with DPAPI-encrypted `rcd-session.key`, in-memory `config/create` remotes, Go heap tuning (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`), and global `CacheDir` namespace isolation—paired with one multi-tenant `NSCloudDrive.TeraBoxBridge.exe` serving all TeraBox accounts concurrently without spawning duplicate `cpx.exe` processes.
- **Persisted Connection Intent & 6 Startup Provider Paths**: Explicit per-account `MountRequested` state persisted independently from `AutoMount` and UI preferences, plus unified startup restore and auto-reconnect support across all **6 providers** (`gdrive`, `terabox`, `vps`, `proton`, `mega`, `s3`).
- **Verified Cache Retention**: Mounts use `--vfs-cache-mode writes` so ordinary browsing and previews do not fill the VFS cache. New configurations default to `RemoveAfterVerifiedUpload` (while preserving legacy `KeepCache` user preferences), and background staged cleanup removes exact source payloads and paired `vfsMeta` files only after remote confirmation and SHA-256 verification.
- **Detached Dirty Cache Review**: Unverified or dirty VFS files left outside active mount cache roots are never auto-uploaded or bulk-deleted; they are preserved for review, reported separately during cache cleanup, and surfaced in Cache Inspector as `Upload state unknown or pending`.
- **Cross-Platform Linux CLI & Web Dashboard**: Headless `pwsh` CLI (`scripts/nsclouddrive` -> `src/cli/nsclouddrive.ps1`), FUSE 3 directory mounts, systemd user services, and an optional local Python Web UI (`src/web/app.py`).
- **Intelligent Cloud Deduplication & Durable Queue**: Pre-transfer verification against remote inventories skips exact path/format/byte-size matches while detecting format or size changes and persisting queue/ledger state across restarts.

---

## Visual Tour & Interface

> [!TIP]
> For a comprehensive, step-by-step walkthrough of all features and screens, see the [Visual User Guide](docs/USER_GUIDE.md).

### Full End-to-End Walkthrough (`2m11s` · 1080p60)

https://github.com/user-attachments/assets/bede96e6-57cb-4fc8-b863-769e9b49e9d4

### Feature Walkthrough Videos

#### 1. Providers & Disks Dashboard (`9.2s`)
Connect and manage Google Drive, TeraBox, VPS SSH/SFTP, Proton Drive, MEGA, and S3 / Metal from one native dashboard instead of separate sync apps.

https://github.com/user-attachments/assets/c98ab8a1-619f-4a9b-9447-fb379a0768fc

#### 2. Smart Cache, Gaming Mode, Themes & Local Redacted Logs (`22.6s`)
Configure SSD cache cleanup policies, adaptive bandwidth & Gaming Mode throttling, local redacted logs, and live **Pure Black ↔ Pure White** theme switching.

https://github.com/user-attachments/assets/5c5f393e-63c5-4537-a193-34f13d38657f

#### 3. Native File Explorer Mounts & Live TeraBox Upload Sync (`38.0s`)
Browse `G:`, `I:`, `T:`, and `V:` as native `FUSE-NTFS` local disks, save files directly inside `I:\CloudDrive Demo`, and watch them sync live in TeraBox Web.

https://github.com/user-attachments/assets/66dadc20-b672-4ad4-aeb6-737bfd82b200

#### 4. On-Demand Live Analytics (`13.1s`)
Diagnostics stay at 0% idle CPU polling until you click `Get Analytics`—displaying live throughput, ICMP ping, SSD cache quota, and per-drive health.

https://github.com/user-attachments/assets/e3ada226-7363-4cf0-a74c-983a9a668fbc

#### 5. GitHub Releases & SHA-256 Download (`20.2s`)
Download standalone Windows builds and Linux packages with verifiable `.sha256` checksums directly from [GitHub Releases](https://github.com/naborajs/CloudDrive/releases).

https://github.com/user-attachments/assets/086903cf-0b3d-42cf-8d85-70b5b985ab23

<details>
<summary><strong>Animated WebP Previews (Lightweight / Offline Fallback)</strong></summary>

<table>
  <tr>
    <td width="50%" align="center">
      <img src="assets/previews/01-full-walkthrough.webp" alt="Full Walkthrough Preview" width="100%" /><br />
      <strong>Full Walkthrough (Highlight)</strong>
    </td>
    <td width="50%" align="center">
      <img src="assets/previews/02-providers-and-disks.webp" alt="Disks Dashboard and Add Cloud Disk Modal" width="100%" /><br />
      <strong>1. Providers &amp; Disks Dashboard</strong>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="assets/previews/03-options-themes-and-logs.webp" alt="Options, Cache Retention, Gaming Mode, Themes, and Logs" width="100%" /><br />
      <strong>2. Smart Cache, Themes &amp; Logs</strong>
    </td>
    <td width="50%" align="center">
      <img src="assets/previews/04-explorer-mounts-and-live-upload.webp" alt="File Explorer Local Disks and Live TeraBox Upload" width="100%" /><br />
      <strong>3. Explorer &amp; Live Upload</strong>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="assets/previews/06-live-analytics-and-dashboard.webp" alt="On-Demand Live Analytics Dashboard" width="100%" /><br />
      <strong>4. On-Demand Live Analytics</strong>
    </td>
    <td width="50%" align="center">
      <img src="assets/previews/05-github-release-download.webp" alt="GitHub Release Archive and SHA-256 Download Walkthrough" width="100%" /><br />
      <strong>5. GitHub Releases &amp; Checksums</strong>
    </td>
  </tr>
</table>

</details>

<details>
<summary><strong>High-Resolution Still Screenshots (Explorer, Dashboard, Transfer Center)</strong></summary>

<p align="center">
  <img src="assets/screenshots/06_windows_explorer_mounts.png" alt="NS Cloud Drive - Windows 11 File Explorer Multi-Account Integration" width="920" />
  <br />
  <em>Figure 1: Windows 11 File Explorer Integration — Multiple cloud accounts (Google Drive G: and TeraBox I:, T:) operating natively as local Windows storage drives with dynamic capacity meters and immediate file access.</em>
</p>

<p align="center">
  <img src="assets/screenshots/01_disks_dashboard.png" alt="NS Cloud Drive - Multi-Account Disks Dashboard" width="900" />
  <br />
  <em>Figure 2: Native Disks Dashboard — Simultaneous multi-account mounting (Google Drive and TeraBox), live health indicators, and one-click cloud drive management.</em>
</p>

<p align="center">
  <img src="assets/screenshots/05_transfer_center.png" alt="NS Cloud Drive - Transfer Center & Verification" width="850" />
  <br />
  <em>Figure 3: Transfer Center &amp; History — Durable queue management, cryptographic confirmation (MD5 / SHA-1 hashes), and remote lifecycle verification.</em>
</p>

</details>

---

## Key Features

- **Native Windows Explorer Disks**: Drives mount under **Devices and drives** as native `Local Disk` volumes with active storage capacity bars showing real free and total gigabytes.
- **6 Supported Cloud & Remote Storage Providers**: Mount and manage accounts across **Google Drive** (`gdrive`), **TeraBox** (`terabox`), **Linux VPS (SSH/SFTP)** (`vps`), **Proton Drive** (`proton`), **MEGA (20 GB E2EE)** (`mega`), and **S3 / Metal Object Storage** (`s3` — AWS, Cloudflare R2, MinIO, Wasabi, Metal) simultaneously with non-conflicting mount letters (`G:`, `T:`, `V:`, `P:`, `M:`, `S:`).
- **Persisted Connection Intent (`MountRequested`) & 6 Startup Provider Paths**: Clicking **Connect** or **Disconnect** persists per-account `MountRequested` state atomically via `Set-CloudAccountMountRequested` inside a named settings mutex (`Invoke-NSCloudDriveSettingsTransaction`). On startup (`Invoke-StartupAutoMount`) and during watchdog cycles (`Invoke-AutoReconnectWatchdog`), all **6 provider paths** are evaluated only for accounts with both `AutoMount` and `MountRequested` enabled—so manually disconnected drives stay disconnected across restarts, and UI preference saves (`Set-NSCloudDriveUiSettings`) patch only changed keys without overwriting newer accounts or connection intent.
- **Intelligent Cloud Deduplication & Delta Classifier**: Pre-transfer verification preventing re-uploading files already present in the cloud with identical path, format, and byte size. Distinguishes format changes (e.g. PNG vs JPG) and size mismatches to ensure altered files are always re-sent, with durable queue (`transfer-jobs.json`) and deduplication ledger (`cloud-dedup-ledger.json`) persistence across restarts.
- **Remote Agent & VPS Workstation Pipeline**: Mount remote VPS environments as native Windows drive letters (`V:`) or transfer directly via `AgentTransferBridge.ps1` and `scripts/Invoke-AgentTransfer.ps1` with optional stream compression (`-Compress`).
- **Remote Agent Reverse Webhook & Windows Alerts**: Built-in HTTP listener on port 5998 (`AgentWebhookServer.ps1`) enabling autonomous AI agents on Linux VPS or localhost to trigger native Windows desktop toast notifications upon task completion.
- **Automated Sync Pairs & File Watchers**: Persistent directory sync pairs (`SyncPairManager.ps1` / `scripts/Invoke-SyncPair.ps1`) with scheduled intervals and debounced `FileSystemWatcher` triggers.
- **Proton Drive, MEGA & S3 Storage Providers**: SRP + 2FA support for Proton Drive, native rclone MEGA backend, and S3-compatible endpoint/bucket configuration via the shared `ProviderContract.ps1` surface.
- **Drag & Drop Drive Reordering**: Reorder cloud drive cards on the dashboard using drag handles; settings persist across restarts via `CardDisplayOrder`.
- **Adaptive Bandwidth Throttling**: Adjusts upload/download limits based on real-time network latency probes (`Measure-NetworkLatencyProbe`), with optional backoff when gaming or conferencing processes are detected (`Test-GamingWorkloadActive`).
- **Smart Notification Engine**: Groups folder uploads, suppresses 0 B background sync notifications, and supports snooze timers (15m, 1h, 4h).
- **Verified Cache Retention & Detached Dirty Cache Review**: Write-mode VFS mounts (`--vfs-cache-mode writes`), policy-driven post-transfer cleanup (`RemoveAfterVerifiedUpload` default, `KeepCache`, `CustomRetention`), SHA-256 verified staged source cleanup (`StagedCacheCleanupWorker`), strict file-lock protection (`Test-FileInUse`), and review-only protection for detached dirty/ambiguous VFS entries.
- **On-Demand Analytics Dashboard**: Hardware resource snapshots, per-account storage quotas, and transfer telemetry collected strictly on-demand—zero idle background CPU polling when closed.
- **Triple-Engine Theme Design**: Options UI offers **Pure Black** and **Pure White**, while the theme engine also retains **Translucent Liquid Glass** (Windows DWM acrylic via `Enable-GlassBackdrop`) for configuration/compatibility use.
- **Ultra-Low Memory Footprint (24/7 C# Daemon + On-Demand WPF UI)**: Runs a pure-C# .NET 4.8 tray/watchdog/webhook daemon (`--daemon`) at idle while unloading the PowerShell/WPF UI to `0 MB` when closed and idle, keeping all drives mounted via one authenticated `rclone rcd` and one multi-tenant `NSCloudDrive.TeraBoxBridge.exe` with `>=120s` idle `EmptyWorkingSet` trimming (**21.62 MB PrivWS / 35.12 MB WS / 142.12 MB Commit** measured across 4 active drives).

---

## Windows vs Linux CLI Scope

NS Cloud Drive shares its core provider contract, settings schema, deduplication service, and durable transfer queue across platforms, while adapting the presentation and filesystem layer to each OS:

| Capability | Windows Desktop (`NSCloudDrive.exe` / `src/NSCloudDrive.ps1`) | Linux & Headless CLI (`scripts/nsclouddrive` / `src/cli/nsclouddrive.ps1`) |
| :--- | :--- | :--- |
| **Runtime & Host** | Pure-C# .NET Framework 4.8 24/7 daemon (`src/launcher/Program.cs` `--daemon`) + On-Demand Windows PowerShell 5.1 WPF GUI (`--ui -DaemonControlled`) | PowerShell Core (`pwsh` 7+) headless CLI (`src/cli/nsclouddrive.ps1`) with bash wrapper (`scripts/nsclouddrive`) |
| **VFS & Mount Driver** | WinFsp 2.0+ (`--network-mode` disabled, `--ThreadCount=24`, `--FileSystemName=NTFS`) inside a single persistent authenticated `rclone rcd` (`G:\`, `T:\`, etc.) | Kernel FUSE 3 (`fusermount3` / `/dev/fuse`, `--allow-other`) mounted as directories under `~/CloudDrives/<account>` |
| **TeraBox Backend** | Built-in multi-tenant `NSCloudDrive.TeraBoxBridge.exe` WebDAV bridge (`TeraBoxBridgeManager.ps1`, optional `cpx.exe` override) + WebView2 / manual session | Direct rclone TeraBox environment (`Get-TeraBoxRcloneEnvironment`), bypassing Windows WebDAV bridge |
| **Config, Data & Cache** | `%LOCALAPPDATA%\NSCloudDrive` (config/data) and `D:\CloudCache` default cache | XDG paths (`~/.config/nsclouddrive`, `~/.local/share/nsclouddrive`) and `~/CloudCache` default cache |
| **Credential Security** | Windows DPAPI (`ProtectedData`) + User/SYSTEM NTFS ACLs (with `icacls` DACL fallback) | POSIX permissions (`chmod 700` / `chmod 600` via `Set-CloudCredentialAcl`) |
| **GUI / Service Mode** | Native WPF dashboard, System Tray icon, Explorer `MountPoints2` cleanup & DriveIcons | `nsclouddrive daemon` (`systemd` user units) + optional local Python Web UI (`src/web/app.py` on `127.0.0.1:8899`) & Chromium CDP login (`src/web/cdp_interceptor.py`) |
| **CLI Commands** | Supports `src/cli/nsclouddrive.ps1` (`status`, `accounts`, `mount`, `unmount`, `transfer`, `cloud-copy`, `queue`, `clear-queue`, `recover`, `daemon`, `ui`, `login`) | Same CLI command surface plus `app` / `gui` desktop wrapper (`scripts/nsclouddrive-app`) and GTK bookmark registration |

---

## Architecture & Technology Stack

NS Cloud Drive is built on a high-reliability architecture combining native Windows C#/.NET launcher host, WPF presentation layer, WinFsp filesystem proxy, and rclone Virtual File System (VFS).

```mermaid
flowchart TD
    subgraph UI ["Desktop Presentation & 24/7 Daemon Layer"]
        EXE["NSCloudDrive.exe --daemon\n(Pure C# .NET 4.8 Tray/Watchdog/Webhook)"]
        WPF["On-Demand WPF Desktop UI\n(PS 5.1 --ui -DaemonControlled / 0 MB on Idle Close)"]
    end

    subgraph CoreServices ["Core Engineering Services"]
        Settings["SettingsManager\n(DPAPI + Atomic JSON)"]
        VFS["VirtualDriveManager\n(Single Authenticated rclone rcd + WinFsp)"]
        Transfer["CloudTransferManager\n(EMA Smoothing + TransferRegistry)"]
        Cache["CacheManager\n(Global CacheDir Isolation + Test-FileInUse)"]
        Bandwidth["AdaptiveBandwidthManager\n(LastWriteTimeUtc Cache + Unlimited Fast-Exit)"]
    end

    subgraph Providers ["Cloud & Remote Integrations"]
        GD["Google Drive API v3\n(OAuth 2.0 PKCE Loopback)"]
        TB["Multi-Tenant TeraBox Bridge\n(Single NSCloudDrive.TeraBoxBridge.exe + DPAPI Control)"]
        VPS["VPS / Remote Server\n(SSH & SFTP / Key & Pass Auth)"]
        PD["Proton Drive\n(Zero-Knowledge SRP / Encryption)"]
        MG["MEGA Storage\n(20 GB E2EE / rclone mega backend)"]
        S3["S3 / Metal Storage\n(AWS, R2, MinIO, Wasabi, Metal)"]
    end

    subgraph WindowsShell ["Windows OS & Shell"]
        Explorer["File Explorer\n(Devices & Drives / Local Disk Bars)"]
        WinFspDriver["WinFsp Kernel FUSE Driver"]
        LocalCache["SSD Local Staging Area\n(D:\\CloudCache)"]
    end

    EXE --> WPF
    EXE --> VFS
    WPF --> Settings
    WPF --> VFS
    WPF --> Transfer
    WPF --> Cache
    WPF --> Bandwidth

    VFS --> WinFspDriver
    WinFspDriver --> Explorer
    VFS --> LocalCache

    VFS --> GD
    VFS --> TB
    VFS --> VPS
    VFS --> PD
    VFS --> MG
    VFS --> S3
    Transfer --> GD
    Transfer --> TB
    Transfer --> VPS
    Transfer --> PD
    Transfer --> MG
    Transfer --> S3
```

### Component Breakdown
- **Pure-C# 24/7 Daemon & On-Demand UI (`NSCloudDrive.exe`)**: 64-bit .NET Framework 4.8 executable (`src/launcher/Program.cs`). Runs as a pure-C# background daemon (`--daemon`, `0` `System.Management.Automation.dll` modules loaded) owning the system tray icon, single-instance IPC (`OpenOrFocusUi`), port `5998` webhook listener, dynamic `1.5s` active / `30-60s` idle mount watchdog (`--recover-mounts`), and bounded teardown (`--stop-mounts` / `EnsureOwnedMountsAndBridgeStopped`). The PowerShell 5.1 + WPF UI launches on demand (`--ui`, `--bootstrap-minimized`, `-DaemonControlled`) and exits cleanly to `0 MB` via `Stop-NSUiBackgroundWorkersAndPool` and `DisposeRunspaceWithTimeout` when closed with no active `CloudTransferManager` batch job (or hides and auto-exits once active batches complete).
- **Single Authenticated Filesystem Engine (`rclone rcd` + `WinFsp` / `FUSE 3`)**: On Windows, `VirtualDriveManager.ps1` consolidates all active mounts into one persistent authenticated `rclone rcd` daemon (`--rc-user`/`--rc-pass`, DPAPI-encrypted `rcd-session.key` with CurrentUser+SYSTEM ACLs, in-memory `config/create`, `mount/mount`, `mount/unmount`, `mount/listmounts`) tuned with Go heap env vars (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`) and always-mounted responsiveness (`--dir-cache-time 72h`, `--attr-timeout 30s`, `--vfs-read-ahead 16M`, `--vfs-write-back 1s`, `--vfs-cache-poll-interval 20s`, `--ThreadCount=24`). `CacheManager.ps1` enforces global `CacheDir` per-remote namespace isolation with `Test-FileInUse` and dirty-upload safety.
- **Multi-Tenant TeraBox Bridge (`NSCloudDrive.TeraBoxBridge.exe`)**: A single multi-tenant .NET Framework 4.8 WebDAV bridge process (`src/bridge/TeraBoxWebDavBridge.cs`, `TeraBoxBridgeManager.ps1`) serves all TeraBox accounts concurrently over a DPAPI-protected control listener, prunes `_dirCache`/`_dlinkCache` entries on a 30s TTL, trims idle working set after `>=120s` of inactivity, and is preferred over external `cpx.exe` (eliminating duplicate port `19191` processes). Linux CLI mounts use the direct rclone TeraBox environment (`Get-TeraBoxRcloneEnvironment`).
- **Background Service & Security Efficiency**: Uses a bounded `RunspacePool` (`BackgroundOperationManager.ps1`), `LastWriteTimeUtc` settings caching + `Unlimited` fast-exit (`AdaptiveBandwidthManager.ps1`), and a compiled C# `AgentWebhookListener` (`AgentWebhookServer.ps1`). Native Windows DPAPI (`ProtectedData`) encrypts OAuth tokens, RC session keys, and cookies with CurrentUser + SYSTEM ACL isolation (`SetAccessRuleProtection`) on Windows and POSIX `chmod 600` / `700` on Linux.

---

## System Requirements

### Windows Desktop
- **Operating System**: Windows 10 (version 1809 or higher) or Windows 11 (64-bit).
- **Runtime Environment**: Microsoft .NET Framework 4.8 and Windows PowerShell 5.1 (pre-installed on Windows 10/11).
- **Rclone (`rclone.exe`, required, not bundled)**: Install [rclone](https://rclone.org/) separately and make it available on `PATH`, via `RCLONE_EXE_PATH`, or in app-local tools (`%LOCALAPPDATA%\NSCloudDrive\tools\rclone\rclone.exe`).
- **Virtual Filesystem Driver (`WinFsp`, required, not bundled)**: Install [WinFsp](https://winfsp.dev/) (version 2.0 or higher) separately for native Windows drive mounting.
- **TeraBox Bridge (Included on Windows)**: Built-in `NSCloudDrive.TeraBoxBridge.exe` is bundled directly in the Windows package and auto-compiled via .NET Framework 4.8 `csc.exe` when running from source — no external `cpx.exe` download is required. Optional overrides remain supported via `CPX_EXE_PATH`, `PATH`, or `%LOCALAPPDATA%\NSCloudDrive\tools\cpx\cpx.exe`.
- **Web Engine (`WebView2`, external dependency)**: Microsoft Edge WebView2 Runtime (installed by default on most Windows 10/11 systems, or available separately from Microsoft if missing; used for in-app browser authentication such as TeraBox session capture).
- **Local Storage**: 10 GB or more free SSD space recommended for staging cache (e.g., `D:\CloudCache`).

### Linux CLI & Optional Web Dashboard
- **Operating System**: Linux (`x86_64`, `arm64`, or `arm32`; `scripts/install-linux.sh` supports APT, DNF, YUM, Pacman, Zypper, and APK environments).
- **Runtime & Tools**: PowerShell Core (`pwsh`), `rclone`, and `fuse3` (`fusermount3` / `/dev/fuse`); `python3` and a Chromium-based browser are required only for the optional local Web UI (`src/web/app.py`) and automated TeraBox browser sign-in (`src/web/cdp_interceptor.py`).

---

## Quick Start, Packaging & Installation

### Option 1: One-Command Install (Recommended — Windows & Linux)

**Windows (PowerShell — auto-detects Windows 10 / 11 / 12 & architecture, verifies SHA-256):**
```powershell
irm https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-windows.ps1 | iex
```
*(Supports `-DryRun`, `-InstallDir`, `-NoShortcut`, and `-NoLaunch` when run from disk.)*

**Linux (Terminal — auto-installs dependencies & launchers):**
```bash
curl -fsSL https://raw.githubusercontent.com/naborajs/CloudDrive/main/scripts/install-linux.sh | bash
```

### Option 2: Published Release (Manual Download)
1. Open **[Releases Latest](https://github.com/naborajs/CloudDrive/releases/latest)** (**`v2.2.13`**).
2. Download **`NSCloudDrive-v2.2.13-Windows-x64.zip`** and extract it to any folder (e.g. `C:\Tools\NSCloudDrive`).
3. Double-click **`NSCloudDrive.exe`** to launch the dashboard.

### Option 3: Native Executable Launcher (For Cloned Repository)
If you have cloned this repository, simply double-click **[`NSCloudDrive.exe`](NSCloudDrive.exe)** located directly in the root directory.

### Option 4: Windows Command Prompt / PowerShell Terminal
```cmd
.\NSCloudDrive.cmd
```
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\src\NSCloudDrive.ps1
```

### Option 5: Linux CLI & Daemon Setup (From Repository or Linux Tarball)
```bash
bash ./scripts/install-linux.sh
nsclouddrive status
nsclouddrive mount all
nsclouddrive ui start
```

### Building `v2.2.13` Release Packages from Source
`scripts/Package-Release.ps1` packages Windows, Linux, and Android artifacts along with `.sha256` checksum files:
```powershell
.\scripts\Package-Release.ps1 -Version 2.2.13
```
This outputs `dist/NSCloudDrive-v2.2.13-Windows-x64.zip` and `dist/NSCloudDrive-v2.2.13-Linux-x64.tar.gz` along with `.sha256` checksum files.

---

## Windows SmartScreen & Unsigned Binary Notice

> [!NOTE]
> When launching `NSCloudDrive.exe` for the first time, Windows Defender SmartScreen may display an alert stating:
> **"Windows protected your PC — Microsoft Defender SmartScreen prevented an unrecognized app from starting."**

### Why does this appear?
Commercial Extended Validation (EV) code-signing certificates cost hundreds of dollars annually. As an independent developer project published directly on GitHub, NS Cloud Drive binaries are distributed unsigned or self-signed. Windows SmartScreen displays this prompt for any newly downloaded executable until it accumulates global download reputation.

### How to proceed safely:
1. Click **More info** on the SmartScreen dialog.
2. Click **Run anyway**.
3. Verify the integrity of your download against the `.sha256` checksum published with the GitHub release (or against [`NSCloudDrive.exe.sha256`](NSCloudDrive.exe.sha256) when running directly from a cloned repository):
```powershell
Get-FileHash -Path .\NSCloudDrive.exe -Algorithm SHA256
```

---

## Cloud Account Setup Guide

### Google Drive Setup
1. Open NS Cloud Drive and navigate to **Disks**.
2. Click **Add Cloud Disk** and select **Google Drive**.
3. Choose your preferred drive letter (e.g., `G:`, `H:`, `N:`) and mount mode (Read-Write or Read-Only).
4. Click **Authenticate with Google**. Your default browser will open the secure Google OAuth 2.0 loopback page (`http://127.0.0.1:53682`).
5. Grant permission to access Google Drive. NS Cloud Drive verifies the returned cryptographic token, retrieves your profile name/avatar, and securely encrypts credentials via DPAPI.
6. The drive mounts instantly and appears in File Explorer as a Local Disk.

### TeraBox Setup
> [!NOTE]
> **Windows prerequisites:** Windows TeraBox mounts use the **built-in** `NSCloudDrive.TeraBoxBridge.exe` WebDAV bridge (bundled in the Windows release archive and auto-compiled from source when needed — no external `cpx.exe` required), alongside `rclone`, WinFsp, and WebView2 Runtime for WebView2 session login. Linux CLI mounts bypass the Windows bridge and use the direct rclone TeraBox environment.

1. Open NS Cloud Drive and click **Add Cloud Disk** -> **TeraBox**.
2. Select an available drive letter (e.g., `T:`, `I:`).
3. Authenticate using your TeraBox session credentials. The built-in TeraBox WebDAV bridge daemon (`NSCloudDrive.TeraBoxBridge.exe`) connects and initializes virtual drive communication automatically.
4. TeraBox accounts are isolated in distinct directories and mount points.

> [!IMPORTANT]
> TeraBox's free plan enforces a maximum single-file upload limit of 4.0 GB. Staging files larger than 4.0 GB will display a warning indicator in the transfer dashboard.

---

## Transfer Engine & Telemetry

The NS Cloud Drive transfer engine provides real-time streaming telemetry, post-restart resilience, and comprehensive transfer isolation:
- **Intelligent Pre-Transfer Deduplication**: Compares candidate files against the remote cloud storage inventory by **Name, File Location, and exact single-byte Size & Format**. Identical files already present in the cloud are skipped instantly with 0 byte transfer overhead.
- **Post-Restart Interruption Resilience**: If a large batch transfer (e.g. 100 files) is interrupted after 85 files because your PC turned off, rebooted, or the connection broke, NS Cloud Drive saves every remote confirmation to a durable on-disk ledger (`cloud-dedup-ledger.json`). When you restart your PC and drag & drop all 100 files again, the system recognizes the 85 completed files in <10ms, skips them entirely, and uploads only the 15 remaining unsent files.
- **Format & Size Modification Sensitivity**: Detects format differences (e.g. `.png` vs `.jpg` with identical base names) and byte-size modifications, ensuring modified files are always re-transferred.
- **Native UI Drag-and-Drop Ingestion**: Drag files or folders directly onto any cloud drive card in the UI or into mounted Explorer drives. Drive cards highlight with accent borders and trigger automatic directory expansion and deduplication.
- **Exponential Moving Average (EMA)**: Instantaneous transfer speeds fluctuate wildly due to cloud chunking. NS Cloud Drive applies an EMA filter ($\alpha = 0.25$) to calculate smooth, jitter-free speeds and dependable ETAs.
- **Multi-Transfer Registry (`TransferRegistry`)**: Each active file is tracked by its unique composite identifier (`$drive:$remotePath`). Transferring multiple files simultaneously will never cause UI name collisions or misplaced progress bars.
- **Live Transfer Queue**: The Disks dashboard features a live queue monitor displaying active uploads, pending staged items, and queued background synchronizations.
- **Safe Transfer Cancellation**: Clicking **Cancel** halts rclone's background transfer worker via rclone RC API (`vfs/queue-set-expiry` and process management) without deleting your local source file or leaving corrupt remote chunks.

---

## On-Demand Analytics & Performance Monitoring

NS Cloud Drive provides a built-in diagnostics monitor designed with zero idle CPU overhead:
- **Zero Background Polling**: Diagnostic metrics and hardware counters are collected strictly on-demand when navigating to the Analytics tab.
- **Per-Mount Health Diagnostics**: Real-time responsiveness testing for each mounted virtual filesystem root (`WinFsp NTFS`).
- **Network Latency & Throughput Probes**: Live round-trip ICMP ping and provider response timing to prevent bufferbloat.
- **Hardware Footprint Transparency**: Direct visibility into process memory, working set size, and local cache quota pressure.

<p align="center">
  <img src="assets/screenshots/03_analytics_dashboard.png" alt="NS Cloud Drive - On-Demand Analytics Dashboard" width="900" />
  <br />
  <em>Figure 4: On-Demand Analytics — Real-time mount health breakdown, latency probes, SSD cache pressure, and host hardware footprint.</em>
</p>

---

## Adaptive Bandwidth & Gaming Optimization

NS Cloud Drive ensures cloud synchronization never interrupts competitive gaming, video conferencing, or high-definition streaming:
- **Adaptive Limit Policy**: Samples network latency every 10 seconds (`Measure-NetworkLatencyProbe`). If round-trip ping increases significantly, upload speeds back off smoothly to preserve interactive responsiveness.
- **Gaming Workload Guard**: Automatically detects active gaming processes (Steam, Discord, OBS, Valorant, CS2, Fortnite, etc.) via `Test-GamingWorkloadActive` and throttles background uploads to a lightweight rate (250 KB/s – 1.5 MB/s).
- **Manual Rate Caps**: Choose between **Adaptive**, **Unlimited**, or **Custom** bandwidth limits in the Options tab.

---

## Cache Management, Verified Retention & Detached Dirty Cache Review

Virtual drives use `--vfs-cache-mode writes` so normal folder browsing, streaming, and file previews do not fill local storage with read cache. Local cache cleanup is governed by **verified cache retention** and **detached dirty cache review**:

1. **Verified Cache Retention (`PostTransferCachePolicy`)**:
   - **`RemoveAfterVerifiedUpload` (default for new settings)**: Sets active mount `--vfs-cache-max-age` to `5m`, and removes explicitly selected staged payloads plus paired `vfsMeta` files only after remote upload confirmation (`StagedCacheCleanupWorker` / `Invoke-ConfirmedStagedVfsSourceCleanup`) verifies account namespace, live mount ownership, reparse-point safety, file size, UTC timestamp, and SHA-256 content and metadata fingerprints.
   - **`KeepCache`**: Retains verified write cache for up to `45m` (`--vfs-cache-max-age 45m`). Unversioned legacy `KeepCache` preferences in existing `settings.json` files are preserved rather than silently overwritten.
   - **`CustomRetention`**: Allows configuring `PostTransferRetentionMinutes` (`1` to `43200` minutes / 30 days).
2. **Inactivity TTL Eviction (`Invoke-InactivityCacheEviction`)**:
   - Non-VFS local cache uses size-dependent inactivity windows (`< 1 GB`: **5 minutes**, `1–3 GB`: **20 minutes**, `> 3 GB`: **45 minutes**).
   - Clean VFS files inside inactive historical roots expire only after the configured retention window when mount ownership is known and `vfsMeta` explicitly reports `Dirty: false`.
3. **In-Use & Ownership Protection**:
   - Files locked by external processes (`Test-FileInUse`) and dirty (`Dirty: true`) or unknown-ownership VFS roots are never evicted (`Remove-SafeCacheFileEntry` fails closed when mount ownership cannot be verified). Under `--vfs-cache-mode writes`, active write cache lives inside `<CacheDir>\vfs\<remote>` and `vfsMeta\<remote>` (so pure reads stay at `0 bytes` on disk).
   - **Restart & Shutdown Recovery (`Invoke-StartupCacheRecovery`, `Invoke-ShutdownCacheCleanup`)**: On clean app/daemon exit and again on startup (covering sudden power-off or reboot recovery), NS Cloud Drive sweeps settled clean (`Dirty: false`) VFS files and empty legacy account folders while strictly preserving unfinished `Dirty: true` uploads and locked files.
4. **Detached Dirty Cache Review**:
   - When a remount creates a new VFS namespace or an earlier session leaves dirty/unverified VFS files (`Dirty: true` or missing/malformed `vfsMeta`) outside any active mount cache root, NS Cloud Drive keeps them **review-only**—it neither auto-uploads orphaned cache without an explicit user selection nor bulk-deletes it.
   - **Clean Cache** (`Invoke-SafeCacheCleanup`) reports preserved detached dirty/unknown writes separately (`SkippedDetachedDirtyCount` / `SkippedDetachedDirtyBytes`) from mount-owned files (`SkippedMountOwnedCount`), and warns: *"An empty current transfer queue does not prove detached uploads finished."*
   - **Cache Inspector** marks detached dirty/unverified VFS entries as `Upload state unknown or pending` (`IsEvictable = $false`). Re-drop or re-select the original local source files to link matching staged revisions (`Start-SelectedStagedCacheLinkWorker` + `Test-RemoteCloudFileDeduplication`) or queue remaining unsent files.

---

## Desktop UI & Theme System

NS Cloud Drive features a responsive Windows Presentation Foundation (WPF) interface designed with strict character encoding compliance (0 raw non-ASCII unicode bytes; all glyphs use `[char]0x...` syntax):
- **Pure Black (`#000000`)**: Deep contrast OLED dark theme with vibrant accents.
- **Translucent Liquid Glass**: Windows DWM acrylic material backdrop with subtle blur effects (supported via settings configuration and CLI).
- **Pure White (`#F8FAFC`)**: Clean, crisp light theme with refined typography and contrast.

<p align="center">
  <img src="assets/screenshots/02_options_themes.png" alt="NS Cloud Drive - Options and Theme Configuration" width="900" />
  <br />
  <em>Figure 5: Options & Preferences — Instant theme selection, SSD staging cache thresholds, Explorer integration, and Windows startup settings.</em>
</p>

---

## Memory Optimization & System Tray

NS Cloud Drive is engineered to keep all cloud drives mounted 24/7 with minimal RAM overhead:
- **Pure-C# 24/7 Daemon & On-Demand WPF UI**: `NSCloudDrive.exe --daemon` stays resident in pure C# (.NET 4.8, `0` `System.Management.Automation.dll` modules loaded) managing the system tray, webhook listener, and mount watchdog. Closing the WPF UI (`-DaemonControlled`) when no `CloudTransferManager` batch job is active exits the PowerShell/WPF UI process cleanly to **`0 MB`** (while hiding and auto-exiting if a batch job is still running).
- **UI & Background Service Idle Efficiency**: Hidden UI state skips `Update-AllUIState`, reuses cached brushes (`Get-CachedBrush`), switches watchdog polling dynamically (`1.5s` active / `30-60s` idle), pools background workers via `RunspacePool`, fast-exits `AdaptiveBandwidthManager` on `Unlimited`, and triggers Gen2 GC before `Invoke-MemoryTrim`.
- **Idle Working-Set Trimming & Go Heap Release**: After `>=120s` of zero active transfers, Win32 `EmptyWorkingSet` trims the daemon, single persistent `rclone rcd` (`GODEBUG=madvdontneed=1`, `GOGC=35`, `GOMEMLIMIT=96MiB`), and multi-tenant `NSCloudDrive.TeraBoxBridge.exe` (alongside 30s TTL pruning for `_dirCache`/`_dlinkCache`).
- **Verified Live 4-Drive Benchmark (`G:`, `I:`, `T:`, `V:`)**: With 4 active drives mounted (`Get-ChildItem` responsiveness `G:\` 2.5 ms, `I:\` 1.0 ms, `T:\` 0.7 ms, `V:\` 1.9 ms) and `>=120s` idle trim (1 daemon + 1 `rclone rcd` + 1 `NSCloudDrive.TeraBoxBridge.exe`, 0 `cpx.exe`, 0 UI), total idle memory measured **21.62 MB PrivWS / 35.12 MB WS / 142.12 MB Commit** (down from **42.42 MB PrivWS / 211.55 MB WS / 481.44 MB Commit** before refactor — **-83.4% Working Set, -70.5% Private Commit**).
- **Single-Instance Enforcement**: Re-launching `NSCloudDrive.exe` signals `OpenOrFocusUi` to restore an existing hidden window or launch `--ui` on demand.

---

## Security, Privacy & DPAPI Storage

- **DPAPI Encryption**: All authentication tokens, client credentials, and cookies are encrypted using Windows Data Protection API (`System.Security.Cryptography.ProtectedData`).
- **Strict File Access Control Lists (ACLs)**: Credential files are restricted exclusively to the active Windows User SID (`Disable-AccountInheritance`), blocking unauthorized access from other local accounts.
- **Redacted Diagnostics**: The logging framework automatically scrubs OAuth tokens, session cookies, and private tokens before writing to disk.
- **Zero Insecure Shell Execution**: Replaced all unmanaged ThreadPool script blocks with compiled C# thread workers to prevent runspace termination.

For the full policies, see the [Privacy Policy](PRIVACY.md), [Security Policy](SECURITY.md), and [Support](SUPPORT.md) pages.

### Privacy & Anonymous Usage Telemetry

Because **NS Cloud Drive is free, open-source software (GPLv3)** (see [License & Brand Policy](#license--permitted-use)), we keep telemetry minimal, transparent, and strictly **user-controlled**:

- **What IS sent (at most once every 24 hours, only when enabled):**
  1. `hash` — a 64-character SHA-256 hash of a randomly generated local install UUID (the raw UUID is never transmitted)
  2. `version` — the NS Cloud Drive version string (e.g., `2.2.13`)
  3. `platform` — the OS family only (`windows`, `linux`, `android`, `ios`, or `unknown`)
- **What is NEVER collected or stored:**
  - No emails, names, usernames, machine hostnames, OS user IDs, or hardware serial numbers
  - No file names, folder names, file sizes, transfer contents, or cloud storage URLs
  - No OAuth tokens, cookies, API keys, credentials, or connected account identities
  - No raw IP addresses in the database (only a day-rotated one-way SHA-256 bucket hash is used temporarily for abuse rate limiting and automatic burst deduplication)
  - No third-party ad trackers, analytics SDKs, or behavioral profiling
- **Endpoint & Backend:** Heartbeats post directly to our self-hosted aggregate endpoint (`https://api.naborajs.me/functions/v1/clouddrive-ping`), stored inside an isolated `clouddrive` Postgres schema with Row-Level Security enabled (`anon`/`authenticated` access blocked). The public stats endpoint (`clouddrive-stats`) exposes **only aggregate integer totals** for the README badges above (`binary downloads` excluding `.sha256` checksum files via hourly GitHub Releases snapshots, `active installs` with burst/test noise quarantined, `returning users` seen on 2+ distinct UTC days, and `active users (7d)`). CI environments (`CI`, `GITHUB_ACTIONS`, `TF_BUILD`) are automatically suppressed.
- **How to Disable (Your Choice Anytime):**
  - Uncheck **Options → Privacy, Data & Updates → "Share anonymous usage count (install ID hash, app version, OS only)"**, **or**
  - Set `AnonymousTelemetry` to `false` in `settings.json`, **or**
  - Set environment variable `NSCD_NO_TELEMETRY=1` or `DO_NOT_TRACK=1`.
  - When disabled, zero telemetry requests are made and the app functions identically.

### Local-First Weekly Greeting, Bandwidth Ledger & Leaderboard (Phase 1)

NS Cloud Drive now tracks numeric-only bandwidth and verified-storage totals **strictly locally** inside `usage-ledger.json` (zero filenames, paths, hashes, or emails):

- **Low-SSD-wear writes:** Counters update in memory and flush atomically **at most once every 5 minutes when dirty**, or on window close / exit. Nothing writes while idle.
- **Weekly Greeting Card:** Appears once per ISO week when you open the UI (configurable/disableable in **Options → Privacy, Data & Updates**).
- **Upgraded Analytics & New `Leaderboard` Tab:** View your 7-day Up/Down bandwidth mini-bars and preview your **Bandwidth Transferred** and **Storage Managed** cards locally under all 8 Desktop themes (**0 extra background RAM**).
- **Opt-In by Default:** `ShareLeaderboardStats` defaults to `false` (Phase 1 sends **zero** leaderboard requests to any server). Public display names automatically block email addresses and default to an anonymous alias (e.g., `Swift Otter #4821`). Use **Reset Local Usage Stats** anytime to delete the local ledger.

<p align="center">
  <img src="assets/screenshots/04_logs_diagnostics.png" alt="NS Cloud Drive - Security Audit & Diagnostic Logs" width="900" />
  <br />
  <em>Figure 6: Security & Audit Log Viewer — Real-time sanitized logging, per-account event tracing, severity filtering, and privacy retention rules.</em>
</p>

---

## Automated Test Suites

NS Cloud Drive includes an automated regression suite executed under `Set-StrictMode -Version Latest`. The Windows CI workflow (`.github/workflows/ci.yml`) runs PowerShell AST syntax validation, a tracked-file secret scan, and the Windows PowerShell 5.1 master runner:

```powershell
.\tests\Run-AllTests.ps1
```

| Runner / Suite Group | Scope & Coverage | Verification Notes |
| :--- | :--- | :--- |
| `tests/Run-AllTests.ps1` (57 scripts) | Settings transactions & `MountRequested` persistence (`Test-SettingsManager.ps1`), optional anonymous usage telemetry & opt-out controls (`Test-UsageTelemetry.ps1`), in-app update checker & SHA-256 verified updater (`Test-UpdateChecker.ps1`), 6-provider contracts (`Test-ProviderContracts.ps1`), multi-tenant TeraBox WebDAV bridge & live `rclone` E2E (`Test-TeraBoxBridgeManager.ps1`, `Test-TeraBoxBridgeE2E.ps1`), shared `rclone rcd` mount builders & ownership (`Test-VirtualDriveManager.ps1`, `Test-MountOwnershipSafety.ps1`), transfer direction/deduplication/queue recovery (`Test-TransferDirectionAndIdentity.ps1`, `Test-CloudTransferManager.ps1`, `Test-BackendCorrectnessAndSync.ps1`), verified cache cleanup & global `CacheDir` isolation (`Test-CacheManagement.ps1`, `Test-CacheUiOperationManager.ps1`, `Test-StagedCacheCleanupWorker.ps1`), WPF UI & security (`Test-OptionsPage.ps1`, `Test-DesktopUIRegression.ps1`, `Test-StartupAutoMountTimer.ps1`, `Test-SecurityAudit.ps1`) | Verified in Windows PowerShell 5.1; **6/6** clean empty-`APPDATA`/`LOCALAPPDATA` isolation suites passed (including `tests/Test-DaemonUiLifecycle.ps1`) |
| Standalone Cross-Platform, Web UI & E2E Tests | `tests/Test-LinuxCrossPlatformSupport.ps1`, `tests/Test-LinuxDesktopApp.ps1`, `tests/Test-LinuxE2EOpaqueBox.ps1`, `tests/Test-CloudCopySameProviderE2E.ps1`, `tests/Test-WebUiAndBrowserLogin.ps1`, `tests/Test-FullWindowsUIEndToEnd.ps1`, `tests/test_linux_web_dashboard.py` | Executed selectively on Windows / Ubuntu WSL (`pwsh` + `python3` unittest) |

> [!NOTE]
> **Test scope limits:** Automated suites primarily rely on isolated sandboxes, mocked provider responses, or local `:local:` rclone remotes (with read-only listing checks in specific scripts). They do **not** certify authenticated live uploads across every provider, physical machine reboots, or a full multi-distribution Linux installation matrix. See [docs/engineering/INCIDENTS_AND_FIXES.md](docs/engineering/INCIDENTS_AND_FIXES.md) for per-incident evidence and limits.

---

## Troubleshooting & FAQ

### 1. Drive G: shows under "Network locations" without a storage bar
- **Cause**: Windows Explorer retained a stale UNC share key in `HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2`.
- **Solution**: NS Cloud Drive automatically purges stale `##server#*` keys upon startup and unmount. You can also click **Disconnect** and **Mount** to trigger an Explorer refresh (`SHChangeNotify`).

### 2. "Found pending staged files (0 B)" notification keeps appearing
- **Cause**: Previous releases treated empty read-cache files as dirty writes.
- **Solution**: Resolved in this release candidate. Only verified dirty files (`vfsMeta` `Dirty: true`) trigger background sync, and 0 B sync notifications are suppressed.

### 3. Transfer shows 1.3 GB/s on TeraBox but fails later
- **Cause**: TeraBox free tier limits single-file uploads to 4.0 GB. Writing to the local SSD cache completed at local disk speed, but the remote upload was rejected by TeraBox.
- **Solution**: NS Cloud Drive displays a warning badge for any staged file exceeding 4.0 GB on TeraBox accounts.

### 4. Can I mount Google Drive or TeraBox as a local drive letter on Windows?
- Yes. NS Cloud Drive mounts Google Drive, TeraBox, Proton Drive, MEGA, S3-compatible buckets, and SSH/SFTP VPS servers as native Windows drive letters (`G:`, `T:`, `I:`, `V:`, `P:`, `M:`, `S:`) using `WinFsp` + `rclone` with on-demand streaming access and live Explorer storage meters.

### 5. Does NS Cloud Drive work on Linux?
- Yes. The Linux package includes a headless PowerShell Core (`pwsh`) CLI (`nsclouddrive`), kernel **FUSE 3** directory mounts under `~/CloudDrives/<account>`, `systemd` user units, and an optional local Python Web Dashboard (`127.0.0.1:8899`).

### 6. How is NS Cloud Drive different from running raw `rclone mount`?
- Raw `rclone` requires manual config files, startup scripts, and separate processes per remote. NS Cloud Drive manages all accounts inside one persistent authenticated `rclone rcd` daemon with DPAPI-encrypted credentials, a built-in multi-tenant TeraBox WebDAV bridge, verified SSD write-cache cleanup, deduplicated transfers, gaming-aware bandwidth throttling, and an optional on-demand WPF desktop UI that exits to `0 MB` when closed.

---

## Known Limitations

- **TeraBox API Limits**: TeraBox bridge streaming depends on local session cookies and WebDAV relay. High-volume parallel chunking may be throttled by TeraBox servers.
- **Antivirus Inspection**: Real-time antivirus scanners scanning the local cache folder (`D:\CloudCache`) may temporarily lock files during in-use checks.
- **Elevated Explorer**: Windows Explorer running in an elevated administrator context cannot view drives mounted in a non-elevated user context due to Windows token isolation.

---

## Contributing

Contributions, bug reports, and suggestions are welcome! Please review [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards, strict mode guidelines, and PR procedures, and see the [Code of Conduct](CODE_OF_CONDUCT.md), [Security Policy](SECURITY.md), [Privacy Policy](PRIVACY.md), and [Support](SUPPORT.md) pages.

By contributing to NS Cloud Drive, you agree that your contributions will be licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE).

---

## License & Permitted Use

**NS Cloud Drive** is free and open-source software licensed under the **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** (an OSI-approved copyleft license).

### Plain English Summary:
- **Free & Open Source (`GPL-3.0`)**: You are free to inspect, run, modify, share, and redistribute the source code and binaries for personal, educational, or organizational use.
- **Copyleft Protection**: Any distributed derivative or modified version must **also** disclose its complete corresponding source code under **GPL-3.0** and preserve the original copyright notices (`Copyright © 2026 NABORAJ SARKAR`). Nobody can take NS Cloud Drive, modify it, and redistribute it as a closed-source proprietary app.
- **Brand & Name Protection ([TRADEMARK.md](TRADEMARK.md))**: Forks are welcome, but modified versions must use a distinct name and icon and must not imply they are official NS Cloud Drive builds.
- **Commercial Dual-Licensing**: If your organization needs a commercial exception outside GPL-3.0 terms, contact **NABORAJ SARKAR** directly.

For the full legal terms, read [LICENSE](LICENSE) and [TRADEMARK.md](TRADEMARK.md).

---

## Questions, Suggestions, and Contact

If you have questions, suggestions, feedback, or want to discuss contributing or proposing new features for NS Cloud Drive, please join our community discussion or open an issue. You can also contact the developer directly by email.

- **Community Discussion Hub**: [Discussions #1](https://github.com/naborajs/CloudDrive/discussions/1)
- **Issue Tracker**: [Open an Issue](https://github.com/naborajs/CloudDrive/issues)
- **Support**: [SUPPORT.md](SUPPORT.md)
- **Code of Conduct**: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- **Developer & Copyright Holder**: **NABORAJ SARKAR** (© 2026)
- **Contact Email**: [nishant.ns.business@gmail.com](mailto:nishant.ns.business@gmail.com)
