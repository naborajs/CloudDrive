# Contributing to NS Cloud Drive

Thank you for your interest in contributing to **NS Cloud Drive**!

This project provides a native virtual filesystem and cloud drive manager for **Google Drive**, **TeraBox**, **Linux VPS (SSH/SFTP)**, **Proton Drive**, **MEGA**, and **S3-compatible** storage across Windows and Linux, developed by **NABORAJ SARKAR**.

---

## Code of Conduct

Please be respectful, constructive, and considerate when submitting issues or pull requests.

---

## Architecture & Engineering Principles

Before making changes, please familiarize yourself with the project's engineering principles:

1. **Strict Mode Enforcement**:
   - All PowerShell modules (`src/`, `tests/`) must run cleanly under `Set-StrictMode -Version Latest`.
   - Accessing undefined properties or taking `.Count` on scalar/null objects is a terminating error. Guard with `@($items).Count` or explicit `if ($items)`.

2. **Character Encoding Rules**:
   - `src/NSCloudDrive.ps1` **MUST NEVER contain raw multi-byte unicode characters**.
   - Always use `[char]0x...` syntax (e.g., `[char]0x2807` for drag grips, `[char]0x25B2` for triangles) to prevent codepage corruption across different Windows locales.

3. **Thread Safety & Dispatcher Rules**:
   - Background threads must never touch WPF UI elements directly. Always route through `$window.Dispatcher.Invoke(...)`.
   - Never pass PowerShell `ScriptBlock` to `[System.Threading.ThreadPool]::QueueUserWorkItem`. Always use compiled C# helper classes via `Add-Type`.

4. **Security & DPAPI Credentials**:
   - Secrets, tokens, and cookies must never be logged or written in plaintext.
   - Credentials must use DPAPI-backed `PSCredential` storage with strict per-user ACLs.

---

## Development Setup

### Prerequisites
- **Windows 10 / 11** (64-bit).
- **WinFsp**: Windows File System Proxy (v2.0 or later).
- **Microsoft .NET Framework 4.8** (pre-installed on Windows 10/11).
- **rclone** (v1.65 or later).

### Running from Source
To launch the desktop application directly from PowerShell:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\src\NSCloudDrive.ps1
```

Or run the convenience launcher:
```cmd
.\NSCloudDrive.cmd
```

---

## Running the Automated Test Suites

NS Cloud Drive includes 56 automated Windows PowerShell 5.1 regression suites run by CI. Run the master runner before submitting a pull request:

```powershell
.\tests\Run-AllTests.ps1
```

Or run targeted suites individually:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-VirtualDriveManager.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-SettingsManager.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-UsageTelemetry.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-BackendCorrectnessAndSync.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-CacheManagement.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-CloudTransferManager.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-OptionsPage.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-SecurityAudit.ps1
```

---

## Building the Executable Launcher

To compile the standalone `NSCloudDrive.exe` binary:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Build-Executable.ps1
```

---

## Licensing & Intellectual Property

NS Cloud Drive is released under the **GNU General Public License v3.0 (GPL-3.0)** (see [LICENSE](LICENSE)). Official names and logos are governed by [TRADEMARK.md](TRADEMARK.md).

By submitting pull requests or contributing to this repository:
1. You agree that all contributions will be licensed under the **GNU General Public License v3.0 (GPL-3.0)**.
2. You confirm that all code you submit is your own original work or is provided under GPL-3.0-compatible terms with appropriate third-party notices.
3. You understand that GPL-3.0 is an OSI-approved copyleft open-source license; distributed derivative works must also be released under GPL-3.0.

---

## Questions, Suggestions & Contact

If you have questions, suggestions, feedback, or want to discuss contributing or proposing features for NS Cloud Drive, please join our community discussion or open an issue in the GitHub repository. You can also contact me directly by email at the address listed in my GitHub profile.

- **Community Discussion Hub**: [Discussions #1](https://github.com/naborajs/CloudDrive/discussions/1)
- **Issue Tracker**: [Open an Issue](https://github.com/naborajs/CloudDrive/issues)
- **Developer**: **NABORAJ SARKAR** ([nishant.ns.business@gmail.com](mailto:nishant.ns.business@gmail.com))
