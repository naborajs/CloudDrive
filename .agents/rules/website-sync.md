---
description: Keep the official NS Cloud Drive website (`website/`) automatically synced whenever releases, themes, logos, mascot renders, or policy docs change.
---

# NS Cloud Drive Website Sync Rule

Whenever you modify any of the following inside this repository, keep the official website (`website/`) in sync during the same task:

1. **Logos & Mascot (`assets/logos/`, `assets/mascot/`):**
   - Loop is the official logo. Read the [Loop skill](../skills/clouddrive-loop/SKILL.md) before creating artwork. Master transparent logo: `assets/logos/clouddrive.png` (`768x768` RGBA) and `assets/logos/clouddrive.ico` (regenerate with `python scripts/Generate-Icon.py`).
   - Mirror matching mobile icons under `mobile/assets/` (`icon.png`, `splash-icon.png`, `android-icon-foreground.png`, `android-icon-background.png`, `android-icon-monochrome.png`, `favicon.png`, `providers/clouddrive.png`).
   - 3D Cloud Otter sprites live under `assets/mascot/*.webp` (never rely only on `website/public/media/` because it is gitignored).

2. **Themes (`src/themes/registry.json`):**
   - Never hardcode divergent palettes in `website/`. Run `node website/scripts/sync-assets.mjs` so `website/src/data/themes.generated.ts` stays 100% synced across Desktop, Mobile, and Web.

3. **Releases, Commits, Contributors & Policies:**
   - The website fetches latest release version/assets, latest commit pill, repository contributors, commit skyline, and legal documents (`PRIVACY.md`, `SECURITY.md`, `TRADEMARK.md`, `LICENSE`) **live from GitHub**.
   - When shipping a major release (`vX.Y.Z`), update `website/src/data/fallbackRelease.ts` only if you want the offline/rate-limit fallback updated too.

4. **Verification Before Pushing:**
   - Run `npm run build` inside `website/` and confirm exit code `0` with zero TypeScript errors.
   - Do not modify or remove unrelated files when working on desktop/mobile tasks.
