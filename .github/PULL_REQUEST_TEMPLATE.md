## Summary

Describe what changed and why.

- **Related Issue:** Closes #

## Type of Change

- [ ] Bug fix
- [ ] New feature / cloud provider
- [ ] Performance / RAM optimization
- [ ] CI / build / packaging
- [ ] Documentation only

## Verification Checklist

- [ ] Targeted tests, `.\tests\Run-AllTests.ps1`, and `python -m unittest tests/test_linux_web_dashboard.py` passed locally (or docs-only)
- [ ] All modified PowerShell scripts run cleanly under `Set-StrictMode -Version Latest`
- [ ] `src/NSCloudDrive.ps1` contains zero raw non-ASCII bytes (uses `[char]0x...` syntax)
- [ ] No tokens, cookies, DPAPI keys, or private paths added to source or logs
- [ ] Changes are batched cleanly (do not push one-file-per-commit directly to `main`)
