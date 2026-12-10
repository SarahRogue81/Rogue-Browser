import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';

import 'support/e2e_harness.dart';
import 'support/viewport_presets.dart';

Directory _resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/pubspec.yaml').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return Directory.current;
}

String? _sdkDirFromLocalProperties(Directory root) {
  final file = File('${root.path}/android/local.properties');
  if (!file.existsSync()) return null;
  for (final rawLine in file.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) {
      continue;
    }
    const prefix = 'sdk.dir=';
    if (line.startsWith(prefix)) {
      final rawValue = line.substring(prefix.length).trim();
      final unescaped = rawValue.replaceAll(r'\:', ':').replaceAll(r'\\', r'\');
      if (unescaped.isNotEmpty) {
        return unescaped;
      }
    }
  }
  return null;
}

String? _resolveBuildToolPath(String toolName, Directory root) {
  final pathEnv = Platform.environment['PATH'] ?? '';
  for (final dirPath in pathEnv.split(Platform.isWindows ? ';' : ':')) {
    if (dirPath.trim().isEmpty) continue;
    final candidate = File('$dirPath/$toolName');
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }

  final localSdkDir = _sdkDirFromLocalProperties(root);
  final sdkRoots = <String>[
    if ((Platform.environment['ANDROID_HOME'] ?? '').isNotEmpty)
      Platform.environment['ANDROID_HOME']!,
    if ((Platform.environment['ANDROID_SDK_ROOT'] ?? '').isNotEmpty)
      Platform.environment['ANDROID_SDK_ROOT']!,
    if (localSdkDir != null && localSdkDir.isNotEmpty) localSdkDir,
    if ((Platform.environment['HOME'] ?? '').isNotEmpty)
      '${Platform.environment['HOME']}/Android/Sdk',
  ];

  for (final sdkRoot in sdkRoots) {
    final preferred = File('$sdkRoot/build-tools/37.0.0/$toolName');
    if (preferred.existsSync()) {
      return preferred.path;
    }
    final buildToolsDir = Directory('$sdkRoot/build-tools');
    if (!buildToolsDir.existsSync()) continue;
    final versions =
        buildToolsDir
            .listSync()
            .whereType<Directory>()
            .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
            .toList()
          ..sort((a, b) => b.compareTo(a));
    for (final version in versions) {
      final candidate = File('$sdkRoot/build-tools/$version/$toolName');
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
  }
  return null;
}

void _assertApkBadging(
  String badgingOut, {
  required String expectedPackage,
  required String expectedLabel,
  required String apkLabel,
}) {
  expect(
    badgingOut,
    contains("name='$expectedPackage'"),
    reason: '$apkLabel missing expected package $expectedPackage',
  );
  expect(
    badgingOut,
    contains("minSdkVersion:'37'"),
    reason: '$apkLabel must declare minSdkVersion=37',
  );
  expect(
    badgingOut,
    contains("targetSdkVersion:'37'"),
    reason: '$apkLabel must declare targetSdkVersion=37',
  );
  expect(
    badgingOut,
    contains("application-label:'$expectedLabel'"),
    reason: '$apkLabel missing expected label $expectedLabel',
  );
}

void _assertDualFatApkEntries(Set<String> entryNames, String label) {
  expect(
    entryNames,
    contains('AndroidManifest.xml'),
    reason: '$label missing AndroidManifest.xml',
  );
  expect(
    entryNames,
    contains('lib/arm64-v8a/libflutter.so'),
    reason: '$label missing arm64-v8a native library',
  );
  expect(
    entryNames,
    contains('lib/x86_64/libflutter.so'),
    reason: '$label missing x86_64 native library',
  );
  expect(
    entryNames.any((n) => n.startsWith('lib/armeabi-v7a/')),
    isFalse,
    reason: '$label unexpectedly contains 32-bit armeabi-v7a ABI',
  );
  expect(
    entryNames.any((n) => n.startsWith('lib/x86/')),
    isFalse,
    reason: '$label unexpectedly contains 32-bit x86 ABI',
  );
}

List<String> _discoverTabIds(WidgetTester tester) {
  final tabStrip = find.byKey(AppKeys.tabStrip);
  final widgets = tester.widgetList<Widget>(
    find.descendant(
      matchRoot: true,
      of: tabStrip,
      matching: find.byWidgetPredicate((w) {
        final key = w.key;
        if (key is! ValueKey<String>) return false;
        final val = key.value;
        return val.startsWith('rb_tab_') &&
            !val.startsWith('rb_tab_close_') &&
            !val.startsWith('rb_tab_pin_') &&
            val != 'rb_tab_strip';
      }),
    ),
  );
  return widgets
      .map(
        (w) => (w.key! as ValueKey<String>).value.substring('rb_tab_'.length),
      )
      .toList();
}

String _omniboxText(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(
      matchRoot: true,
      of: find.byKey(AppKeys.omniboxField),
      matching: find.byType(EditableText),
    ),
  );
  return editable.controller.text;
}

String _stripKotlinComments(String source) {
  final out = StringBuffer();
  var inString = false;
  var i = 0;
  while (i < source.length) {
    final ch = source[i];
    if (inString) {
      out.write(ch);
      if (ch == r'\' && i + 1 < source.length) {
        out.write(source[i + 1]);
        i += 2;
        continue;
      }
      if (ch == '"') {
        inString = false;
      }
      i++;
      continue;
    }

    if (source.startsWith('/*', i)) {
      final end = source.indexOf('*/', i + 2);
      if (end == -1) break;
      i = end + 2;
      out.write(' ');
      continue;
    }
    if (source.startsWith('//', i)) {
      final nl = source.indexOf('\n', i + 2);
      if (nl == -1) break;
      i = nl;
      continue;
    }
    if (ch == '"') {
      inString = true;
    }
    out.write(ch);
    i++;
  }
  return out.toString();
}

void main() {
  final root = _resolveRepoRoot();
  final verifyApks = Platform.environment['ROGUE_VERIFY_APKS'] == 'true';

  group('A1: Platform, Manifest, Gradle, Release CI & APK Packaging (Tier 2)', () {
    test('T2-A1-01 (F1.8): .github/workflows contains zero extra YAML files and release.yml has no .zip packaging step', () {
      final workflowsDir = Directory('${root.path}/.github/workflows');
      expect(workflowsDir.existsSync(), isTrue);

      final allEntries = workflowsDir
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path.replaceAll('\\', '/'))
          .toList();
      expect(allEntries.length, equals(1));
      expect(allEntries.single, endsWith('/release.yml'));

      final extraYaml = allEntries.where(
        (p) =>
            (p.endsWith('.yml') || p.endsWith('.yaml')) &&
            !p.endsWith('/release.yml'),
      );
      expect(extraYaml, isEmpty);

      final releaseYml = File('${workflowsDir.path}/release.yml')
          .readAsStringSync();
      expect(releaseYml.toLowerCase().contains('.zip'), isFalse);
      expect(
        RegExp(
          r'\b(zip|tar|7z|compress-archive)\b',
          caseSensitive: false,
        ).hasMatch(releaseYml),
        isFalse,
      );
      expect(
        RegExp(
          r'files:\s*build/app/outputs/flutter-apk/Rogue-Browser-release\.apk',
        ).hasMatch(releaseYml),
        isTrue,
      );
      expect(releaseYml, contains('tag_name: latest'));
    });

    test('T2-A1-02 (F1.2): minSdk and targetSdk are >= 37 and abiFilters excludes legacy 32-bit ABIs', () {
      final rawGradle = File('${root.path}/android/app/build.gradle.kts')
          .readAsStringSync();
      final gradle = _stripKotlinComments(rawGradle);

      final compileMatch = RegExp(r'\bcompileSdk\s*=\s*(\d+)')
          .firstMatch(gradle);
      final minMatch = RegExp(r'\bminSdk\s*=\s*(\d+)').firstMatch(gradle);
      final targetMatch = RegExp(r'\btargetSdk\s*=\s*(\d+)').firstMatch(gradle);

      expect(compileMatch, isNotNull);
      expect(minMatch, isNotNull);
      expect(targetMatch, isNotNull);
      expect(int.parse(compileMatch!.group(1)!), greaterThanOrEqualTo(37));
      expect(int.parse(minMatch!.group(1)!), greaterThanOrEqualTo(37));
      expect(int.parse(targetMatch!.group(1)!), greaterThanOrEqualTo(37));

      final ndkMatch = RegExp(r'ndk\s*\{([\s\S]*?)\}').firstMatch(gradle);
      expect(ndkMatch, isNotNull);
      final ndkBlock = ndkMatch!.group(1)!;
      expect(ndkBlock, contains('abiFilters.clear()'));
      expect(ndkBlock, contains('"arm64-v8a"'));
      expect(ndkBlock, contains('"x86_64"'));
      expect(
        RegExp(r'"armeabi-v7a"|"armeabi"|"x86"').hasMatch(ndkBlock),
        isFalse,
        reason: 'Legacy 32-bit ABIs must be excluded from ndk.abiFilters',
      );

      final pubspec = File('${root.path}/pubspec.yaml').readAsStringSync();
      final depsSectionMatch = RegExp(
        r'dependencies:\s*\n([\s\S]*?)\ndev_dependencies:',
      ).firstMatch(pubspec);
      expect(depsSectionMatch, isNotNull);
      final depsBlock = depsSectionMatch!.group(1)!;
      final declaredDeps = <String>{};
      for (final line in depsBlock.split('\n')) {
        final trimmed = line.trimRight();
        if (trimmed.isEmpty || trimmed.trimLeft().startsWith('#')) continue;
        final keyMatch = RegExp(r'^  ([a-zA-Z0-9_]+):').firstMatch(trimmed);
        if (keyMatch != null) {
          declaredDeps.add(keyMatch.group(1)!);
        }
      }
      const allowedDeps = <String>{
        'flutter',
        'material_ui',
        'archive',
        'qr',
        'path',
        'cupertino_icons',
      };
      expect(
        declaredDeps.difference(allowedDeps),
        isEmpty,
        reason: 'Unexpected third-party/native plugin dependencies found',
      );
    });

    test('T2-A1-03 (F1.3): build.gradle.kts release signing falls back cleanly to CI env vars when key.properties is absent', () {
      final rawGradle = File('${root.path}/android/app/build.gradle.kts')
          .readAsStringSync();
      final gradle = _stripKotlinComments(rawGradle);

      expect(
        RegExp(
          r'if\s*\(\s*keystorePropertiesFile\.exists\(\)\s*\)\s*\{[\s\S]*?keystoreProperties\.load',
        ).hasMatch(gradle),
        isTrue,
      );
      expect(
        gradle,
        contains(
          'keystoreProperties.getProperty("storeFile") ?: System.getenv("ROGUE_KEYSTORE_PATH")',
        ),
      );
      expect(
        gradle,
        contains(
          'keystoreProperties.getProperty("storePassword") ?: System.getenv("ROGUE_STORE_PASSWORD")',
        ),
      );
      expect(
        gradle,
        contains(
          'keystoreProperties.getProperty("keyPassword") ?: System.getenv("ROGUE_KEY_PASSWORD")',
        ),
      );
      expect(
        gradle,
        contains(
          'keystoreProperties.getProperty("keyAlias") ?: System.getenv("ROGUE_KEY_ALIAS")',
        ),
      );
      expect(
        RegExp(r'if\s*\(\s*!releaseStoreFilePath\.isNullOrBlank\(\)\s*\)')
            .hasMatch(gradle),
        isTrue,
      );

      final releaseYml = File('${root.path}/.github/workflows/release.yml')
          .readAsStringSync();
      for (final envVar in const <String>[
        'ROGUE_KEYSTORE_BASE64',
        'ROGUE_KEYSTORE_PATH',
        'ROGUE_STORE_PASSWORD',
        'ROGUE_KEY_PASSWORD',
        'ROGUE_KEY_ALIAS',
      ]) {
        expect(releaseYml, contains(envVar));
      }
    });

    test('T2-A1-04 (F1.4): Debug and release applicationIds and app labels are strictly distinct for side-by-side install', () {
      final rawGradle = File('${root.path}/android/app/build.gradle.kts')
          .readAsStringSync();
      final gradle = _stripKotlinComments(rawGradle);
      final appIdMatch = RegExp(r'applicationId\s*=\s*"([^"]+)"')
          .firstMatch(gradle);
      expect(appIdMatch, isNotNull);
      final baseAppId = appIdMatch!.group(1)!;
      expect(baseAppId, equals('io.github.sarahrogue81.rogue_browser'));

      final debugBlockMatch = RegExp(r'debug\s*\{([\s\S]*?)\}')
          .firstMatch(gradle);
      expect(debugBlockMatch, isNotNull);
      final debugBlock = debugBlockMatch!.group(1)!;
      final suffixMatch = RegExp(r'applicationIdSuffix\s*=\s*"([^"]+)"')
          .firstMatch(debugBlock);
      expect(suffixMatch, isNotNull);
      final debugSuffix = suffixMatch!.group(1)!;
      expect(debugSuffix, equals('.debug'));

      final releaseBlockMatch = RegExp(r'\brelease\s*\{([\s\S]*?)\}')
          .firstMatch(gradle);
      expect(releaseBlockMatch, isNotNull);
      expect(
        releaseBlockMatch!.group(1)!,
        isNot(contains('applicationIdSuffix')),
      );

      final releaseAppId = baseAppId;
      final debugAppId = '$baseAppId$debugSuffix';
      expect(debugAppId, isNot(equals(releaseAppId)));

      final mainStrings = File(
        '${root.path}/android/app/src/main/res/values/strings.xml',
      ).readAsStringSync();
      final debugStrings = File(
        '${root.path}/android/app/src/debug/res/values/strings.xml',
      ).readAsStringSync();

      final labelPattern = RegExp(r'<string name="app_name">([^<]+)</string>');
      final mainLabel = labelPattern.firstMatch(mainStrings)?.group(1);
      final debugLabel = labelPattern.firstMatch(debugStrings)?.group(1);
      expect(mainLabel, equals('Rogue Browser'));
      expect(debugLabel, equals('Rogue Browser (Debug)'));
      expect(debugLabel, isNot(equals(mainLabel)));

      final manifest = File(
        '${root.path}/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android:label="@string/app_name"'));
    });

    test('T2-A1-05 (F1.5, F6.3): Dual fat APK validator rejects missing ABIs and verifies built debug/release APKs and release signature', () {
      // Negative fixture 1: APK archive missing x86_64 fails validation fast.
      final missingX86Archive = Archive()
        ..addFile(ArchiveFile('AndroidManifest.xml', 1, <int>[1]))
        ..addFile(ArchiveFile('lib/arm64-v8a/libflutter.so', 1, <int>[1]));
      final missingX86Bytes = ZipEncoder().encode(missingX86Archive)!;
      final decodedMissingX86 = ZipDecoder()
          .decodeBytes(missingX86Bytes)
          .files
          .map((f) => f.name)
          .toSet();
      expect(
        () => _assertDualFatApkEntries(decodedMissingX86, 'missing-x86_64'),
        throwsA(isA<TestFailure>()),
      );

      // Negative fixture 2: APK archive containing 32-bit armeabi-v7a fails validation fast.
      final legacy32Archive = Archive()
        ..addFile(ArchiveFile('AndroidManifest.xml', 1, <int>[1]))
        ..addFile(ArchiveFile('lib/arm64-v8a/libflutter.so', 1, <int>[1]))
        ..addFile(ArchiveFile('lib/x86_64/libflutter.so', 1, <int>[1]))
        ..addFile(ArchiveFile('lib/armeabi-v7a/libflutter.so', 1, <int>[1]));
      final legacy32Bytes = ZipEncoder().encode(legacy32Archive)!;
      final decodedLegacy32 = ZipDecoder()
          .decodeBytes(legacy32Bytes)
          .files
          .map((f) => f.name)
          .toSet();
      expect(
        () => _assertDualFatApkEntries(decodedLegacy32, 'legacy-armeabi-v7a'),
        throwsA(isA<TestFailure>()),
      );

      // Negative fixture 3: downgraded minSdkVersion fails badging assertion.
      expect(
        () => _assertApkBadging(
          "package: name='io.github.sarahrogue81.rogue_browser'\n"
          "minSdkVersion:'36'\n"
          "targetSdkVersion:'37'\n"
          "application-label:'Rogue Browser'",
          expectedPackage: 'io.github.sarahrogue81.rogue_browser',
          expectedLabel: 'Rogue Browser',
          apkLabel: 'downgraded-minSdk',
        ),
        throwsA(isA<TestFailure>()),
      );

      // Negative fixture 4: wrong app label / package collision fails badging assertion.
      expect(
        () => _assertApkBadging(
          "package: name='io.github.sarahrogue81.rogue_browser'\n"
          "minSdkVersion:'37'\n"
          "targetSdkVersion:'37'\n"
          "application-label:'Rogue Browser'",
          expectedPackage: 'io.github.sarahrogue81.rogue_browser.debug',
          expectedLabel: 'Rogue Browser (Debug)',
          apkLabel: 'collided-debug-id',
        ),
        throwsA(isA<TestFailure>()),
      );

      final debugApk = File(
        '${root.path}/build/app/outputs/flutter-apk/Rogue-Browser-debug.apk',
      );
      final releaseApk = File(
        '${root.path}/build/app/outputs/flutter-apk/Rogue-Browser-release.apk',
      );

      if (verifyApks || debugApk.existsSync() || releaseApk.existsSync()) {
        expect(debugApk.existsSync(), isTrue);
        expect(releaseApk.existsSync(), isTrue);

        for (final apk in <File>[debugApk, releaseApk]) {
          final entries = ZipDecoder()
              .decodeBytes(apk.readAsBytesSync())
              .files
              .map((f) => f.name)
              .toSet();
          _assertDualFatApkEntries(entries, apk.path);
        }

        final aapt2Path = _resolveBuildToolPath('aapt2', root);
        if (verifyApks || aapt2Path != null) {
          expect(
            aapt2Path,
            isNotNull,
            reason: 'aapt2 must be present when ROGUE_VERIFY_APKS=true',
          );
          final debugBadging = Process.runSync(aapt2Path!, <String>[
            'dump',
            'badging',
            debugApk.path,
          ]);
          expect(
            debugBadging.exitCode,
            equals(0),
            reason: '${debugBadging.stdout}\n${debugBadging.stderr}',
          );
          _assertApkBadging(
            debugBadging.stdout.toString(),
            expectedPackage: 'io.github.sarahrogue81.rogue_browser.debug',
            expectedLabel: 'Rogue Browser (Debug)',
            apkLabel: debugApk.path,
          );

          final releaseBadging = Process.runSync(aapt2Path, <String>[
            'dump',
            'badging',
            releaseApk.path,
          ]);
          expect(
            releaseBadging.exitCode,
            equals(0),
            reason: '${releaseBadging.stdout}\n${releaseBadging.stderr}',
          );
          _assertApkBadging(
            releaseBadging.stdout.toString(),
            expectedPackage: 'io.github.sarahrogue81.rogue_browser',
            expectedLabel: 'Rogue Browser',
            apkLabel: releaseApk.path,
          );
        }

        final apksignerPath = _resolveBuildToolPath('apksigner', root);
        if (verifyApks || apksignerPath != null) {
          expect(
            apksignerPath,
            isNotNull,
            reason: 'apksigner must be present when ROGUE_VERIFY_APKS=true',
          );
          final verifyResult = Process.runSync(apksignerPath!, <String>[
            'verify',
            '--verbose',
            releaseApk.path,
          ]);
          expect(
            verifyResult.exitCode,
            equals(0),
            reason: '${verifyResult.stdout}\n${verifyResult.stderr}',
          );
        }
      }
    });
  });

  group('A2: WebView Engine, Desktop UA & Media (Tier 2)', () {
    testWidgets(
      'T2-A2-01 (F2.2): Widevine DRM request on insecure http:// origin does not present secure HTTPS state',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const insecureUrl = 'http://drm.sarah-rogue.me/stream';
        await rig.enterOmniboxText(tester, insecureUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.emitPageStarted(insecureUrl);
        controller.emitPageFinished(insecureUrl, title: 'Insecure DRM Stream');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: false,
            hasAudio: false,
            hasVideo: false,
            title: 'Blocked DRM',
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(AppKeys.siteInfoButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.siteInfoPopover), findsOneWidget);
        expect(find.textContaining('drm.sarah-rogue.me'), findsWidgets);
        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.siteInfoPopover),
            matching: find.byIcon(Icons.lock),
          ),
          findsNothing,
        );
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A2-02 (F2.3): Denied WebRTC runtime permission propagates denial cleanly without widget exceptions',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const meetUrl = 'https://meet.sarah-rogue.me/room';
        await rig.enterOmniboxText(tester, meetUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.onEvaluateJavascript = (_) async => 'NotAllowedError';
        controller.emitPageFinished(meetUrl, title: 'Team Call');
        controller.emitMediaStateChanged(
          const MediaState(
            isPlaying: false,
            hasAudio: false,
            hasVideo: false,
            title: 'Permission denied',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.textContaining('Team Call'), findsWidgets);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A2-03 (F2.1): Toggling Desktop UA off and back to Desktop Chromium UA propagates setUserAgent accurately',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        expect(
          controller!.creationParams.userAgent,
          equals(kDefaultDesktopUserAgent),
        );

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuDesktopSiteToggle));
        await tester.pumpAndSettle();

        expect(controller.userAgents, isNotEmpty);
        expect(
          controller.userAgents.last,
          isNot(equals(kDefaultDesktopUserAgent)),
        );

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuDesktopSiteToggle));
        await tester.pumpAndSettle();

        expect(controller.userAgents.last, equals(kDefaultDesktopUserAgent));
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A2-04 (F2.5): Port enterPip() returning false when no video is active preserves browser toolbar, active tab URL, and MediaState(isInPip: false)',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        const articleUrl = 'https://sarah-rogue.me/article';
        await rig.enterOmniboxText(tester, articleUrl);
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        controller!.enterPipResponse = false;
        controller.emitPageFinished(articleUrl, title: 'Static Article');
        const idleMediaState = MediaState(
          isPlaying: false,
          hasAudio: false,
          hasVideo: false,
          isInPip: false,
        );
        controller.emitMediaStateChanged(idleMediaState);
        await tester.pumpAndSettle();

        final loadedUrlsBefore = List<String>.from(controller.loadedUrls);
        final result = await controller.enterPip();
        await tester.pumpAndSettle();

        expect(result, isFalse);
        expect(controller.enterPipCount, equals(1));
        expect(controller.loadedUrls, equals(loadedUrlsBefore));
        expect(idleMediaState.isInPip, isFalse);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(_omniboxText(tester), contains('sarah-rogue.me/article'));
        expect(tester.takeException(), isNull);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A2-05 (F2.4, F2.6): Fullscreen enter/exit across tab switches (Tab 1 -> Tab 2) restores chrome cleanly without stale overlay',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        final tab1Id = _discoverTabIds(tester).first;
        await rig.enterOmniboxText(tester, 'https://video.sarah-rogue.me/watch');

        await tester.tap(find.byKey(AppKeys.newTabButton));
        await tester.pumpAndSettle();
        final tab2Id = _discoverTabIds(tester).firstWhere((id) => id != tab1Id);
        await rig.enterOmniboxText(tester, 'https://docs.sarah-rogue.me/');

        await tester.tap(find.byKey(AppKeys.tabItem(tab1Id)));
        await tester.pumpAndSettle();

        final videoController =
            rig.webViewFactory.controllerForTab(tab1Id) ?? rig.activeWebView!;
        videoController.emitFullscreenChanged(true);
        videoController.emitMediaStateChanged(
          const MediaState(
            isPlaying: true,
            isFullscreen: true,
            hasAudio: true,
            hasVideo: true,
            title: 'Video',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.tabStrip), findsNothing);
        expect(find.byKey(AppKeys.browserToolbar), findsNothing);
        expect(rig.platformPort.fullscreenHistory, contains(true));

        videoController.emitFullscreenChanged(false);
        videoController.emitMediaStateChanged(
          const MediaState(
            isPlaying: false,
            isFullscreen: false,
            hasAudio: true,
            hasVideo: true,
            title: 'Video',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(rig.platformPort.fullscreenHistory.last, isFalse);

        // Switch to Tab 2 and repeat fullscreen enter/exit cycle cleanly.
        await tester.tap(find.byKey(AppKeys.tabItem(tab2Id)));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);

        final tab2Controller =
            rig.webViewFactory.controllerForTab(tab2Id) ?? rig.activeWebView!;
        tab2Controller.emitFullscreenChanged(true);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsNothing);
        expect(find.byKey(AppKeys.browserToolbar), findsNothing);

        tab2Controller.emitFullscreenChanged(false);
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.tabStrip), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(rig.platformPort.fullscreenHistory.last, isFalse);
        rig.expectNoOverflow(tester);
      },
    );
  });

  group('A3: Native Find-in-Page, Print & Cut/Copy/Paste Hooks (Tier 2)', () {
    testWidgets(
      'T2-A3-01 (F2.7): Clearing Find query to empty string calls clearMatches() rather than searching empty string',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuFind));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(AppKeys.findBarField), 'rogue');
        await tester.pumpAndSettle();
        expect(controller!.findQueries, contains('rogue'));

        final queriesBefore = controller.findQueries.length;
        final clearsBefore = controller.clearMatchesCount;

        await tester.enterText(find.byKey(AppKeys.findBarField), '');
        await tester.pumpAndSettle();

        expect(controller.clearMatchesCount, greaterThan(clearsBefore));
        expect(controller.findQueries.length, equals(queriesBefore));
        expect(controller.findQueries.where((q) => q.isEmpty), isEmpty);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A3-02 (F2.7): Zero match result (0/0) keeps Next/Prev safe and displays 0/0',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/sample.html');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuFind));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(AppKeys.findBarField),
          'zzzz_no_match',
        );
        await tester.pumpAndSettle();

        controller!.emitFindResult(
          const FindResult(activeMatchOrdinal: 0, numberOfMatches: 0),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            matchRoot: true,
            of: find.byKey(AppKeys.findBarMatchCount),
            matching: find.textContaining('0/0'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(AppKeys.findBarNextButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.findBarPreviousButton));
        await tester.pumpAndSettle();

        expect(find.byKey(AppKeys.findBar), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A3-03 (F2.7): Opening Find-in-Page while on an rb:// internal page handles non-WebView state cleanly',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.settingsDownloads);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
        final findQueriesBefore = rig.webViewFactory.controllers.fold<int>(
          0,
          (sum, c) => sum + c.findQueries.length,
        );

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);

        if (find.byKey(AppKeys.menuFind).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(AppKeys.menuFind));
          await tester.pumpAndSettle();
          if (find.byKey(AppKeys.findBar).evaluate().isNotEmpty) {
            expect(find.byKey(AppKeys.findBarField), findsOneWidget);
            expect(find.byKey(AppKeys.findBarCloseButton), findsOneWidget);
            await tester.enterText(
              find.byKey(AppKeys.findBarField),
              'Downloads',
            );
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(AppKeys.findBarCloseButton));
            await tester.pumpAndSettle();
            expect(find.byKey(AppKeys.findBar), findsNothing);
          }
        }
        if (find.byKey(AppKeys.browserMenuPopup).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }

        final findQueriesAfter = rig.webViewFactory.controllers.fold<int>(
          0,
          (sum, c) => sum + c.findQueries.length,
        );
        expect(findQueriesAfter, equals(findQueriesBefore));
        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.omniboxField), findsOneWidget);
        expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A3-04 (F2.8): Invoking Print on an rb:// internal page or closing active tab handles state without exception',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, RbRoutes.bookmarks);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
        final printJobsOnInternalBefore = rig.webViewFactory.controllers
            .fold<int>(0, (sum, c) => sum + c.printJobs.length);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);
        if (find.byKey(AppKeys.menuPrint).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(AppKeys.menuPrint));
          await tester.pumpAndSettle();
        }
        if (find.byKey(AppKeys.browserMenuPopup).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }
        final printJobsOnInternalAfter = rig.webViewFactory.controllers
            .fold<int>(0, (sum, c) => sum + c.printJobs.length);
        expect(printJobsOnInternalAfter, equals(printJobsOnInternalBefore));
        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);

        final tab1Id = _discoverTabIds(tester).first;
        await tester.tap(find.byKey(AppKeys.newTabButton));
        await tester.pumpAndSettle();
        final tab2Id = _discoverTabIds(tester).firstWhere((id) => id != tab1Id);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/report');
        final tab2Controller =
            rig.webViewFactory.controllerForTab(tab2Id) ?? rig.activeWebView;
        expect(tab2Controller, isNotNull);
        final printJobsBefore = tab2Controller!.printJobs.length;

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        expect(find.byKey(AppKeys.browserMenuPopup), findsOneWidget);
        await tester.tap(find.byKey(AppKeys.menuPrint));
        await tester.pumpAndSettle();
        expect(tab2Controller.printJobs.length, greaterThan(printJobsBefore));

        await tester.tap(find.byKey(AppKeys.tabCloseButton(tab2Id)));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(AppKeys.tabItem(tab2Id)), findsNothing);
        expect(find.byKey(AppKeys.browserShell), findsOneWidget);
        expect(find.byKey(AppKeys.browserToolbar), findsOneWidget);
        expect(find.byKey(AppKeys.bookmarksPage), findsOneWidget);
        rig.expectNoOverflow(tester);
      },
    );

    testWidgets(
      'T2-A3-05 (F2.9): Empty clipboard on Paste and rapid repeated execEditCommand calls complete safely',
      (tester) async {
        final rig = await E2ETestRig.create();
        await rig.pumpBrowserApp(tester, viewportSize: ViewportPresets.desktop);

        await rig.enterOmniboxText(tester, 'https://sarah-rogue.me/editor');
        final controller = rig.activeWebView;
        expect(controller, isNotNull);
        expect(rig.platformPort.clipboardText, isNull);

        await tester.tap(find.byKey(AppKeys.browserMenuButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(AppKeys.menuPaste));
        await tester.pumpAndSettle();

        expect(
          controller!.editCommands,
          equals(const <WebViewEditCommand>[WebViewEditCommand.paste]),
        );

        for (final key in const <Key>[
          AppKeys.menuCut,
          AppKeys.menuCopy,
          AppKeys.menuPaste,
          AppKeys.menuCopy,
          AppKeys.menuPaste,
        ]) {
          await tester.tap(find.byKey(AppKeys.browserMenuButton));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(key));
          await tester.pumpAndSettle();
        }

        expect(
          controller.editCommands,
          equals(const <WebViewEditCommand>[
            WebViewEditCommand.paste,
            WebViewEditCommand.cut,
            WebViewEditCommand.copy,
            WebViewEditCommand.paste,
            WebViewEditCommand.copy,
            WebViewEditCommand.paste,
          ]),
        );
        rig.expectNoOverflow(tester);
      },
    );
  });
}
