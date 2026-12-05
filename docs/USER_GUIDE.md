# NS Cloud Drive — Visual User Guide & Interface Walkthrough

Welcome to the **NS Cloud Drive User Guide**. This document provides an in-depth visual tour and operational walkthrough of all core features, screens, and workflows in the application—designed to give cloud accounts native local-drive feel with verified SSD staging and minimal RAM usage.

### Full End-to-End Walkthrough Video (`2m11s` · 1080p60 with Smooth Ambient Audio)

https://github.com/user-attachments/assets/bede96e6-57cb-4fc8-b863-769e9b49e9d4

<details>
<summary><strong>Animated WebP Highlight Preview</strong></summary>

<p align="center">
  <img src="../assets/previews/01-full-walkthrough.webp" alt="NS Cloud Drive End-to-End Walkthrough Preview" width="900" />
  <br />
  <em>Animated highlight of launching NS Cloud Drive, switching providers and themes, saving a file directly to a mounted drive, verifying live cloud upload in TeraBox Web, downloading from GitHub, and checking on-demand Analytics.</em>
</p>

</details>

---

## 1. Disks Dashboard (Main Screen)

The **Disks Dashboard** is the primary hub of NS Cloud Drive. It provides real-time visibility into all configured cloud accounts, active Windows mount points, and quick management actions.

https://github.com/user-attachments/assets/c98ab8a1-619f-4a9b-9447-fb379a0768fc

<p align="center">
  <img src="../assets/previews/02-providers-and-disks.webp" alt="Disks Dashboard and Add Cloud Disk Walkthrough" width="900" />
  <br />
  <em>Interactive clip: Disks dashboard &amp; <code>+ Add Cloud Disk</code> provider modal (Google Drive, TeraBox, VPS SSH/SFTP, Proton Drive, MEGA, S3 / Metal).</em>
</p>

<p align="center">
  <img src="../assets/screenshots/01_disks_dashboard.png" alt="Disks Dashboard" width="900" />
</p>

### Key Interface Elements:
- **Header Status Banner**: Displays overall mount status across all accounts (e.g., `All 3 drives connected`). Shows interactive badges for each mounted drive letter (`T:`, `I:`, `G:`).
- **Toolbar Actions**:
  - `+ Add Cloud Disk`: Launches the provider connection dialog to connect Google Drive, TeraBox, Linux VPS (SSH/SFTP), or Proton Drive.
  - `⇄ Transfer Files`: Opens the Cloud-to-Cloud & Cloud-to-VPS Transfer dialog to transfer files directly between connected accounts.
  - `⇄ Transfers`: Opens the durable transfer queue and cryptographic history modal.
  - `Refresh`: Manually triggers a health and mount status probe across all virtual disks.
- **Drive Cards**:
  - **Account Details**: Shows provider type (Google Drive, TeraBox, VPS Remote, or Proton Drive), user display name, and registered email or account ID.
  - **Mount Status Pill**: Green dot indicator (`● Mounted (G:)`) confirms active WinFsp filesystem integration.
  - **Mount / Disconnect Button**: Toggle button to mount or safely disconnect virtual drives on demand.
  - **Drive Letter Selector**: Select and assign preferred available Windows drive letters.
  - **Open Explorer Button**: Immediately opens Windows File Explorer at the virtual disk root.
  - **Account Settings & Reordering**: Configure account-specific options or drag cards to reorder.

---

## 2. Native Windows File Explorer Integration

Once mounted, all cloud disks appear directly inside Windows 11 File Explorer under **Devices and drives** just like physical storage volumes.

https://github.com/user-attachments/assets/66dadc20-b672-4ad4-aeb6-737bfd82b200

<p align="center">
  <img src="../assets/previews/04-explorer-mounts-and-live-upload.webp" alt="Windows File Explorer Mounts and Live TeraBox Upload" width="900" />
  <br />
  <em>Interactive clip: Native <code>FUSE-NTFS</code> drive letters (<code>G:</code>, <code>I:</code>, <code>T:</code>, <code>V:</code>) in File Explorer, creating a file inside <code>I:\CloudDrive Demo</code>, and verifying live cloud sync in TeraBox Web.</em>
</p>

<p align="center">
  <img src="../assets/screenshots/06_windows_explorer_mounts.png" alt="Windows Explorer Multi-Account Virtual Drives" width="900" />
</p>

### Native Windows Features:
- **Direct Volume Letter Assignment**: Each account receives its own designated drive letter (e.g., `G:`, `I:`, `T:`).
- **Active Capacity Gauges**: Real-time storage consumption and remaining gigabytes/terabytes display natively in Windows Explorer.
- **Provider Branding**: Official high-resolution cloud icons (Google Drive, TeraBox) display in File Explorer for instant visual recognition.
- **Direct Shell Integration**: Drag-and-drop file copying, standard right-click context menus, and on-demand streaming on file open.

---

## 3. Cloud Transfer Center & History

The **Transfer Center** tracks all file transfers, local SSD staging progress, background uploads, and cryptographic confirmation results.

<p align="center">
  <img src="../assets/screenshots/05_transfer_center.png" alt="Transfer Center & History" width="850" />
</p>

### Core Features:
- **Durable Queue Lifecycle**: Tracks files through staging, streaming, remote confirmation, and eviction.
- **Cryptographic Verification**: Confirms uploads against provider hashes (e.g., MD5 for Google Drive, SHA-1 chunk verification for TeraBox) before marking transfers as complete.
- **Category Filters**: Easily filter records by `All Transfers`, `Active`, `Queued`, `Completed`, and `Failed`.
- **Safe Recovery**: If a transfer is interrupted by a system restart, clear status indicators guide you to safely resume or re-upload files without risk of data corruption.

---

## 4. On-Demand Analytics & Performance Monitor

The **Analytics Dashboard** provides comprehensive hardware resource, network latency, and filesystem health metrics gathered strictly on demand—guaranteeing **zero background CPU polling** when idle.

https://github.com/user-attachments/assets/e3ada226-7363-4cf0-a74c-983a9a668fbc

<p align="center">
  <img src="../assets/previews/06-live-analytics-and-dashboard.webp" alt="On-Demand Live Analytics Dashboard Walkthrough" width="900" />
  <br />
  <em>Interactive clip: Clicking <code>Get Analytics</code> for live throughput, ICMP ping, SSD cache quota, and per-drive health, then returning to Disks.</em>
</p>

<p align="center">
  <img src="../assets/screenshots/03_analytics_dashboard.png" alt="Analytics Dashboard" width="900" />
</p>

### Telemetry Breakdown:
- **Drive Mounts**: Probes each active WinFsp NTFS mount root for real-time filesystem responsiveness (`Healthy (Active)` vs `Degraded`).
- **Active Transfers**: Real-time count of streaming and queued operations.
- **SSD Local Cache Quota**: Measures current cache utilization against configured maximum limits (e.g., `0 GB / 10 GB`) and available host drive storage.
- **Network Latency & Bandwidth Probes**: Measures live ICMP round-trip ping to public gateways and reports active streaming throughput.
- **Resource Footprint**: Displays current process RAM usage, working set size, and background worker state.

---

## 5. Options & Appearance Settings

The **Options** screen allows customization of visual themes, SSD staging folder locations, cache eviction rules, and Windows operating system integration.

https://github.com/user-attachments/assets/5c5f393e-63c5-4537-a193-34f13d38657f

<p align="center">
  <img src="../assets/previews/03-options-themes-and-logs.webp" alt="Options, Cache Policies, Adaptive Bandwidth, Themes, and Logs" width="900" />
  <br />
  <em>Interactive clip: Cache retention policies, desktop notifications, adaptive bandwidth &amp; Gaming Mode, local redacted logs, and live <strong>Pure Black &harr; Pure White</strong> theme switching.</em>
</p>

<p align="center">
  <img src="../assets/screenshots/02_options_themes.png" alt="Options & Settings" width="900" />
</p>

### Configuration Options:
- **General Integration**:
  - `Run NS Cloud Drive at Windows login`: Registers automatic startup via Windows Run registry key.
  - `Minimize to system tray on close`: Keeps cloud drives mounted in the background when the main window is closed.
  - `Automatically mount cloud drives on startup`: Restores all configured virtual drives upon login.
- **Appearance & Themes**:
  - **Pure White**: High-contrast, clean modern light theme with refined borders and typography.
  - **Pure Black**: Deep OLED dark theme with vibrant color-coded status badges.
- **Cache Management**:
  - **Cache Folder**: Configurable dedicated high-speed SSD location (default: `D:\CloudCache`).
  - **Default Per-Drive Cache Limit**: Set the default VFS write-cache cap; account-specific limits are applied per mounted drive. The cache usage card reports the combined limit for accounts using that folder.
  - **Post-Transfer Cleanup Policy**: New installs remove verified staged uploads. New mounts cache writes only, so normal reads and previews do not accumulate in the local VFS cache. Clean data in an inactive old mount root expires after the selected retention; dirty, unknown, locked, and active data is preserved.
  - **Cache Inspector**: Large scans run in the background and show up to 250 matching files at once. Filter by name, account, or path to narrow the list before reviewing or evicting entries.

---

## 6. Security & Audit Diagnostic Logs

The **Logs** view offers full transparency into application events, provider session validations, and mount operations while guaranteeing absolute privacy.

<p align="center">
  <img src="../assets/screenshots/04_logs_diagnostics.png" alt="Security & Diagnostic Logs" width="900" />
</p>

### Security & Privacy Protections:
- **Real-Time Sanitization**: All OAuth access tokens, refresh tokens, passwords, and session cookies are automatically replaced with `[REDACTED]` before logs are written to disk.
- **Severity & Account Filtering**: Filter events by `Info`, `Warning`, or `Error`, or isolate logs for a specific cloud account.
- **Local Bounded Storage**: Logs are stored strictly on your local machine in `%LOCALAPPDATA%\NSCloudDrive\logs` and automatically rotate at 2 MB to prevent unbounded disk usage.
- **Zero Remote Telemetry**: NS Cloud Drive never transmits log files, personal filenames, or diagnostic traces to external third-party servers.

---

## 7. Cloud Storage & VPS Provider Setup Guides

### 7.1 Linux VPS / Remote Agent Server (SSH & SFTP)
Connect remote Linux VPS instances (e.g. cloud servers running AI agents, remote databases, or computational jobs) to mount them directly as Windows drive letters:
1. Click **+ Add Cloud Disk** and select **VPS / Remote Server (SSH & SFTP)**.
2. Enter your VPS **Server Host / IP** (e.g., `130.210.42.209` or domain) and **SSH Port** (default `22`).
3. Enter your **SSH Username** (e.g., `root` or user account).
4. Choose authentication: **Password** or **SSH Private Key** (browse `.pem`, `id_rsa`, or OpenSSH keys).
5. Specify the **Remote Root Path** (e.g., `/` for root, `/home/user`, or `/workspace`).
6. Click **Test SSH Connection** to verify reachability and disk capacity.
7. Click **Connect & Mount** to assign a drive letter (default `V:`) and mount the remote server natively in Windows File Explorer!

### 7.2 Proton Drive (Zero-Knowledge SRP)
Mount end-to-end encrypted cloud storage without installing heavy desktop clients:
1. Click **+ Add Cloud Disk** and select **Proton Drive**.
2. Enter your Proton account **Username / Email** and **Password**.
3. (Optional) Provide your **Two-Factor Authentication Code (2FA)** if 2FA is active.
4. (Optional) Provide your **Mailbox Password** if your account uses Proton's legacy two-password mode.
5. Click **Connect & Mount** to assign a drive letter (default `P:`) and mount Proton Drive into Windows File Explorer.

### 7.3 MEGA (20 GB Free End-to-End Encrypted)
Mount encrypted MEGA storage as a native Windows drive:
1. Click **+ Add Cloud Disk** and select **MEGA**.
2. Enter your MEGA account **Email Address** and **Password**.
3. Credentials are securely encrypted on disk using Windows DPAPI.
4. Assign an available drive letter (default `M:`) and click **Connect & Mount**.

### 7.4 S3 / Metal Object Storage (AWS, Cloudflare R2, MinIO, Wasabi, Metal)
Mount high-performance object storage buckets as local drives:
1. Click **+ Add Cloud Disk** and select **S3 / Metal Object Storage**.
2. Choose your provider template (AWS, Cloudflare R2, MinIO, Wasabi, or Custom S3 / Metal).
3. Specify the **Endpoint URL** (e.g. `https://<accountid>.r2.cloudflarestorage.com`, leave blank for AWS S3).
4. Enter your **Region** (e.g. `us-east-1`, `auto`).
5. Enter your **Access Key ID** and **Secret Access Key**.
6. (Optional) Enter the specific **Bucket Name** to mount.
7. Assign an available drive letter (default `S:`) and click **Connect & Mount**.

---

## 8. Intelligent Pre-Transfer Deduplication & Delta Classifier

When you select files or folders, NS Cloud Drive records only those selected paths in the durable transfer queue. It checks the destination in a background worker before sending file data, so browsing the mounted drive does not add files to the upload selection.

### 8.1 How Pre-Transfer Deduplication Works
1. **Remote Cloud Inspection**: The queued job checks the live destination folder in the provider before sending file data. This scan runs outside the Windows UI thread. If the provider cannot be checked, the job waits and retries instead of assuming the file is absent.
2. **Format Verification**: Checks whether the file extension/format matches (e.g. `.png` vs `.png`, `.jpg` vs `.jpg`). If the local file has been converted (for example, from PNG to JPG), it is flagged as a format mismatch and queued for transfer.
3. **Exact Size Match**: Verifies exact byte sizes between local and cloud files. If sizes differ, the file is recognized as modified and queued for re-upload.
4. **Skip Exact Destination Matches**: A matching name, destination path, format, and byte size is marked `AlreadyInCloud`; the file payload is not uploaded again. The provider still receives metadata requests for the live destination check.
5. **Durable Restart Recovery**: Explicitly selected jobs and their progress are persisted. After restart, the queue rechecks the provider before sending an unconfirmed file, so a file completed before shutdown is skipped. Old staged cache entries that have no durable selection are held for review and require the user to select the original files again.

### 8.2 The Multi-File Restart Scenario (100-File Interruption Recovery)
Consider a common high-volume workflow:
- You are transferring **100 large files** into your cloud drive.
- After **75 files** have transferred, your PC loses power, network connectivity drops, or you shut down the machine.
- Later, you power on your PC and drag & drop all **100 files** again into your cloud drive or virtual drive folder.

In traditional sync tools, the application blindly re-sends all 100 files from the beginning—wasting hours re-transferring the 85 files that were already safely in the cloud.

With NS Cloud Drive:
1. **Durable Jobs**: The selected file paths and transfer states are persisted before their uploads begin.
2. **Live Destination Check**: On restart, pending jobs recheck each destination file by:
   - **Name**: e.g., `document_042.pdf`
   - **File Location**: destination folder in the cloud
   - **Byte Size & Format**: exact byte-for-byte size and media format
3. **75 Files Skipped**: The 75 previously completed files are classified as `AlreadyInCloud`; no file payload is retransmitted for them.
4. **Only 25 Remaining Files Transferred**: The transfer engine resumes the 25 outstanding jobs. If a previous queue record is unavailable, reselect the original files; the destination check still skips matching remote files.
5. **Modification Protection**: If you modified any of the 85 files (different byte size) or changed their format (e.g. from `.png` to `.jpg`), NS Cloud Drive immediately detects the delta and re-sends the updated file.

### 8.3 Native Drag-and-Drop Ingestion on Drive Cards
You can drag and drop files or complete directory hierarchies directly onto any cloud drive card on the **Disks** view:
- **Visual Highlight**: Dragging files over a drive card highlights its border in bright accent color.
- **Automatic Directory Expansion**: Folders are expanded recursively and checked against the cloud deduplication ledger.
- **Desktop Toast Notification**: Once dropped, a balloon alert notifies you of the exact delta result:
  `Deduplication: 75 file(s) already in cloud (skipped). 25 remaining file(s) queued for transfer.`

### 8.4 Command-Line Deduplication Inspection
You can test and inspect file deduplication before uploading using the CLI tool:
```powershell
.\scripts\Invoke-CloudDeduplication.ps1 -SourcePath "D:\Photos" -ProviderId gdrive -DestinationPath "Backups/Photos" -Detailed
```

---

## 9. Autonomous AI Agent Integration & Sync Pairs

NS Cloud Drive provides a dedicated toolset for developers running autonomous AI agents on remote servers or local machines:

### 9.1 High-Speed Bidirectional Agent Transfers
Transfer large files or complete agent workspaces with optional stream compression:
```powershell
.\scripts\Invoke-AgentTransfer.ps1 -Direction Push -LocalPath "C:\Data\Models" -RemotePath "/home/agent/workspace" -Compress
```

### 9.2 Remote Agent Reverse Webhooks & Toast Alerts
Autonomous AI agents running on a VPS can notify the Windows desktop upon task completion by posting a lightweight JSON payload to the local webhook listener:
```bash
curl -X POST http://<windows-host-ip>:5998/agent-notify \
  -H "Content-Type: application/json" \
  -d '{"eventType":"task_completed","agentName":"Orchestra Coder","message":"Build succeeded and test suite passed.","status":"success"}'
```
This triggers a native Windows desktop toast alert and records the notification in `%LOCALAPPDATA%\NSCloudDrive\logs\agent-notifications.jsonl`.

### 9.3 Automated Sync Pairs & File Watchers
Establish automated continuous synchronization between local folders and remote agent directories:
```powershell
# Add a new sync pair with automatic filesystem watcher
.\scripts\Invoke-SyncPair.ps1 -Action Add -Name "Agent Workspace" -LocalPath "C:\Agent\Workspace" -RemotePath "/home/agent/workspace" -ProviderId vps -Watch

# Run a sync pair on demand
.\scripts\Invoke-SyncPair.ps1 -Action Run -SyncPairId sync_12345
```

---

## 10. Downloading Releases, Community Discussion & Support

### GitHub Releases & SHA-256 Verification Walkthrough

https://github.com/user-attachments/assets/086903cf-0b3d-42cf-8d85-70b5b985ab23

<p align="center">
  <img src="../assets/previews/05-github-release-download.webp" alt="Downloading NS Cloud Drive Release and Checksums from GitHub" width="880" />
  <br />
  <em>Interactive clip: Browsing <a href="https://github.com/naborajs/CloudDrive">github.com/naborajs/CloudDrive</a> and downloading a release archive alongside SHA-256 checksums. (Stable release currently published as <code>v1.0.0</code>; <code>v2.0.0</code> in preparation on <code>main</code>.)</em>
</p>

Have questions about setup, configuration, or want to suggest new features for future releases?
- **Community Discussion Hub**: [https://github.com/naborajs/CloudDrive/discussions/1](https://github.com/naborajs/CloudDrive/discussions/1)
- **Issue Tracker**: [https://github.com/naborajs/CloudDrive/issues](https://github.com/naborajs/CloudDrive/issues)
- **Official Repository**: [https://github.com/naborajs/CloudDrive](https://github.com/naborajs/CloudDrive)
