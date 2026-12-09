> Copied on 2026-12-09 from the same Antigravity CLI teamwork folder as [PLAN.md](PLAN.md): your requirements (R1–R6), acceptance criteria, and pause/resume follow-ups. Unchanged below.

# Original User Request
## Initial Request — 2026-11-30T18:24:46Z
Build Rogue Browser as a production release for end users (distributed via GitHub Releases) in `/home/sarah_rogue16/Rogue-Browser` (Flutter 3.50.1 / Dart 3.14.0, Android-only project, `io.github.sarahrogue81.rogue_browser`, `android/key.properties` already present) according to the agreed specification and milestone plan.

Working directory: /home/sarah_rogue16/Rogue-Browser
Integrity mode: development

## Requirements

### R1. Platform, Android SDK 37 & Release Setup (Wave 1)
- Install Android command-line tools locally, install `platforms;android-37`, `build-tools;37.0.0`, and `platform-tools`, accept licenses, run `flutter config --android-sdk`, and verify `flutter doctor`.
- Update `android/app/build.gradle.kts` for `minSdk = 37`, `targetSdk = 37`, `compileSdk = 37` (future SDK 38 keeps `minSdk = 37`), `abiFilters("arm64-v8a", "x86_64")`, release signing from `android/key.properties`, `.debug` `applicationIdSuffix` (`Rogue Browser (Debug)` label) for side-by-side installs, and output APK naming for `Rogue-Browser-release.apk` and `Rogue-Browser-debug.apk`.
- Configure `AndroidManifest.xml` with `resizeableActivity="true"`, `supportsPictureInPicture="true"`, full `configChanges` for seamless full-screen, split-screen, and custom window resizing, HTTP/HTTPS browser intents, and `PwaActivity` (`FLAG_ACTIVITY_NEW_DOCUMENT` / multi-task).
- Add the ONLY GitHub Actions workflow (`.github/workflows/release.yml`) to upload the raw `Rogue-Browser-release.apk` directly as an `.apk` asset (NOT a `.zip`) to the `latest` release (`/releases/download/latest/Rogue-Browser-release.apk`).

### R2. WebView Engine, Media & Native Bridges (Wave 1)
- Build the Android 17 System WebView platform view/bridge with a Desktop Chromium User-Agent by default so all websites (social media, Chrome Web Store, streaming video/audio with Widevine DRM/EME, WebRTC, fullscreen HTML5 video, PiP, background audio/MediaSession) work out of the box, plus native Find-in-Page, Print (`PrintManager`), and Cut/Copy/Paste hooks.
- Implement Android Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE` + persistable URI permissions) so downloads save to any location the Files app can save to; support `ACTION_CREATE_DOCUMENT` when "Ask where to save each file before downloading" is ON (default OFF), completion callbacks for "Show downloads when they're done" (default ON), and "Save page as . . ." (`.mht` via `saveWebArchive` and `.html`).
- Implement native Android Share / Quick Share bridge ("Send to your devices") and `ShortcutManager.requestPinShortcut` bridge for pinned PWA and tab shortcuts.

### R3. Chrome Web Store Extension Runtime (Wave 1)
- Intercept "Add to Chrome" on `chromewebstore.google.com` to download, parse/unpack `.crx` packages, read `manifest.json`, and persist installed extensions.
- Inject matching content scripts & CSS into WebView pages, expose `chrome.storage`, `chrome.runtime`, and `chrome.tabs` bridges, render toolbar extension popups, and wire `shouldInterceptRequest` for `declarativeNetRequest` rulesets.
- Manage per-profile enable/disable, removal, toolbar pinning, and full-access host permissions (consumed by both the main toolbar and PWA extensions popup).

### R4. Main Browser Chrome, Menus & Profiles (Wave 2)
- Build the top tab strip (favicons, close, `+`, incognito, pin/reorder), toolbar (Back, Forward, Reload, Omnibox with site-info lock & bookmark star, pinned Extensions + Extensions menu button, Downloads indicator/bubble, Profile avatar, far-right 3-vertical-dots button), and toggleable Bookmarks bar — responsive across full screen, split-screen, and arbitrary window sizes.
- Implement the Chromium 3-dots menu with the "Save and share" hover submenu: `Save page as . . .` (Single File `.mht` / HTML Only `.html`), `Install page as app . . .`, `Create shortcut . . .` (editable name dialog + "Open as window" checkbox), `Copy link`, `Send to your devices` (Android Share / Quick Share), and `Create QR Code` (QR modal with copy/download).
- Implement local multi-profile support (custom name, avatar/color, isolated bookmarks/history/settings) with a Chromium-style profile popover, Google Search default, Light/Dark Material You theme, and desktop keyboard shortcuts (`Ctrl+T`, `Ctrl+W`, `Ctrl+L`, `Ctrl+F`, `Ctrl+Shift+T`, `F11`, etc.).

### R5. Standalone PWA Windows & Internal `rb://` Pages (Wave 2)
- Build the Chromium-style PWA title bar (`PwaActivity`) with a far-right 3-vertical-dots menu (`App info`, `Copy URL`, `Open in Rogue Browser`, `Uninstall . . .`, `Print`, and `Find and Edit` with `Find`, `Cut`, `Copy`, `Paste`), and to the left of the 3-dots, an Extensions icon button showing Full access extensions and a "Manage extensions" button at the bottom.
- Build `rb://settings` (`/downloads`, `/appearance`, `/search`, `/privacy`, `/about`). In `rb://settings/downloads`, display Location with a Change button (SAF Files picker), "Ask where to save each file before downloading" (default OFF), and "Show downloads when they're done" (default ON).
- Build `rb://newtab`, `rb://extensions`, `rb://downloads`, `rb://history`, `rb://bookmarks`, and `rb://apps`, with `chrome://` URLs automatically redirecting to `rb://`.

### R6. Integration, Testing & Dual Fat APK Packaging (Wave 3)
- Wire all modules together, add automated unit/widget tests (`rb://`/`chrome://` routing, CRX3 unpacking and MV3 runtime bridges using synthetic/sample extension fixtures and mocked/stubbed platform channels, profiles, responsive chrome, and download/settings defaults), and pass `flutter analyze` and `flutter test`. Live Android device/emulator testing is not required.
- Build both `Rogue-Browser-debug.apk` and `Rogue-Browser-release.apk`, verify both contain `arm64-v8a` + `x86_64`, verify `minSdk=37`/`targetSdk=37`, verify release signing against `android/key.properties`, and validate `.github/workflows/release.yml`.

## Acceptance Criteria

### Tooling, Analysis & Automated Tests
- [ ] `flutter doctor` passes with Android SDK 37 (`platforms;android-37`, `build-tools;37.0.0`, `platform-tools`) configured.
- [ ] `flutter analyze` passes with zero errors.
- [ ] `flutter test` passes with automated unit/widget tests covering `rb://` and `chrome://` redirect routing, CRX3 parsing/unpacking and MV3 runtime/permission bridges (via synthetic/sample extension fixtures and mocked/stubbed platform channels), multi-profile state isolation, responsive browser/PWA chrome & menus, and download setting defaults (`ask before downloading` OFF, `show downloads when they're done` ON).

### Manifest, Packaging & Release Workflow
- [ ] `AndroidManifest.xml` configures `resizeableActivity="true"`, `supportsPictureInPicture="true"`, full `configChanges`, HTTP/HTTPS browser intents, and `PwaActivity` multi-task/`FLAG_ACTIVITY_NEW_DOCUMENT` attributes.
- [ ] Both `Rogue-Browser-debug.apk` and `Rogue-Browser-release.apk` build successfully, contain both `arm64-v8a` and `x86_64` native libraries, declare `minSdk=37` and `targetSdk=37`, and use distinct application IDs (`io.github.sarahrogue81.rogue_browser.debug` with label `Rogue Browser (Debug)` vs. `io.github.sarahrogue81.rogue_browser`).
- [ ] `Rogue-Browser-release.apk` verifies cleanly as signed using the keystore/config in `android/key.properties`.
- [ ] `.github/workflows/release.yml` is the sole file in `.github/workflows/` and is configured to upload `Rogue-Browser-release.apk` directly as a raw `.apk` asset (not `.zip`) to the `latest` release (`/releases/download/latest/Rogue-Browser-release.apk`).

## Follow-up — 2026-12-01T04:35:05Z
User schedule instruction (heads-up): On 2 December 2026 at 00:00 UTC, all agents and team workers must finish the one thing they are currently working on, NOT launch any new tasks/waves/milestones, and pause/stop until the user explicitly says to continue. Please also notify me as soon as all workers have finished their current task and stopped (whether before or right after 00:00 UTC) so I can inform the user. I have also set an exact 00:00 UTC trigger to reinforce this pause at 2026-12-02 00:00 UTC.

## Follow-up — 2026-12-01T06:23:00Z
IMMEDIATE PAUSE INSTRUCTION FROM USER: Cancel the 2026-12-02 00:00 UTC timer/schedule completely. Instead, right now, have all active agents and team workers finish ONLY the single task they are currently working on, do NOT start any new tasks, waves, or milestones (e.g., do not launch M5/M6/M7 or new waves), and stop/pause until the user explicitly says to continue. Please report back as soon as all active agents/workers have finished their current task and stopped so I can notify the user.

## Follow-up — 2026-12-01T06:49:36Z
RESUME & NEW PAUSE SCHEDULE FROM USER:
1. Please revive/resume execution from the paused state (note: a server restart just occurred, so check orchestrator_4 status and revive or restart an orchestrator with full preserved state as needed). Continue completing M3, M4, and E2E-4 gates, then proceed through M5 (Browser/PWA UI), M6 (Integration & Dual Fat APKs), and M7 (Final E2E + Release Verification).
2. New pause deadline: **6 December 2026 at 00:00 UTC** (replaces the cancelled Dec 2 deadline). If the run is still active at or after 2026-12-06 00:00 UTC, every active agent and team worker must finish ONLY the single task it is currently working on, launch NO new tasks/waves/milestones, pause until the user explicitly says to continue, and report back as soon as all workers have stopped. (If the entire project finishes cleanly before Dec 6 00:00 UTC, complete and report as normal.)

## Follow-up — 2026-12-01T06:54:10Z
ADDENDUM TO 2026-12-06 00:00 UTC PAUSE RULE FROM USER:
If 6 December 2026 00:00 UTC passes while agents are waiting for a quota (5-hour) window to reset, DO NOT resume/launch new work when the window opens back up — pause immediately as soon as the window reopens (only allowing any genuinely in-flight single item to finish if already mid-execution, otherwise pause immediately) and report stopped to me. Please record this rule in ORIGINAL_REQUEST.md / BRIEFING.md and propagate to orchestrator_4.

## Follow-up — 2026-12-01T11:07:22Z
UPDATED PAUSE SCHEDULE FROM USER:
1. CANCEL the 6 December 2026 00:00 UTC pause deadline completely.
2. NEW PAUSE DEADLINE: **2 December 2026 at 18:00 UTC**.
3. PAUSE BEHAVIOR AT 2026-12-02 18:00 UTC (or immediately when the quota window reopens if 18:00 UTC passes during a quota wait): **immediately stop spawning subagents, save current progress to `PROJECT.md`, and pause the active task** until the user explicitly says to continue, then report back to me once paused.
4. Please record this in `ORIGINAL_REQUEST.md` / `BRIEFING.md`, propagate it to the active orchestrator, and continue work cleanly now until 2026-12-02 18:00 UTC (or earlier completion).

## Follow-up — 2026-12-01T21:20:08Z
UPDATED PAUSE SCHEDULE FROM USER:
1. CANCEL and remove the 2 December 2026 18:00 UTC cron timer/schedule completely.
2. NEW PAUSE TIME: **in 30 minutes — 2026-12-01 at 21:50 UTC**.
3. PAUSE BEHAVIOR AT 2026-12-01 21:50 UTC (or immediately when a quota window reopens if 21:50 UTC passes during a wait): **immediately stop spawning subagents, save current progress to `PROJECT.md`, and pause the active task** until the user explicitly says to continue, then report back once paused.
4. Please record this, propagate to `orchestrator_4`, and continue M6 work cleanly until 21:50 UTC (or earlier completion).
