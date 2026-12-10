# Rogue Browser: project state

As of 2026-12-09. Written at the end of the Claude Code session on the Google Cloud VM, for continuing on a local machine with a device attached for remote debugging.

- [PLAN.md](PLAN.md): the plan (architecture, features F1–F6, milestones M1–M7, interface contracts).
- [ORIGINAL_REQUEST.md](ORIGINAL_REQUEST.md): the requirements (R1–R6) and acceptance criteria.
- [CONVO.md](CONVO.md): the full conversation that produced the M7 work.

## Where things stand

- **`main` is at `dfc4b4a`**, which merges PR #5 (`m7-hardening`, 21 commits) and Dependabot's Kotlin 2.5.0 bump (PR #6). The `m7-hardening` branch is deleted on GitHub.
- **Milestones:** M1–M6 and the E2E suite are done. M7 phase 1 (E2E tiers 1–4) and release verification are done. M7 phase 2 (Tier 5 hardening) went much further: real extensions now run their background service workers, the extensions UI follows Chromium's, and personal Google accounts can sign in. Extensions don't work fully on a device yet (see [What's wrong](#whats-wrong)).
- **Tests on the VM at the last commit (`a169114`):** `flutter analyze` 0 issues, `ROGUE_VERIFY_APKS=true flutter test` 510/510, Android JVM unit tests 93/93. These weren't rerun after the Kotlin 2.5.0 bump merged.
- **The release workflow** failed on the merge; fixed on branch `ci-release-workflow`. See the next section.

## The release workflow

The merge of PR #5 ran `release.yml` ([run 48334900642](https://github.com/SarahRogue81/Rogue-Browser/actions/runs/48334900642)), which failed at **Set up Android SDK 37**: `android-actions/setup-android@v4` got its `packages` as a multi-line block and passed it to `sdkmanager` as one package name. Nothing was published.

Fixed on branch `ci-release-workflow` (2026-12-09):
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

### Remote debugging (what the VM couldn't do)

The VM had no device, no `adb` and no KVM, so every on-device check went through screenshots. Locally:
- `adb logcat -s RogueExtBackground` shows every console message from extension service workers. The tag is in `ExtensionBackgroundHost.kt`.
- **Chrome DevTools for the WebViews:** call `WebView.setWebContentsDebuggingEnabled(true)` (a debug-only switch is worth adding), then use `chrome://inspect` on the desktop. This reaches tab pages, extension pages and the hidden background-worker WebViews.
- chrome://extensions → **Developer mode** → an extension's red **Errors** button lists its service worker's errors, including a worker that fails to start.

## What was done in this session (2026-12-05 to 2026-12-09)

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

## What's wrong

The test extension is **LanguageTool** (`oldceeleldhonbafppcapldpdifcinji`, v11.5.0). It exercises a module service worker, content scripts on every site, sign-in, storage, alarms and context menus, and it talks to its servers all the time. Its state on the device as of 2026-12-07:
- installs from the Web Store, and the installed bubble shows;
- the background worker runs, and its welcome tab opens;
- **the welcome page (`languagetool.org/webextension/welcome?new&v=11.5.0`) stays white**;

### 1. Content scripts that use `self.chrome` / `globalThis.chrome` or `import()` (the main blocker)

The welcome page is empty by design: LanguageTool's `content.js` draws it. Reading LanguageTool's code shows why that can't happen in Rogue:

- `extension-loader.js` (the manifest's content script) does:
  ```js
  const _ = "chrome" in self && self.chrome ? self.chrome : browser;
  await import(_.runtime.getURL("/content.js"));
  ```
  In Rogue, a content script gets `chrome` as an argument of its wrapper function; Android WebView has no isolated worlds to put it in. `self.chrome` is therefore the **page's** `window.chrome`, which since `a9acd5d` is Chrome's page object (`loadTimes`, `csi`, `app`) with no `runtime`. Before `a9acd5d` it was `undefined`, and `browser` didn't exist either. Either way `content.js` is never imported. This was worked out from the minified code; confirm it on the device with the DevTools console.
- Even if it were imported, `content.js` would run as an ES module in the page's world. It bundles `webextension-polyfill`, which throws `This script should only be loaded in a browser extension.` unless `globalThis.chrome.runtime.id` is set, and would then wrap the page's `chrome`, not the extension API.
- In Chrome, a content script's `import()` runs the module in the extension's isolated world, where `globalThis.chrome` is the extension API.

This is the known limit in the PR ("Content scripts that read `globalThis.chrome` / `window.chrome` don't find the API, including extensions bundling `webextension-polyfill`"). LanguageTool shows that it matters for real, popular extensions.

**Options, best first:**
1. **Shadow the globals in the content script's own code.** The wrapper already passes `chrome`; also pass `self`, `window` and `globalThis` as a Proxy over `window` whose `chrome` (and `browser`) is the extension API. That fixes `extension-loader.js` without exposing the API to the page.
2. **Handle `import()` of the extension's own modules.** A module can't be wrapped in a function, but a module may declare top-level `const chrome`, `const browser`, `const globalThis`, `const self` and `const window`, which shadow the globals inside that module. The asset server could prepend such a prologue to JS modules imported by a content script. The hard part is giving the prologue the API without giving it to the page, since the page can import the same web-accessible URL. Ideas:
   - an `import()` hook in the content-script wrapper that fetches the module source with the content script's token and evaluates a rewritten copy (e.g. via a `blob:` URL plus a one-time capability);
   - or a per-document nonce the asset server checks before adding the prologue.
   Static `import` statements inside those modules need the same treatment.
3. **Not recommended:** put the API on `window.chrome` for pages with content scripts. It's simple, but any page script could then use the extension's API, which undoes the Tier 5 isolation.

### 2. Possibly smaller gaps, once (1) is fixed

`chrome.storage.managed` and the quota constants (`a169114`) were fixed by reading the code, not tested. Then check, in order:
- the welcome page draws;
- the checker underlines mistakes on `languagetool.org/editor`;
- LanguageTool's **Login** works (it ships `welcome/loginRedirectUri.html` as a web-accessible page, probably for the sign-in redirect);
- its context menu ("LanguageTool" on selected text);
- `chrome.alarms` firing while the app is in the background.

### 3. Other things seen or known

- **The Chrome Web Store shows "Switch to Chrome to install extensions and themes"** on extension pages, though "Add to Chrome" works. The Web Store decides this from its own checks; find out what it reads (the user agent and client hints are already Chrome's).
- **Known DNR differences from Chrome:**
  - `domainType` compares by domain suffix, not by site (eTLD+1);
  - `allowAllRequests` acts like `allow`;
  - main-frame redirect loops aren't capped;
  - redirected background requests are fetched by the app and returned with `Access-Control-Allow-Origin: *`.
- **Content-script isolation limit:** data a content script passes to the page's own built-ins or DOM is visible to the page. There are no isolated worlds in WebView.
- **Google sign-in** works now, but Google keeps changing its checks. If it breaks again, compare what the page sees with real Chrome. `PageIdentity.kt` and `BrowserIdentity.kt` hold everything Rogue presents.
- A pre-existing `warnIfMissed` warning in `test/widget/ui/extension_ui_test.dart` (a tap on "On news.com" that misses) is harmless but worth tidying.
- The tests weren't rerun after the Kotlin 2.5.0 bump (PR #6) merged. Run them all first thing.

## Next steps

1. Set up the local machine (above), then run all the tests and the two builds on `main`.
2. ~~Decide about releases, then fix `release.yml`~~: no releases for now; fixed so only `v*` tags publish (above).
3. Turn on WebView debugging, install LanguageTool, and confirm problem 1 in DevTools: the console of `languagetool.org/editor` should show the error from `extension-loader.js`.
4. Fix problem 1 (option 1, then 2), checking each step against LanguageTool on the device.
5. Work through the list in problem 2.
6. Try a second and third real extension with different shapes, for example:
   - an ad blocker (DNR rules);
   - a password manager (popup, `runtime` messaging, `identity`);
   - one built with `webextension-polyfill` or WXT/Plasmo (`globalThis.chrome`, `import()`).

## Working rules from this session

- Match Chrome/Chromium behaviour and wording; when in doubt, check `~/chromium/desktop/src` (Chromium's source code) for answers. also included is `~/chromium/android/src`, if needed. failing that, do what Chrome does.
- Commit and push on a branch and merge by PR; never commit to `main` directly. Only a pushed `v*` tag publishes a release, and there's no plan to release for a while.
- The target is **Googlebook OS laptops**, not phones or tablets. `minSdk` 37 and `targetSdk` 37; when SDK 38 is stable, the target becomes 38 and the minimum stays 37.
- Verify each commit on its own: analyze, all Dart tests with `ROGUE_VERIFY_APKS=true` and fresh APKs, and the JVM tests.
- No agent teams: one Claude session does the work directly.
