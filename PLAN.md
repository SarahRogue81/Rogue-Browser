> Copied on 2026-12-09 from the Antigravity CLI (Gemini) teamwork run, where it was `PROJECT.md`:
> `~/.gemini/antigravity-cli/scratch/teamwork/d5a975af-7b0f-4cbc-b9e0-a29afeabcd34/.agents/teamwork/PROJECT.md` on the Google Cloud VM.
> Unchanged below. Its M7 row stops at 2026-12-06; for where things stand now, see [STATE.md](STATE.md).

# Project: Rogue Browser

## Architecture
Rogue Browser is a Chromium-inspired Android-only browser built with Flutter 3.50.1 / Dart 3.14.0 (`package:material_ui/material_ui.dart`) targeting Android 17 (API 37, `minSdk = 37`, `targetSdk = 37`, `compileSdk = 37`, ABIs `arm64-v8a` and `x86_64`, package `io.github.sarahrogue81.rogue_browser`).

### Core Architectural Principles
1. **First-party Kotlin Native Bridges + Pure-Dart Runtime/UI**:
   - All Android platform integrations (System WebView via Hybrid Composition, Desktop UA, Widevine DRM/EME, WebRTC, Fullscreen HTML5 Video, PiP, `MediaSession` + foreground service, Find-in-Page, Print, Cut/Copy/Paste, SAF `ACTION_OPEN_DOCUMENT_TREE` / `ACTION_CREATE_DOCUMENT`, `saveWebArchive` / HTML save, Android Share / Quick Share, `ShortcutManager.requestPinShortcut`, `PwaActivity`, and synchronous `shouldInterceptRequest` DNR evaluation) live in first-party Kotlin under `android/app/src/main/kotlin/io/github/sarahrogue81/rogue_browser/`.
   - Dart dependencies use pure-Dart packages (`archive`, `qr`, `path`, plus existing `material_ui`, `cupertino_icons`) so there are zero third-party native plugin conflicts with AGP 9.3.1 / Gradle 9.5.0 / Kotlin 2.4.20 / SDK 37.
2. **Port-Based Testability (`lib/src/contracts/`)**:
   - All UI (`M4`, `M5`), Extension Runtime (`M3`), and Entry (`M6`) modules depend on abstract Dart ports (`WebViewControllerPort`, `DownloadPlatformPort`, `PlatformIntegrationPort`, `ExtensionServicePort`, `PersistenceStore`) so `flutter test` runs exhaustively on host Linux using mocked/stubbed platform channels and pure-Dart fakes without requiring a live Android device/emulator.
3. **Synchronous Kotlin DNR Cache**:
   - `declarativeNetRequest` rules compiled in Dart are synced into an immutable thread-safe Kotlin cache (`DnrRequestInterceptor`) so `WebViewClient.shouldInterceptRequest` evaluates rules synchronously on WebView background threads without deadlocking Dart platform channels.
4. **Dual Track (Implementation + Opaque-Box E2E Testing)**:
   - Implementation Track (`M1` -> `{M2, M3, M4}` -> `M5` -> `M6` -> `M7 Final Milestone`) builds and unit/widget-tests each module with exclusive file ownership.
   - E2E Testing Track runs in parallel from `ORIGINAL_REQUEST.md` + `PROJECT.md` Feature Inventory, producing opaque-box 4-tier tests under `test/e2e/` driving `RogueBrowserApp` / `RoguePwaApp` and verifying manifest/packaging/workflow artifacts, publishing `TEST_READY.md` in the teamwork state directory when complete.

## Code Layout

```text
Rogue-Browser/
├── .github/workflows/release.yml                 [M1] (sole workflow file)
├── pubspec.yaml                                  [M1]
├── android/
│   ├── app/build.gradle.kts                      [M1]
│   └── app/src/
│       ├── main/AndroidManifest.xml              [M1]
│       ├── main/res/values/strings.xml           [M1]
│       ├── debug/res/values/strings.xml          [M1]
│       └── main/kotlin/io/github/sarahrogue81/rogue_browser/
│           ├── MainActivity.kt                   [M6]
│           ├── PwaActivity.kt                    [M6]
│           ├── RogueBrowserPlugin.kt             [M6]
│           ├── contracts/                        [M1]
│           │   ├── WebRequestHook.kt
│           │   └── PageLifecycleHook.kt
│           ├── webview/                          [M2]
│           │   ├── RogueWebViewFactory.kt
│           │   ├── RogueWebViewController.kt
│           │   ├── RogueWebChromeClient.kt
│           │   └── RogueWebViewClient.kt
│           ├── media/                            [M2]
│           │   ├── MediaSessionCoordinator.kt
│           │   └── MediaPlaybackService.kt
│           ├── downloads/                        [M2]
│           │   └── SafDownloadManager.kt
│           ├── platform/                         [M2]
│           │   └── PlatformBridgeHandler.kt
│           └── extensions/                       [M3]
│               ├── DnrRequestInterceptor.kt
│               ├── ExtensionAssetServer.kt
│               └── ExtensionScriptBridge.kt
├── lib/
│   ├── main.dart                                 [M1 stub -> M6 full wiring]
│   └── src/
│       ├── contracts/                            [M1]
│       │   ├── models.dart
│       │   ├── webview_port.dart
│       │   ├── download_port.dart
│       │   ├── platform_port.dart
│       │   ├── extension_port.dart
│       │   └── app_keys.dart                     # Stable Key/route constants for UI & E2E
│       ├── native/                               [M2]
│       │   ├── method_channel_webview.dart
│       │   ├── method_channel_downloads.dart
│       │   └── method_channel_platform.dart
│       ├── extensions/                           [M3]
│       │   ├── crx3_parser.dart
│       │   ├── mv3_manifest.dart
│       │   ├── dnr_compiler.dart
│       │   ├── chrome_api_js.dart
│       │   ├── extension_service.dart
│       │   └── extension_popup_sheet.dart
│       ├── state/                                [M4]
│       │   ├── persistence_store.dart
│       │   ├── profile_repository.dart
│       │   └── tab_manager.dart
│       ├── routing/                              [M4]
│       │   └── internal_url_router.dart
│       ├── pages/                                [M4]
│       │   ├── internal_page_host.dart
│       │   ├── newtab_page.dart
│       │   ├── settings_page.dart
│       │   ├── extensions_page.dart
│       │   ├── downloads_page.dart
│       │   ├── history_page.dart
│       │   ├── bookmarks_page.dart
│       │   └── apps_page.dart
│       └── ui/                                   [M5]
│           ├── browser/
│           │   ├── browser_shell.dart
│           │   ├── tab_strip.dart
│           │   ├── browser_toolbar.dart
│           │   ├── omnibox.dart
│           │   ├── bookmarks_bar.dart
│           │   ├── browser_menu.dart
│           │   ├── save_share_dialogs.dart
│           │   ├── profile_popover.dart
│           │   ├── find_bar.dart
│           │   └── keyboard_shortcuts.dart
│           └── pwa/
│               ├── pwa_shell.dart
│               ├── pwa_title_bar.dart
│               ├── pwa_extensions_popup.dart
│               └── pwa_menu.dart
└── test/
    ├── fixtures/                                 [M3 / E2E]
    ├── unit/                                     [M1, M2, M3, M4]
    ├── widget/                                   [M4, M5]
    └── e2e/                                      [E2E Testing Track + M7 Tier 5]
```

## Feature Inventory
Every feature from `ORIGINAL_REQUEST.md` (R1–R6 + Acceptance Criteria) is assigned a milestone below (none unassigned):

| # | Feature | Description | Milestone | Source |
|---|---------|-------------|-----------|--------|
| F1.1 | Local Android SDK 37 Toolchain | Install cmdline-tools, `platforms;android-37`, `build-tools;37.0.0`, `platform-tools`, accept licenses, `flutter config --android-sdk`, pass `flutter doctor` | M1 | survey (R1) |
| F1.2 | Gradle SDK & ABI Config | `build.gradle.kts`: `compileSdk = 37`, `minSdk = 37`, `targetSdk = 37`, `abiFilters("arm64-v8a", "x86_64")` | M1 | survey (R1) |
| F1.3 | Release Signing Config | Load `android/key.properties` (with CI env fallback) for `release` signingConfig | M1 | survey (R1) |
| F1.4 | Debug vs Release App ID & Labels | Release `io.github.sarahrogue81.rogue_browser` (`Rogue Browser`); Debug `.debug` suffix (`Rogue Browser (Debug)`) | M1 | survey (R1) |
| F1.5 | Fat APK Output Naming | Output `Rogue-Browser-release.apk` and `Rogue-Browser-debug.apk` | M1 (config), M6 (build), M7 (verify) | survey (R1) |
| F1.6 | AndroidManifest Browser Config | `resizeableActivity="true"`, `supportsPictureInPicture="true"`, full `configChanges`, HTTP/HTTPS intents, permissions | M1 | survey (R1) |
| F1.7 | PwaActivity Manifest Entry | `PwaActivity` manifest attributes (`FLAG_ACTIVITY_NEW_DOCUMENT` / `documentLaunchMode="intoExisting"`, multi-task, resizeable, PiP, `configChanges`) | M1 (manifest), M6 (Kotlin) | survey (R1) |
| F1.8 | GitHub Release Workflow | Sole workflow `.github/workflows/release.yml` uploading raw `Rogue-Browser-release.apk` (not `.zip`) to `latest` release | M1 (create), M7 (validate) | survey (R1) |
| F2.1 | Android 17 WebView PlatformView | Hybrid Composition `WebView` with Desktop Chromium UA by default, multi-tab support, JS/DOM/cookies | M2 | survey (R2) |
| F2.2 | Widevine DRM / EME | Grant `RESOURCE_PROTECTED_MEDIA_ID` on HTTPS origins; media playback without user gesture block | M2 | survey (R2) |
| F2.3 | WebRTC Capture | Bridge `RESOURCE_AUDIO_CAPTURE` & `RESOURCE_VIDEO_CAPTURE` with runtime permission checks | M2 | survey (R2) |
| F2.4 | Fullscreen HTML5 Video | `onShowCustomView` / `onHideCustomView` fullscreen overlay with immersive mode | M2 | survey (R2) |
| F2.5 | Picture-in-Picture (PiP) | `PictureInPictureParams` & `enterPictureInPictureMode` preserving WebView state | M2 | survey (R2) |
| F2.6 | Background Audio & MediaSession | Native `MediaSession` + foreground `MediaPlaybackService` + JS observer bridge | M2 | survey (R2) |
| F2.7 | Find-in-Page | `findAllAsync`, `findNext`, `clearMatches`, `FindListener` progress stream | M2 | survey (R2) |
| F2.8 | Print | `PrintManager.print` via `createPrintDocumentAdapter` | M2 | survey (R2) |
| F2.9 | Cut / Copy / Paste Hooks | Native edit action bridge for browser & PWA `Find and Edit` menus | M2 | survey (R2) |
| F2.10 | SAF Download Directory Picker | `ACTION_OPEN_DOCUMENT_TREE` + persistable URI permissions + `DocumentFile`/`ContentResolver` write | M2 | survey (R2) |
| F2.11 | Ask Before Downloading (SAF) | `ACTION_CREATE_DOCUMENT` invoked when "Ask where to save each file before downloading" is ON (default OFF) | M2 | survey (R2) |
| F2.12 | Download Progress & Completion | Streaming download with progress + completion callback for "Show downloads when they're done" (default ON) | M2 | survey (R2) |
| F2.13 | Save Page As (`.mht` & `.html`) | `saveWebArchive` (`.mht`) and HTML source capture (`.html`) saved via SAF | M2 | survey (R2) |
| F2.14 | Native Share / Quick Share | `Intent.ACTION_SEND` chooser for "Send to your devices" | M2 | survey (R2) |
| F2.15 | Pin Shortcut / PWA Launcher | `ShortcutManager.requestPinShortcut` with custom icon/label launching `PwaActivity` (`NEW_DOCUMENT`) or `MainActivity` | M2 | survey (R2) |
| F3.1 | Chrome Web Store Interception | Intercept "Add to Chrome" on `chromewebstore.google.com` + CWS CRX3 download URL | M3 | survey (R3) |
| F3.2 | CRX3 Parsing & Unpacking | Parse `Cr24` magic, version 3, header length, protobuf header skip, ZIP extraction | M3 | survey (R3) |
| F3.3 | MV3 `manifest.json` & Persistence | Parse MV3 manifest fields and persist unpacked extensions to disk | M3 | survey (R3) |
| F3.4 | Content Script & CSS Injection | Match `matches`/`exclude_matches`, inject CSS & JS at `document_start`/`end`/`idle` | M3 | survey (R3) |
| F3.5 | `chrome.*` JS Bridges | Expose `chrome.storage`, `chrome.runtime`, and `chrome.tabs` to WebView pages & popups | M3 | survey (R3) |
| F3.6 | Toolbar Extension Popups | Render `action.default_popup` serving `chrome-extension://<id>/...` with `chrome.*` bridges | M3 | survey (R3) |
| F3.7 | `declarativeNetRequest` Engine | Parse DNR rulesets and wire synchronous Kotlin `DnrRequestInterceptor` to `shouldInterceptRequest` | M3 | survey (R3) |
| F3.8 | Per-Profile Extension Management | Enable/disable, removal, toolbar pinning, and full-access host permissions per profile | M3 | survey (R3) |
| F4.1 | Top Tab Strip | Favicons, close, `+`, incognito, pin/reorder | M5 | survey (R4) |
| F4.2 | Main Toolbar & Omnibox | Back, Forward, Reload, Omnibox (lock + bookmark star), pinned Extensions + Extensions menu, Downloads bubble, Profile avatar, 3-dots | M5 | survey (R4) |
| F4.3 | Toggleable Bookmarks Bar | Profile bookmarks bar toggleable via UI & shortcut | M5 | survey (R4) |
| F4.4 | Responsive Browser Chrome | Adapts cleanly across fullscreen, split-screen, arbitrary window sizes without overflow | M5 | survey (R4) |
| F4.5 | 3-Dots Menu + Save and Share Submenu | `Save page as . . .` (`.mht`/`.html`), `Install page as app . . .`, `Create shortcut . . .` (name + "Open as window"), `Copy link`, `Send to your devices`, `Create QR Code` (copy/download) | M5 | survey (R4) |
| F4.6 | Multi-Profile Isolation & Popover | Custom name, avatar/color, isolated bookmarks/history/settings/downloads/extensions + Chromium-style popover | M4 (state), M5 (popover) | survey (R4) |
| F4.7 | Search & Material You Theme | Google Search default; Light/Dark/System Material You theme | M4 | survey (R4) |
| F4.8 | Desktop Keyboard Shortcuts | `Ctrl+T`, `Ctrl+W`, `Ctrl+L`, `Ctrl+F`, `Ctrl+Shift+T`, `F11`, etc. | M5 | survey (R4) |
| F5.1 | Standalone PWA Window (`PwaActivity`) | Chromium-style PWA title bar, 3-dots (`App info`, `Copy URL`, `Open in Rogue Browser`, `Uninstall . . .`, `Print`, `Find and Edit` -> `Find`/`Cut`/`Copy`/`Paste`), Extensions button (Full access + "Manage extensions") | M5 (UI), M6 (Activity) | survey (R5) |
| F5.2 | `rb://settings` Sub-Pages | `/downloads` (SAF Location + Change, Ask before downloading OFF, Show downloads when done ON), `/appearance`, `/search`, `/privacy`, `/about` | M4 | survey (R5) |
| F5.3 | Internal `rb://` Pages | `rb://newtab`, `rb://extensions`, `rb://downloads`, `rb://history`, `rb://bookmarks`, `rb://apps` | M4 | survey (R5) |
| F5.4 | `chrome://` -> `rb://` Redirect | Automatic redirect preserving subpaths and queries | M4 | survey (R5) |
| F6.1 | Full Application Wiring | Wire `main.dart`, `MainActivity.kt`, `PwaActivity.kt`, `RogueBrowserPlugin.kt` across all modules | M6 | survey (R6) |
| F6.2 | Automated `flutter analyze` & `flutter test` | Zero analyzer errors; comprehensive unit, widget, and E2E tests passing | M6, M7 | survey (R6) |
| F6.3 | Dual Fat APK & Release Verification | Build & verify both APKs (`arm64-v8a`+`x86_64`, `minSdk=37`/`targetSdk=37`, distinct IDs/labels, signing, workflow) | M6, M7 | survey (R6) |

## Milestones

| # | Name | Scope | Dependencies | Status |
|---|------|-------|-------------|--------|
| M1 | Platform, SDK 37, Gradle/Manifest/CI & Contracts | SDK 37 local install + `flutter doctor`; `pubspec.yaml` + `flutter pub get`; `build.gradle.kts`; `AndroidManifest.xml`; `.github/workflows/release.yml`; `lib/src/contracts/` + Kotlin `contracts/`; `lib/main.dart` stub entrypoints | none | DONE (`sub_orch_m1`; SDK 37.0.0 + JDK 21, `Rogue-Browser-{debug,release}.apk` verified, 35/35 tests, `flutter analyze` 0 issues) |
| M2 | Native WebView, Media, SAF & OS Bridges | Kotlin WebView PlatformView, Desktop UA, Widevine/WebRTC/PiP/Fullscreen/MediaSession, Find/Print/Edit, SAF downloads & `.mht`/`.html` save, Share, `ShortcutManager`, plus Dart channel wrappers + mocked unit tests | M1 | DONE (`sub_orch_m2_r2`; Kotlin Debug/Release compile OK, 14/14 native tests, Reviewer APPROVE, Challenger CONFIRMED, Auditor CLEAN) |
| M3 | Chrome Web Store & MV3 Extension Runtime | CWS interception, CRX3 parser/unpacker, MV3 manifest parser, content script/CSS injector, `chrome.storage`/`runtime`/`tabs` bridges, popup WebView, DNR compiler + Kotlin `DnrRequestInterceptor` + `ExtensionAssetServer`, per-profile permissions/pinning, plus CRX3/MV3 tests | M1 | DONE (`sub_orch_m3_r5`; Kotlin Debug/Release OK, `flutter analyze` 0 issues, 49/49 M3 + 143/143 non-E2E tests, JVM parity/bytecode probes PASS, Reviewer APPROVE, Challenger CONFIRMED, Auditor CLEAN) |
| M4 | Multi-Profile State, Routing & `rb://` Pages | `PersistenceStore`, `ProfileRepository`, `TabManager`, `InternalUrlRouter` (`chrome://`->`rb://`), all `rb://` pages (`newtab`, `settings/*`, `extensions`, `downloads`, `history`, `bookmarks`, `apps`), plus unit/widget tests | M1 | DONE (`sub_orch_m4_r6`; Iter 6 Gate PASS: `flutter analyze` 0 issues, 73/73 M4 + 171/171 non-E2E tests, 17/17 empirical probes PASS, Reviewer APPROVE, Challenger CONFIRMED, Auditor CLEAN) |
| M5 | Main Browser Chrome, Menus & PWA Window UI | `BrowserShell`, `TabStrip`, `BrowserToolbar`, `Omnibox`, `BookmarksBar`, 3-dots + "Save and share" hover submenu + QR modal + Shortcut dialog, `ProfilePopover`, `FindBar`, keyboard shortcuts, `PwaShell` + `PwaTitleBar` + `PwaExtensionsPopup` + `PwaMenu`, plus widget tests | M1, M3, M4 | DONE (`sub_orch_m5_r2`; Iter 4 Gate PASS: `flutter analyze` 0 issues, 32/32 M5 UI + 203/203 non-E2E tests, 30/30 adversarial probes PASS, Reviewer APPROVE, Challenger CONFIRMED, Auditor CLEAN) |
| M6 | Full App Integration & APK Packaging | Wire `lib/main.dart`, `MainActivity.kt`, `PwaActivity.kt`, `RogueBrowserPlugin.kt`; pass `flutter analyze` & unit/widget tests; build `Rogue-Browser-debug.apk` & `Rogue-Browser-release.apk` and verify packaging/signing | M2, M3, M4, M5 | DONE (`sub_orch_m6_r2`; Iter 1 Gate PASS: `flutter analyze` 0 issues, 214/214 non-E2E tests, Kotlin Debug/Release OK, Dual Fat APKs built & verified, Reviewer APPROVE, Challenger CONFIRMED, Auditor CLEAN) |
| M7 | Final Milestone (E2E Tiers 1–4 + Tier 5 Hardening + Release Verification) | Poll for `TEST_READY.md`; Phase 1: run & fix E2E Tiers 1–4 sequentially; Phase 2: Tier 5 adversarial coverage hardening; final verification of `flutter doctor`, `flutter analyze`, `flutter test`, dual fat APKs, signing, and `.github/workflows/release.yml` | M6, E2E | IN PROGRESS (resumed 2026-12-05 in Claude Code, single session, no agent teams). Phase 1 DONE: E2E Tiers 1–4 fixed (54 failing → 0); `flutter analyze` 0 issues; `flutter test` 355/355. Release verification DONE: both fat APKs rebuilt, `ROGUE_VERIFY_APKS=true flutter test test/e2e` 138/138 (minSdk/targetSdk 37, arm64-v8a+x86_64, distinct IDs/labels, release V2-signed, sole `release.yml`). Phase 2 (Tier 5) first pass DONE on branch `m7-hardening` (commits 7bb3abd, acca82a + Chrome content-script API limits): extension API calls bound to calling page (native `pageUrl`), content scripts withheld without full access, Kotlin matcher off android.net.Uri; Kotlin JVM tests 10/10 + shared match-pattern parity fixture; `flutter test` 396/396; APK gate 138/138. Chrome content-script API limits and Referer-less extension-page navigation fix also DONE (ExtensionNavigationGuard; Kotlin JVM tests 18/18). DnrRequestInterceptor JVM tests DONE (18 tests + shared urlFilter fixture with Dart; DNR redirects now refuse javascript:/data:/file:/intent: targets and get no special access to other extensions; Kotlin JVM 36/36; `flutter test` 434/434 with APK gate). Content-script isolation narrowed (no isolated worlds in Android WebView): document-start bootstrap (androidx.webkit DOCUMENT_START_SCRIPT + WEB_MESSAGE_LISTENER, content scripts off if unsupported) with private built-ins, prototype-less hardened chrome API, per-document tokens (ExtensionCallerRegistry) checked natively with top-frame + origin checks, extension-page tokens embedded in served HTML only for document loads, answers/messages delivered via token-gated non-configurable globals, window.chrome no longer set, Dart chrome factory removed (native-only), CWS install requests only from real CWS pages; verified with GraalJS hostile-page tests + mutation checks; Kotlin JVM 58/58, `flutter test` 431/431 with rebuilt APKs. Residual: data the content script itself passes through page-patched built-ins/DOM; scripts reading globalThis.chrome (e.g. webextension-polyfill) don't find the API; not yet exercised on a device. Open: known DNR gaps vs Chrome: domainType compares by domain suffix not site (eTLD+1), allowAllRequests acts like allow (does not cover the frame's subresources), main-frame redirect loops are not capped, cross-origin redirects of subresources are proxied natively with `Access-Control-Allow-Origin: *`. |
| E2E | E2E Testing Track | Requirement-driven opaque-box 4-tier E2E test suite under `test/e2e/` + `TEST_INFRA.md` + `TEST_READY.md` in teamwork state dir | M1 | DONE (`sub_orch_e2e_r6`; 138/138 tests `60/60/12/6` + 19/19 fixtures + 46/46 features, `flutter analyze` 0 issues, 0 forbidden imports, `11/11` A1/APK checks pass with `aapt2`+`apksigner`, `TEST_READY.md` published) |

## Interface Contracts

### 1. App Entrypoints & E2E Keys (`lib/main.dart`, `lib/src/contracts/app_keys.dart`)
- `RogueBrowserApp({Key? key, WebViewFactory? webViewFactory, DownloadPlatformPort? downloadPort, PlatformIntegrationPort? platformPort, ExtensionServicePort? extensionService, PersistenceStore? persistenceStore})`
- `RoguePwaApp({Key? key, required String appId, required String initialUrl, required String title, required String profileId, WebViewFactory? webViewFactory, DownloadPlatformPort? downloadPort, PlatformIntegrationPort? platformPort, ExtensionServicePort? extensionService, PersistenceStore? persistenceStore})`
- `@pragma('vm:entry-point') void pwaMain(List<String> args)`
- Stable `Key`s in `AppKeys` (`omniboxField`, `newTabButton`, `incognitoButton`, `tabStrip`, `bookmarksBar`, `browserMenuButton`, `saveAndShareMenuItem`, `extensionsMenuButton`, `downloadsButton`, `profileAvatarButton`, `findBarField`, `pwaMenuButton`, `pwaExtensionsButton`, etc.) so opaque-box E2E tests interact cleanly without importing internal UI files.

### 2. PlatformView & Channels
- **PlatformView**: `rogue_browser/webview` (`tabId`, `profileId`, `incognito`, `initialUrl`, `userAgent`)
- **Per-View Channel**: `rogue_browser/webview/<viewId>` (`MethodChannel`) + `rogue_browser/webview/<viewId>/events` (`EventChannel`)
  - Methods: `loadUrl`, `reload`, `stopLoading`, `goBack`, `goForward`, `evaluateJavascript`, `setUserAgent`, `setProfileContext`, `findAllAsync`, `findNext`, `clearMatches`, `printPage`, `execEditCommand`, `saveWebArchive`, `captureHtml`, `enterPip`, `respondExtensionMessage`
  - Events: `onPageStarted`, `onPageFinished`, `onProgressChanged`, `onTitleChanged`, `onFaviconChanged`, `onFindResult`, `onDownloadRequested`, `onCwsInstallRequested`, `onExtensionApiCall`, `onFullscreenChanged`, `onMediaStateChanged`
- **Downloads Channel**: `rogue_browser/downloads` (`MethodChannel`) + `rogue_browser/downloads/events` (`EventChannel`)
  - Methods: `pickDownloadTreeUri`, `getPersistedTreeUri`, `pickSaveFileUri`, `startDownload`, `cancelDownload`, `saveLocalFileToSaf`, `saveBytesToSaf`, `openUri`
  - Events: `onProgress`, `onCompleted`, `onFailed`
- **Platform Channel**: `rogue_browser/platform` (`MethodChannel`)
  - Methods: `getAppDirectories`, `shareUrl`, `pinShortcut`, `launchPwaWindow`, `openInMainBrowser`, `getInitialLaunchParams`, `setFullscreen`
- **Extensions Sync Channel**: `rogue_browser/extensions` (`MethodChannel`)
  - Methods: `syncProfileExtensions`, `registerExtensionAssets`, `unregisterExtension`

### 3. Kotlin Decoupling Hooks (`android/.../contracts/`)
- `WebRequestHook`: `fun intercept(webView: WebView, request: WebResourceRequest, profileId: String): WebResourceResponse?`
- `PageLifecycleHook`: `fun onPageStarted(webView: WebView, url: String, profileId: String)` and `fun onPageFinished(webView: WebView, url: String, profileId: String)`

### 4. Dart Service Ports (`lib/src/contracts/`)
- `WebViewControllerPort` / `WebViewFactory`
- `DownloadPlatformPort`
- `PlatformIntegrationPort`
- `ExtensionServicePort`
- `PersistenceStore`
