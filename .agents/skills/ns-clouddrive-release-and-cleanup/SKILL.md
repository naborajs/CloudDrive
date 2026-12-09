---
name: ns-clouddrive-release-and-cleanup
description: End-to-end NS Cloud Drive workflow for resolving GitHub issues, shipping incremental v2.x->v3.0.0 feature releases (batched logical commits, CI verification, 6-asset packaging, GitHub release publishing, @username tagging), and keeping the local device clean safely.
---

# NS Cloud Drive — Issue Resolution, Incremental Release & Local Cleanup

Use this skill whenever fixing an issue, shipping a new feature/provider release (`v2.x` → `v3.0.0`), or cleaning local build/test artifacts on NS Cloud Drive.

## 1. Versioning & Release Cadence (`v2.x` → `v3.0.0`)
- Publish an updated GitHub Release actively after **each individual feature or meaningful fix**:
  - **Patch (`v2.0.1`, `v2.0.2`, ...)**: Bug fixes, CI fixes, or packaging patches.
  - **Minor (`v2.1.0`, `v2.2.0`, ...)**: Every single new capability or cloud provider added (e.g., adding a new provider = `v2.1.0`).
  - **Major (`v3.0.0`)**: Reserved for the major `v3.0.0` milestone.
- Always update version strings consistently across:
  1. `src/launcher/AssemblyInfo.cs`
  2. `src/launcher/app.manifest`
  3. `src/bridge/TeraBoxWebDavBridge.cs`
  4. `scripts/Build-Executable.ps1`
  5. `scripts/Package-Release.ps1`
  6. `README.md` and `docs/PROJECT_STATE.md`

## 2. How We Solve Issues
1. **Verify Live Reality First**: Inspect the live system/environment (e.g., `[System.IO.DriveInfo]::GetDrives()`, `Shell.Application`, `rclone version`, published GitHub Releases) before assuming a bug is fixed or guessing a cause.
2. **Targeted Minimal Fix**: Edit only the responsible module(s), preserving `Set-StrictMode -Version Latest` and keeping `0` raw non-ASCII bytes in `src/NSCloudDrive.ps1` (use `[char]0x...`).
3. **Test Locally & Under Clean CI Simulation**:
   - Run targeted tests + full `.\tests\Run-AllTests.ps1`.
   - When touching `rclone`, `APPDATA`, `LOCALAPPDATA`, or packaging, also re-run with clean temporary `APPDATA` / `LOCALAPPDATA` and explicit `--config` / stderr handling (`$ErrorActionPreference = 'Continue'` around native `rclone` CLI calls, checking `$LASTEXITCODE`).
4. **Independent Review**: Obtain `APPROVED` from `reviewer` on the final diff before pushing.
5. **Update Docs**: Record root cause, fix, and verification in `docs/engineering/INCIDENTS_AND_FIXES.md` and `.agents/architecture/ISSUE_TRACKER.md`.

## 3. How We Create & Publish Releases
1. **Batch Logical Commits & Push Once**: With user approval, run local tests first (`.\tests\Run-AllTests.ps1` + `python -m unittest tests/test_linux_web_dashboard.py`), group changes into logical commits (or work on a feature/PR branch), and execute **a single `git push`** for the verified batch. **Never** push individual files one-by-one directly to `main`—every push triggers a `windows-latest` CI run.
2. **Wait for CI Green**: Verify `.github/workflows/ci.yml` on `HEAD` reaches `completed: success`. Never publish a release on a failing CI commit.
3. **Build Release Artifacts**:
   ```powershell
   .\scripts\Package-Release.ps1 -Version <Version>
   ```
   Confirm `dist/` emits all 6 assets:
   - `NSCloudDrive-v<Version>-Windows-x64.zip` (+ `.sha256`)
   - `NSCloudDrive-v<Version>-Linux-x64.tar.gz` (+ `.sha256`)
   - `NSCloudDrive.exe` (+ `.sha256`)
4. **Publish on GitHub Releases**:
   - Stage the 6 assets into `<Artifact Directory Path>/browser_sandbox/uploads/` (stay strictly on `https://github.com` during the browser turn so uploads are not wiped).
   - Remove stale draft assets, upload all 6 files, verify SHA-256 digests and release notes (highlighting all capabilities, checksums, and honest verification scope), and publish with `Set as the latest release`.
5. **Notify Issue Reporter**:
   - Post a clear comment on the resolved GitHub issue **tagging `@username`**, explaining the fix and linking `https://github.com/naborajs/CloudDrive/releases/latest`.

## 4. Local Device Cleanup Process
Preview and clean disposable build/test artifacts without touching user data:
```powershell
.\scripts\Invoke-LocalDeviceCleanup.ps1 -DryRun
# After user confirmation:
.\scripts\Invoke-LocalDeviceCleanup.ps1 -Execute -KeepVersion 2.1.0
```
- **Cleaned**: Superseded `dist/` packages/folders, `*.old` binary backups, and `%TEMP%` test/build leftovers (`nscd_suite_*`, `NSCloudDrive-startup-timer-*`, `NSCloudDrive-release-*`, `NSCloudDrive_Bridge_*`, `rclone-v*-ci-check*`, etc.).
- **Never touched**: `%LOCALAPPDATA%\NSCloudDrive\credentials`, `config`, `state`, `tools\rclone`, `tools\cpx`, or `D:\CloudCache` user/VFS cache files.
