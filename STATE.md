# Rogue Browser: project state

As of 2026-12-10. Work moved from the Google Cloud VM to a local machine, with a Dell XPS Googlebook attached over wireless `adb` for on-device checks.

- [PLAN.md](PLAN.md): the plan (architecture, features F1–F6, milestones M1–M7, interface contracts).
- [ORIGINAL_REQUEST.md](ORIGINAL_REQUEST.md): the requirements (R1–R6) and acceptance criteria.
- [CONVO.md](CONVO.md): the full conversation that produced the M7 work.

## Where things stand

- **`main` is at `74c6492`**, which merges PR #10 (window.open tab cleanup; `X-Requested-With` recorded as a WebView limitation). Before it: PR #9 (HTTP sign-in, `<meta>` CSP, HttpEngine), PR #8 (`content-script-globals`: WebView debugging, content scripts with Chrome's globals and module imports, extension-friendly page CSP, `window.open` in new tabs, `storage.onChanged`, form POST), PR #7, PR #5, PR #6.
- **Branch `languagetool-welcome`**: extension files fetched from content scripts and extension pages (LanguageTool's welcome page, Malwarebytes' popup text), and popups sized to their page as Chrome does. Part of a multistep LanguageTool/Malwarebytes fix the user is directing; the numbered list below is paused until the user says to return to it.
- **Milestones:** M1–M6 and the E2E suite are done. M7 phase 1 (E2E tiers 1–4) and release verification are done. M7 phase 2 (Tier 5 hardening) continues: **LanguageTool now works on the device** (underlines and the checker circle in Discord, login, Premium). See [What's open](#whats-open) for the rest.
- **Tests at `f9bcff5`, on the local machine:** `flutter analyze` 0 issues, release APK 45.1 MB and debug APK built, `ROGUE_VERIFY_APKS=true flutter test` 512/512, Android JVM unit tests 110/110 (0 skipped, with `ROGUE_LT_PKG` set; see Commands).

## The release workflow

The merge of PR #5 ran `release.yml` ([run 48334900642](https://github.com/SarahRogue81/Rogue-Browser/actions/runs/48334900642)), which failed at **Set up Android SDK 37**: `android-actions/setup-android@v4` got its `packages` as a multi-line block and passed it to `sdkmanager` as one package name. Nothing was published.

Fixed on branch `ci-release-workflow` (2026-12-09), merged in PR #7:
- No SDK install step: the `ubuntu-latest` image already has `platform-tools`, `platforms;android-37.0` and `build-tools;37.0.0` in `$ANDROID_HOME`, so `setup-android` (and the deprecated `sdkmanager` it runs) is gone. A **Check Android SDK 37** step fails clearly if the image ever drops them. The app pins **NDK r30 (`30.0.16248370`, the stable LTS)** in `android/app/build.gradle.kts` instead of Flutter's default 28.2; the image ships it too, so CI downloads no NDK, and the check step confirms it. `checkout` and `setup-java` are on v7 and v6 (Node 24). The workflow handles no zip files; it only publishes the raw APK.
- It no longer runs on pushes to `main`. It runs on pull requests, on `v*` tags and by hand, and **only a pushed `v*` tag uploads** `Rogue-Browser-release.apk` to the `latest` release. There's no plan to release for a while.
- The keystore step also writes `android/key.properties` from the secrets before the tests, because two packaging tests require that file, and the cleanup step deletes it.

It needs the secrets `ROGUE_KEYSTORE_BASE64`, `ROGUE_STORE_PASSWORD`, `ROGUE_KEY_PASSWORD` and `ROGUE_KEY_ALIAS`, and uses Flutter 3.50.1 (the tests pin that version; the local machine has 3.50.2), Java 21 and SDK 37.

## Setting up the local machine

- **Flutter 3.50.1** (stable, Dart 3.14.0), **JDK 21**, Android **SDK 37** with build-tools 37.0.0, and **NDK 30.0.16248370** (r30 LTS; install with `android sdk install ndk/30.0.16248370`).
- `compileSdk`, `minSdk` and `targetSdk` are all 37: **the app only installs on Android 17 (API 37)**.
- `androidx.webkit` 1.14.0. The content-script isolation needs the WebView features `DOCUMENT_START_SCRIPT` and `WEB_MESSAGE_LISTENER`; without them content scripts are switched off.
- **Release signing:** `android/key.properties` (git-ignored) holds `storePassword`, `keyPassword`, `keyAlias=upload` and `storeFile`. On the VM, `storeFile` is `/home/sarah_rogue16/upload-keystore.jks`. Copy the keystore and `key.properties` to the local machine and fix the path. Without them the release build and the APK-packaging tests fail.
- The JVM unit tests run JavaScript in **GraalJS** (`org.graalvm.polyglot` 24.2.2, test-only), so no device is needed for them.

### Commands

```sh
flutter pub get
flutter analyze
flutter build apk --release && flutter build apk --debug    # -> build/app/outputs/flutter-apk/Rogue-Browser-{release,debug}.apk
ROGUE_VERIFY_APKS=true flutter test                         # all Dart tests, incl. checks on the built APKs
(cd android && ./gradlew :app:testDebugUnitTest)             # Kotlin/JVM tests (GraalJS)
```

`JsModuleTransformTest` also transforms every module of an unpacked LanguageTool when `ROGUE_LT_PKG` points at it (an unpacked CRX); without it that test checks only the built-in samples.

### Remote debugging

- **Wireless `adb` drops now and then**, and the device disappears from `flutter devices`. Reconnect before doing anything on the device.
- **Debug builds turn on WebView debugging** (`6ad8483`). `adb forward tcp:9222 localabstract:webview_devtools_remote_<pid>` exposes every WebView (tabs, extension pages, the hidden background-worker pages) to the Chrome DevTools Protocol at `http://127.0.0.1:9222/json`, or to `chrome://inspect` on the desktop.
- `adb logcat -s RogueExtBackground` shows every console message from extension service workers. The tag is in `ExtensionBackgroundHost.kt`.
- chrome://extensions → **Developer mode** → an extension's red **Errors** button lists its service worker's errors, including a worker that fails to start.
- The device has two displays; screenshots need `adb exec-out screencap -p -d <display id>` (`adb shell dumpsys SurfaceFlinger --display-id` lists them).

## What was done on the VM (2026-12-05 to 2026-12-09)
All of it is merged to `main`. Each commit message explains its change in detail.

| Commit | Change |
|---|---|
| `7bb3abd` | M1–M6 and E2E tiers 1–4 (M7 phase 1) |
| `acca82a`, `fb71a8b`, `d4c1bc5`, `3538f1f`, `fabb540` | Tier 5 hardening: API calls bound to their page; content scripts get only `chrome.storage` and `chrome.runtime`; web pages can't open private extension pages; DNR interceptor JVM tests and safe redirect targets; content-script isolation (document-start bootstrap, per-page tokens, no `window.chrome` for content scripts) |
| `ecfe9dc` | The Chrome Web Store's own "Add to Chrome" button works |
| `1c15712`, `05cf6c5` | Ports in match patterns; `chrome.i18n` and `__MSG_` localization |
| `f7d65cc` | Extension background service workers run, each in a hidden WebView (`ExtensionBackgroundHost`) |
| `dddfe02`, `a9acd5d` | Google sign-in: one consistent Chrome identity (no `X-Requested-With`, real version, matching client hints), and pages see Chrome's JavaScript environment (`window.chrome` with `loadTimes`/`csi`/`app`, none of the app's own globals). **Confirmed on the device: personal Gmail sign-in works.** |
| `12edb40`, `f875b77`, `9faa943` | Chrome's site access ("When you click the extension", "On specific sites", "On all sites"), `permissions.request` prompt, pinning; chrome://extensions laid out as Chromium's; installed bubble, toolbar icon menu, Extensions submenu |
| `fca844f` | The installed bubble fits its text, ends at the extension's icon, and has rounded corners |
| `a044adf`, `8387eba` | Developer mode's **Errors** button and view; a worker that fails to start is reported there |
| `dac4a82`, `6ea7c70` | Extension pages and workers can load their own module scripts. WebView sends `Origin: chrome-extension://` (no ID) for them, which the asset server had treated as another extension (403). **Confirmed on the device: LanguageTool's background now runs, and its welcome tab opens.** |
| `a169114` | Content scripts get `chrome.storage.managed`; storage areas carry Chrome's quota constants; HTML fetched as data is served without the API shim. **Not yet tried on a device.** |

## Local session (2026-12-09 to 2026-12-10)

| Commit | Branch | Change |
|---|---|---|
| `2ddbd7a`, `dd020fb` | `main` (PR #7) | The release workflow (above) |
| `6ad8483` | `content-script-globals` | WebView debugging in debug builds |
| `7c8c38d` | `content-script-globals` | Content scripts run with Chrome's globals: `self`, `window`, `globalThis`, `top`, `parent` and `frames` are a Proxy over `window` whose `chrome` is the extension API, and page functions stay callable even when the page (e.g. Discord's Sentry) wraps them. `import()` of the extension's own modules works: `JsModuleTransform` rewrites a module to a function, and `ContentScriptModuleLoader` serves it with the content script's token. Also fixed: content scripts never ran at all, because the controller's fields were declared after its `init` block. |
| `445fc3d` | `content-script-globals` | Pages with content scripts are loaded by Rogue (`ExtensionPageLoader`), which adds `chrome-extension:` to the page's CSP (`PageCspRelaxer`), as Chrome exempts extensions from page CSP. Without it Discord blocked LanguageTool's styles, fonts and scripts. |
| `f9bcff5` | `content-script-globals` | `window.open` opens a new tab (it replaced the opener, which broke LanguageTool's login); `window.close` closes it. `storage.onChanged` reaches every context of the extension, with old and new values. Storage calls are serialized per area: two concurrent `set`s lost one's keys (LanguageTool's Premium flag). |

**Confirmed on the device:** LanguageTool's checker circle and coloured underlines in Discord; login from its options page; the account shows Premium.

**Rogue's own requests** go through Android's `HttpEngine` (Chromium's network stack, `RogueHttp`): Chrome's TLS, HTTP/2, QUIC and brotli, with WebView's `Accept-Language` and navigation `Priority`. **HTTP sign-in:** Chrome's "Sign in" dialog (`http_auth_dialog.dart`) answers WebView's challenges; what the user enters is kept for the session (`HttpAuthCache`, incognito forgotten with its last tab) so Rogue's own requests answer Basic challenges, and send credentials unasked under a directory where they worked, as Chrome does. `<meta>` policies in the head are relaxed like header ones. **Confirmed on the device** against a local test server: the dialog, sign-in through WebView, then Rogue answering with the credentials (retry, then preemptive); meta and header policies still block a `data:` control while the extension's script and styles load.

**Form POSTs** (on the branch after `f9bcff5`): the top document's bootstrap reports each POST form submission from the browser's `formdata` event (`FormPostBodies`), `FormPostEncoder` encodes it as Chromium does, and the page loader sends it itself so the page's CSP can admit extensions. 307/308 resend the body (Origin turns `null` across origins), and an extension's DNR redirect of a main-frame POST keeps method and body, through a hop page that replaces its own history entry, so Back works as in Chrome. **Confirmed on the device** against httpbin.org: urlencoded, multipart and text/plain bodies are byte-identical to WebView's own submission of the same form, 307/308/303 behave as in Chrome, and one Back returns to the form. The DNR path wasn't tried on the device (no installed extension has redirect rules).

## What's open

Worked through one at a time, in the order the user picks.

1. **Page loading through Rogue** (`ExtensionPageLoader`) covers GET and form POST navigations, `<meta>` CSP, and HTTP sign-in. `'strict-dynamic'` needed nothing: scripts an extension adds with `createElement` are allowed under it, and the relaxing covers the rest (checked on the device). Left:
   - Form POSTs Rogue can't reproduce exactly go to WebView (page CSP stays): a file to upload, a charset other than UTF-8, an image button, a form targeting another window or submitted from a frame.
   - An extension's DNR redirect of a `fetch`/XHR POST still becomes a GET: WebView shows no body for subresources, and capturing them would mean wrapping `fetch` and `XMLHttpRequest` in the page's world. Main-frame POSTs keep method and body.
   - `Accept-Encoding` lacks `zstd`: Android's HttpEngine (Cronet) doesn't offer it and replaces the header.
   - HTTP sign-in: only Basic is answered by Rogue's own requests; Digest, NTLM and Negotiate go through WebView (the page's CSP stays). Chrome's password manager isn't offered in the dialog.
2. ~~**`chrome.action`**~~ (branch `action-api`): every method but `getUserSettings`'s `onUserSettingsChanged` event: title, badge text (100 bytes), badge background and text colors (`[r,g,b,a]` or any CSS color), popup (`''` means none, so a click fires `onClicked`), enable/disable (a disabled button is greyed and does nothing), icon (`imageData` or `path`, drawn to PNG in the calling page, the image nearest 32 px shown) and `openPopup` (the active tab's popup; Chrome's errors). As in Chrome: each value is set for every tab or one tab; a tab's own value wins; a tab's values go when it starts a new page or closes; nothing is kept across restarts. The toolbar draws the badge over the icon's bottom right (unset background: the theme's; unset text color: black or white, whichever contrasts most).
   - DNR action counts: native counts each block, redirect or upgrade per tab and extension (allow rules aren't counted), starts again when the tab starts a new page, and sends the latest counts every 250 ms. With `displayActionCountAsBadgeText`, the count is the badge unless the tab has its own text; `getBadgeText` gives Chrome's placeholder without `declarativeNetRequestFeedback`; `tabUpdate.increment` works.
   - Limits: the badge and icon show on pinned buttons only (not in the extensions menu); `onUserSettingsChanged` never fires; `activeTab` doesn't let `getBadgeText` read the count.
   - Device-checked: Malwarebytes shows its own count badge (grey) on chromeunboxed.com.
3. ~~**`world: "MAIN"` content scripts**~~ (branch `scripting-api`): the manifest's and dynamic scripts' `world` is read; `MAIN` scripts run as the page's own scripts (no `chrome`, no token) and don't let the page act as the extension.
4. ~~**`chrome.alarms`**~~ (branch `alarms-api`): confirmed to fire, no change needed. Device-checked 2026-12-10 with a listener in LanguageTool's background: its 1-minute `UPDATE_ICON` alarm fired at 17:12:34, 17:13:34 and 17:14:34 and its 10-minute alarm once, each 3 to 7 ms after its `scheduledTime`, also while Rogue's window was behind another app.
5. ~~PRs~~: #8, #9 and #10 merged; later work goes in new PRs.
6. ~~Cleanup~~: done (`4d3ebfb`): `_adoptWindowIdByTabId` is cleared on every tab-removal path.
7. **`X-Requested-With`** (known WebView limitation, not fixed on purpose): every request WebView sends itself carries `X-Requested-With: <package>`, which Chrome never sends. Measured on the device: stylesheets, scripts, images, iframes, `fetch` GET and POST, XHR, the service worker script and its requests all carry it; page loads Rogue makes itself don't. `BrowserIdentity` turns it off through `REQUESTED_WITH_HEADER_ALLOW_LIST`, which WebView 158 reports as unsupported; androidx.webkit 1.18 offers nothing else. The only workaround, sending every subresource through Rogue, was decided against: POST bodies aren't visible (they'd still leak), Rogue would have to enforce cookie rules (SameSite, third-party) itself, service workers need separate handling, and WebView's cache would be bypassed. Recheck when a newer WebView arrives: Chromium is removing the header from WebView.

**Malwarebytes Browser Guard** (being worked on, ahead of the list): its popup now works (text, size). Still missing for it, in the order proposed:
   - ~~`chrome.scripting.executeScript`~~ (branch `scripting-api`): files or a function, in the `ISOLATED` world (as the extension's content script, with its `chrome` and token; results and awaited promises come back through the page's channel) or `MAIN`; Chrome's checks and errors; host access needed. Its Access Control card now shows. Limits: top frame only (`allFrames` and other `frameIds` can't reach subframes in WebView); a file's completion value isn't its result in `ISOLATED`; a `MAIN`-world promise isn't awaited.
   - ~~`chrome.scripting.insertCSS`/`removeCSS`~~ (branch `scripting-api`): `css` or files (localized), as a keyed style element in the top frame. `origin: "USER"` (branch `extension-frames`) is a constructed sheet adopted by the document and every shadow root, closed ones included (`UserStyleSheets`), so it reaches into shadow trees as Chrome's user sheets do; it still ranks as page CSS, and the page can read `adoptedStyleSheets`.
   - ~~Extension pages in a web page's frames~~ (branch `extension-frames`): uBlock Origin Lite's "Remove an element" and "Create a custom filter". A framed extension page gets the shim and its own frame ID (`sender.frameId`); its answers can't be pushed into a frame, so it collects them through `__rogueNative.pollExtensionFrame` while calls wait. It may load its own files, which WebView requests naming no one. Every extension page gets `crypto.randomUUID`, which WebView leaves out of its (insecure) extension pages; `crypto.subtle` is still missing there. **Confirmed on the device** on sarah-rogue.me: both tools pair with uBOL's background, show their panels, and an element is removed. A real tap wasn't confirmed (the window was moving); the same click events inside the frame were.
   - ~~`chrome.scripting.registerContentScripts`, `getRegisteredContentScripts`, `updateContentScripts`, `unregisterContentScripts`~~ (branch `scripting-api`): Chrome's checks and errors, all or nothing; kept across restarts unless `persistAcrossSessions: false`; removed on uninstall; run after the manifest's scripts, only where the extension has host access. Device-checked from Malwarebytes' background: a `MAIN` script and a CSS file ran on sarah-rogue.me, and stopped once unregistered.
   - ~~`chrome.webRequest`~~ (branch `webrequest-api`): watching only (Chrome lets no MV3 extension without policy install block; a blocking listener gets Chrome's console error and never fires). Native (`WebRequestObserver`) records tab WebViews' requests only while something listens, in batches every 50 ms; Dart applies each listener's filter (`urls`, `types`, `tabId`, `windowId`), the extension's host access and `extraInfoSpec` headers, and gives tab IDs. Only the background page's listeners get events.
     - Every request: `onBeforeRequest`, `onBeforeSendHeaders`, `onSendHeaders` (real URL, method, headers, type); `onErrorOccurred` for DNR blocks (`net::ERR_BLOCKED_BY_CLIENT`) and WebView's network errors; for HTTP error statuses (400 and up), `onHeadersReceived`, `onResponseStarted`, `onCompleted`.
     - The top document only: `onHeadersReceived`, `onResponseStarted`, `onCompleted` (status 200 unless WebView reported an error status; the real status and headers when Rogue loaded the page itself), `onBeforeRedirect` (no status code), `onAuthRequired` (to inform only).
     - Limits: other requests' successful endings aren't seen; frame IDs always say the top frame; no `requestBody`, `ip` or `documentId`.
     - Device-checked: on sarah-rogue.me, a listener in Malwarebytes' background got the page's events and every subresource's, typed, on tab 1, and its own `onBeforeRequest` handler ran.
   - ~~`chrome.declarativeNetRequest` at runtime~~ (branch `dnr-api`): `updateEnabledRulesets`/`getEnabledRulesets`, `updateStaticRules`/`getDisabledRuleIds`, `updateDynamicRules`/`getDynamicRules`, `updateSessionRules`/`getSessionRules`, `getAvailableStaticRuleCount`, `isRegexSupported`, `setExtensionActionOptions`, and Chrome's constants and enums. Chrome's errors and limits (30,000 guaranteed static rules within a 300,000 global limit, 50 enabled rulesets, 5,000 disabled rules, 30,000 dynamic, 5,000 session, 5,000 unsafe, 1,000 regex). Enabled rulesets and disabled rules are kept across restarts and reset on an extension update; dynamic rules are kept across both; session rules last until Rogue closes.
     - Native gets each ruleset once, as compact JSON bytes, and caches it. A new version replaces the old, and the native side asks again for any ruleset it lacks. Rules are indexed by 5-character pieces of their `urlFilter` (as in Chromium's URL pattern index), so a request checks only the rules that could match it.
     - An extension's calls that change its rulesets (`updateEnabledRulesets`, `updateStaticRules`, `getDisabledRuleIds`) or its dynamic and session rules wait in two queues and run one at a time, as in Chrome (branch `dnr-serialize`). Before, parallel calls could undo each other while rule counts were still being read from disk (Malwarebytes' general switch sends three at once).
     - Limits: matched rules are counted only for the badge (no `getMatchedRules`, no `onRuleMatchedDebug`); `testMatchOutcome` is unsupported; a session rule with `tabIds` never matches, and `excludedTabIds` is ignored; rules from different rulesets compete by priority and action only (Chrome also ranks session over dynamic over static); runtime rules get Chrome's error text for the common mistakes and the compiler's text for the rest.
     - Device-checked: Malwarebytes' startup runs to the end and turns on its malware, ads, EasyList and EasyPrivacy lists (about 98,000 rules). On chromeunboxed.com, the Googlebook banner, the video ad and the Google Cloud banners are gone, also after a cold restart.
   - ~~`chrome.tabs.reload`~~ (branch `tabs-api`): a tab, or the current window's active one; Chrome's "No tab with id" error. `bypassCache: true` (with or without a tab ID) reloads skipping the cache, as Ctrl+Shift+R does (branch `tabs-reload-bypass`). Device-checked from Malwarebytes' background, and the cache skipping from uBlock Origin Lite's: on sarah-rogue.me a plain reload took 8 of 11 files from a cache, `bypassCache: true` took all 11 from the network.
   - ~~`chrome.tabs.getZoomSettings`~~ (branch `tabs-api`): Rogue doesn't zoom pages, so every tab reports Chrome's defaults (`automatic`, `per-origin`, `defaultZoomFactor` 1); Chrome's error for a missing tab.
   - Known, older: an `ISOLATED` content script's global writes (`window.x = ...`) land on the page's `window`; only `chrome` and the other private globals are its own.

Popups differ from Chrome's in two ways: Rogue's title row (name, reload, close) sits above the page, keeping it at least 160 wide; and the page is loaded twice (out of sight to measure, then at its size), because WebView zooms a loaded page whose width changes.

### Other things seen or known

- ~~**A mouse click on Flutter's UI over a page also clicked the page**~~ (branch `popup-click-through`): e.g. closing an extension popup with its ✕ opened the ad beneath. Chromium takes mousedown/up from `ACTION_BUTTON_PRESS`/`RELEASE`, which Android sends straight to the WebView; Flutter's hybrid-composition wrapper only takes touch events. `RogueWebView` now holds each button press until Flutter hands the WebView that pointer's down (it does only when the WebView is on top) and drops it otherwise (`MouseButtonGate`). **Confirmed on the device** with a virtual mouse (`uinput`) on chromeunboxed.com: before, the page got the click and opened Best Buy; after, three runs closed the popup with no page event, and clicking the page itself still works. Still reaching the page under Flutter's UI: mouse hover and wheel scrolling.

- **Extensions' context-menu items on the page** (chrome.contextMenus): they appear in Android's floating text menu (a touch long-press on text, or in a text field), in its ⋮ overflow with the extension's own icon (its manifest's, as Chrome shows; the floating toolbar draws icons only for the `textAssist` group, so the items go there), and a click fires contextMenus.onClicked as Chrome's does (LanguageTool's "Check text in Editor" works). Differences from Chrome:
  - **A mouse right-click shows WebView's own dropdown, without them.** WebView lets an app add to that menu only through `android.webkit.SelectionActionMenuClient`, which isn't in the public API 37 SDK; use it once it is. Otherwise Rogue would need a context menu of its own.
  - Rogue answers a 301/302/303 it loads itself with a page that moves on at once (WebView can't take a redirect from shouldInterceptRequest); no content script runs in that page (`RedirectStandIns`), as Chrome makes no document for a redirect. Before this, LanguageTool's script on its sign-in redirect took the editor's text, so the editor opened empty.
  - A tab hidden while its page has focus (as when "Check text in Editor" opens the editor in a new tab) keeps its selection and gets its focus back when shown, as in Chrome, so the checked text can be pasted over (`RogueWebView`, `SelectionSnapshot`). WebView clears the selection whenever it loses focus, so Rogue saves it first. Clicking the address bar or other browser UI in the same tab still clears it, where Chrome keeps it.
  - Only selection, editable, page and all contexts (no link, image, video, audio or frame), top frame only; no submenus (an item's matching children take its place); no menu in an extension's popup or in incognito.
- **On startup** (Settings → On startup, or `chrome://settings/onStartup`), per profile as in Chrome: open the new tab page (the default), continue where you left off (the profile's tabs, never incognito ones, are kept under `profiles/<id>/session` only while this is chosen), or open a specific page or set of pages (Add a new page, Use current pages, Edit, Remove). A link that starts Rogue opens beside a continued session and instead of the specific pages, as in Chrome. A profile opened later in a run gets its own choice the first time it opens.
- **A link that once opened Rogue no longer opens again by itself.** Android starts the window again with the intent that first opened it: from Recents, after the activity is rebuilt, and on Googlebook OS when the desktop puts its windows back (after an update, a restart or the app being stopped; System UI sends the window's first `VIEW` intent again, fresh). Those starts are now a plain launch (`LaunchIntents`), as Chrome does with `IntentHandler.rewriteFromHistoryIntent`. This was why chromeunboxed.com kept opening at startup.
- **App icon:** the new tab page's globe in a circle (Material "public", the page's `primaryContainer` #6B372F and `onPrimaryContainer` #F9DBD6 as on the Googlebook in dark mode), as an adaptive icon with a monochrome layer; Settings shows the same icon (`RogueLogo`) by its title. Googlebook OS caches app icons: a debug build (always version 1) may keep showing the old one in the title bar and taskbar until the app is stopped and opened again.
- **Right-click menu** (`PageContextMenu`, `page_context_menu.dart`): a mouse right-click on selected text, in text the user can edit, or on the page itself shows Rogue's own menu, laid out as Chrome's. Links, pictures, video, audio and canvases, which have menus of their own in Chrome, still get WebView's dropdown.
  - In editable text: Undo, Redo, Cut, Copy, Paste, Paste as plain text, Select all (each sent as its key chord, so the page's editor handles it as typed), then Search <engine> for "…" and Share… (Android's share sheet, the user's choice) when text is selected.
  - On selected text: Copy; Copy link to highlight (a text fragment, as Blink builds one); Search <engine> for "…" (the engine from Settings, the text cut to 50 characters); Print…; Open in reading mode; Translate selection to <device language>; the extensions' items with their icons; Inspect (a stub).
  - On the page itself: Back, Forward (greyed when there's nowhere to go), Reload; Save as… (Ctrl+S, Rogue's save dialog); Print…; Cast… (Android's Cast settings, which casts the screen; Chrome casts just the tab); Search this tab with image search (a JPEG of what the tab shows, at most 1600 px wide, uploaded to Google Lens from a `data:` page; only when the engine is Google's, as Chrome shows it only for an engine with image search); Open in reading mode; Create QR code for this page; Translate to <device language> (Google's page translation in the same tab, where Chrome translates in place); the extensions' `page` and `all` items with their icons (Malwarebytes' "Remove ads"); View page source (Ctrl+U); Inspect (a stub).
  - View page source: WebView can't open `view-source:` URLs, so Rogue requests the page again with the tab's cookies and user agent (as Chrome's view-source re-requests it; a page that came from a form post gets a plain GET) and shows it in a new tab with line numbers and coloured markup, as a `data:` page with no scripts. Pages over 8 MB are cut.
  - The QR code dialog ("Scan QR Code", also in ⋮ → Save and share) is Chrome's: round dots, rounded corner markers, Rogue's globe in the middle where Chrome has its dinosaur, the text editable (up to 2,000 characters), Copy puts the picture on the clipboard (`ClipboardImageProvider`, a content provider for that one file), and Download saves `qrcode_<host>.png`.
  - WebView's own dropdown can't be added to, so a document-start script cancels the `contextmenu` event when the page hasn't, and asks native for the menu. It only counts right after a real right-button press. A page's own menu wins, as in Chrome. Touch keeps Android's floating menu. WebView's own dropdown for editable text greyed out Web search and Share (Rogue declares no `<queries>`, so Android hides other apps from it), searched with the Google app instead of the chosen engine, and could not show extensions' items.
  - The menu takes focus, and WebView clears the selection as it loses focus, so the selection is saved as the menu opens and put back (with the focus) before the chosen item runs.
  - Print (the menu and Ctrl+P) prints only the selection when there is one (`PrintSelection`, a page of its own in a hidden WebView), otherwise the page. This is the user's choice; Chrome prints the page and offers "Selection only" in its preview.
  - Reading mode is just the page's `<article>` in a new tab (a `data:` page with no scripts), greyed out without one. Translate opens Google Translate, as Rogue has no translator.
- **Browser shortcuts work while a page has the keyboard** (`BrowserShortcuts`). Android sends a focused WebView every key, so Rogue's own (Flutter) shortcuts never saw them. As in Chrome, Ctrl+T, Ctrl+W, Ctrl+Shift+T and Ctrl+Shift+N are reserved (the browser takes them before the page); Ctrl+L, Ctrl+F, Ctrl+R/F5, Ctrl+Shift+R/Shift+F5/Ctrl+F5 (reload skipping the cache for that load: LOAD_NO_CACHE for the disk cache, and clearCache(false) for Blink's memory cache, which no cache mode reaches; checked with DevTools on sarah-rogue.me: every file from the network, none revalidated), F11, Ctrl+Shift+B, Ctrl+P, Ctrl+S, Ctrl+U and Alt+Shift+R go to the page first and run only if the page doesn't take the key (WebViewClient.onUnhandledKeyEvent). Alt+Left and Alt+Right go back and forward (page first; on the Googlebook the system already turns them into Back and Forward before the page sees the key press). Alt+Up and Alt+Down do nothing, as on Chrome for a laptop: Blink on Android scrolls a page for them, so `AltArrowKeys` cancels that default after the page's own listeners (the page still gets its keydown). Ctrl+L and Ctrl+F hand the keyboard to Flutter's view. Esc stays the page's. A DevTools-driven navigation (no user gesture) makes a history entry Back skips, so test back/forward after a real tap.
- **The Chrome Web Store shows "Switch to Chrome to install extensions and themes"** on extension pages, though "Add to Chrome" works. Left alone on purpose (decided 2026-12-10). The detail page shows it (banner state 17) unless `_.HS(Ck)` is true; from Chrome 142 on, `HS` just returns `Ck`, a flag Google's server writes into the page data. Everything the page can check already says Chrome (user agent, brands, `webstorePrivate`, version). Nothing in Chromium's source produces the server's signal, so it rests on what only Google-branded Chrome sends Google sites (such as `X-Client-Data` and `X-Browser-Validation`, a hash made with Chrome's private API key). Removing the banner would mean forging that check, so it stays; other Chromium-based browsers likely see it too.
- **Known DNR differences from Chrome:**
  - `domainType` compares by domain suffix, not by site (eTLD+1);
  - `allowAllRequests` acts like `allow`;
  - main-frame redirect loops aren't capped;
  - redirected background requests are fetched by the app and returned with `Access-Control-Allow-Origin: *`.
- **Content-script isolation limit:** there are no isolated worlds in WebView. Data a content script passes to the page's own built-ins or DOM is visible to the page, and the page can see that a content script's module URLs are fetched.
- **Google sign-in** works, but Google keeps changing its checks. If it breaks again, compare what the page sees with real Chrome. `PageIdentity.kt` and `BrowserIdentity.kt` hold everything Rogue presents.
- A pre-existing `warnIfMissed` warning in `test/widget/ui/extension_ui_test.dart` (a tap on "On news.com" that misses) is harmless but worth tidying.

## Next steps

1. Work through [What's open](#whats-open) and [Other things seen or known](#other-things-seen-or-known), one item at a time, in the order the user picks.
2. Then Malwarebytes, and other extensions with different shapes, for example:
   - an ad blocker (DNR rules);
   - a password manager (popup, `runtime` messaging, `identity`);
   - one built with `webextension-polyfill` or WXT/Plasmo (`globalThis.chrome`, `import()`).

## Working rules from this session

- Match Chrome/Chromium behaviour and wording; when in doubt, check `~/chromium/desktop/src` (Chromium's source code) for answers. also included is `~/chromium/android/src`, if needed. failing that, do what Chrome does.
- Commit and push on a branch and merge by PR; never commit to `main` directly. Only a pushed `v*` tag publishes a release, and there's no plan to release for a while.
- The target is **Googlebook OS laptops**, not phones or tablets. `minSdk` 37 and `targetSdk` 37; when SDK 38 is stable, the target becomes 38 and the minimum stays 37.
- Verify each commit on its own: analyze, all Dart tests with `ROGUE_VERIFY_APKS=true` and fresh APKs, and the JVM tests.
- No agent teams: one Claude session does the work directly.
- Don't use deprecated APIs; fix any before a merge.
- Never commit or upload `android/key.properties` or the keystore; CI uses the repository secrets.
- Privacy on the device: never log, echo or send elsewhere the user's typed text, account email or tokens. Click only what the user allows.
