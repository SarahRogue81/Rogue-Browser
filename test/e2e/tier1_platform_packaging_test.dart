import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/main.dart';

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

String _extractActivityBlock(String manifest, String activityName) {
  final pattern = RegExp(
    '<activity\\b[^>]*android:name="${RegExp.escape(activityName)}"[^>]*>[\\s\\S]*?</activity>',
  );
  final match = pattern.firstMatch(manifest);
  expect(
    match,
    isNotNull,
    reason: 'Missing <activity> block for $activityName in AndroidManifest.xml',
  );
  return match!.group(0)!;
}

void _expectActivityWindowAndConfigFlags(
  String activityBlock,
  String activityName,
) {
  expect(
    activityBlock,
    contains('android:resizeableActivity="true"'),
    reason: '$activityName must set android:resizeableActivity="true"',
  );
  expect(
    activityBlock,
    contains('android:supportsPictureInPicture="true"'),
    reason: '$activityName must set android:supportsPictureInPicture="true"',
  );

  final configMatch = RegExp(r'android:configChanges="([^"]*)"')
      .firstMatch(activityBlock);
  expect(
    configMatch,
    isNotNull,
    reason: '$activityName missing android:configChanges attribute',
  );
  final configTokens = configMatch!
      .group(1)!
      .split('|')
      .map((t) => t.trim())
      .where((t) => t.isNotEmpty)
      .toSet();
  for (final flag in const <String>[
    'orientation',
    'keyboardHidden',
    'keyboard',
    'screenSize',
    'smallestScreenSize',
    'locale',
    'layoutDirection',
    'fontScale',
    'screenLayout',
    'density',
    'uiMode',
  ]) {
    expect(
      configTokens,
      contains(flag),
      reason: '$activityName android:configChanges missing token "$flag"',
    );
  }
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

void main() {
  final root = _resolveRepoRoot();
  final verifyApks = Platform.environment['ROGUE_VERIFY_APKS'] == 'true';

  group('A1: Platform, Manifest, Gradle, Release CI & APK Packaging (Tier 1)', () {
    test('T1-A1-01 (F1.2, F1.5): build.gradle.kts configures SDK 37, dual 64-bit ABIs, and Rogue-Browser APK naming', () {
      final gradleFile = File('${root.path}/android/app/build.gradle.kts');
      expect(gradleFile.existsSync(), isTrue);
      final gradle = gradleFile.readAsStringSync();

      expect(gradle, contains('compileSdk = 37'));
      expect(gradle, contains('minSdk = 37'));
      expect(gradle, contains('targetSdk = 37'));
      expect(gradle, contains('abiFilters += listOf("arm64-v8a", "x86_64")'));
      expect(gradle, contains('CopyRogueApkTask'));
      expect(
        gradle,
        contains(r'outputs/flutter-apk/Rogue-Browser-${variant.name}.apk'),
      );
    });

    test('T1-A1-02 (F1.3, F1.4): build.gradle.kts and strings.xml configure release signing and debug/release identity', () {
      final gradle = File('${root.path}/android/app/build.gradle.kts')
          .readAsStringSync();
      final keyProps = File('${root.path}/android/key.properties');
      final mainStrings = File(
        '${root.path}/android/app/src/main/res/values/strings.xml',
      ).readAsStringSync();
      final debugStrings = File(
        '${root.path}/android/app/src/debug/res/values/strings.xml',
      ).readAsStringSync();

      expect(keyProps.existsSync(), isTrue);
      expect(gradle, contains('rootProject.file("key.properties")'));
      expect(gradle, contains('ROGUE_KEYSTORE_PATH'));
      expect(gradle, contains('ROGUE_STORE_PASSWORD'));
      expect(gradle, contains('ROGUE_KEY_PASSWORD'));
      expect(gradle, contains('ROGUE_KEY_ALIAS'));
      expect(gradle, contains('signingConfigs'));
      expect(gradle, contains('create("release")'));
      expect(
        gradle,
        contains('signingConfig = signingConfigs.getByName("release")'),
      );
      expect(
        gradle,
        contains('applicationId = "io.github.sarahrogue81.rogue_browser"'),
      );
      expect(gradle, contains('applicationIdSuffix = ".debug"'));

      expect(
        mainStrings,
        contains('<string name="app_name">Rogue Browser</string>'),
      );
      expect(
        debugStrings,
        contains('<string name="app_name">Rogue Browser (Debug)</string>'),
      );
    });

    test('T1-A1-03 (F1.6, F1.7): AndroidManifest.xml configures resizeableActivity, PiP, configChanges, HTTP/HTTPS intents, and PwaActivity', () {
      final manifest = File(
        '${root.path}/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      for (final perm in const <String>[
        'android.permission.INTERNET',
        'android.permission.ACCESS_NETWORK_STATE',
        'android.permission.CAMERA',
        'android.permission.RECORD_AUDIO',
        'android.permission.MODIFY_AUDIO_SETTINGS',
        'android.permission.FOREGROUND_SERVICE',
        'android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK',
        'android.permission.POST_NOTIFICATIONS',
      ]) {
        expect(manifest, contains(perm));
      }

      final mainActivityBlock = _extractActivityBlock(
        manifest,
        '.MainActivity',
      );
      _expectActivityWindowAndConfigFlags(mainActivityBlock, '.MainActivity');
      expect(mainActivityBlock, contains('android.intent.action.MAIN'));
      expect(mainActivityBlock, contains('android.intent.category.LAUNCHER'));
      expect(mainActivityBlock, contains('android.intent.action.VIEW'));
      expect(mainActivityBlock, contains('android.intent.category.DEFAULT'));
      expect(mainActivityBlock, contains('android.intent.category.BROWSABLE'));
      expect(mainActivityBlock, contains('android:scheme="http"'));
      expect(mainActivityBlock, contains('android:scheme="https"'));

      final pwaActivityBlock = _extractActivityBlock(manifest, '.PwaActivity');
      _expectActivityWindowAndConfigFlags(pwaActivityBlock, '.PwaActivity');
      expect(
        pwaActivityBlock,
        contains('android:documentLaunchMode="intoExisting"'),
      );
      expect(pwaActivityBlock, contains('android:taskAffinity=""'));
    });

    test('T1-A1-04 (F1.8): .github/workflows contains solely release.yml uploading raw Rogue-Browser-release.apk to latest', () {
      final workflowsDir = Directory('${root.path}/.github/workflows');
      expect(workflowsDir.existsSync(), isTrue);

      final workflowFiles = workflowsDir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toList();
      expect(workflowFiles, equals(const <String>['release.yml']));

      final releaseYml = File('${workflowsDir.path}/release.yml')
          .readAsStringSync();
      expect(releaseYml, contains("java-version: '21'"));
      expect(releaseYml, contains('platforms;android-37.0'));
      expect(releaseYml, contains('build-tools;37.0.0'));
      expect(releaseYml, contains("flutter-version: '3.50.1'"));
      expect(releaseYml, contains('flutter analyze'));
      expect(releaseYml, contains('flutter test'));
      expect(releaseYml, contains('flutter build apk --release'));
      expect(releaseYml, contains('softprops/action-gh-release'));
      expect(releaseYml, contains('tag_name: latest'));
      expect(
        releaseYml,
        contains('build/app/outputs/flutter-apk/Rogue-Browser-release.apk'),
      );
      expect(releaseYml.contains('.zip'), isFalse);
    });

    test('T1-A1-05 (F1.1, F6.1, F6.2, F6.3): pubspec.yaml, entrypoints, Kotlin classes, and built dual fat APKs match spec', () {
      final pubspec = File('${root.path}/pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('sdk: ^3.14.0'));
      expect(pubspec, contains('material_ui:'));
      expect(pubspec, contains('archive:'));
      expect(pubspec, contains('qr:'));
      expect(pubspec, contains('path:'));
      expect(pubspec, contains('cupertino_icons:'));

      final mainDart = File('${root.path}/lib/main.dart').readAsStringSync();
      expect(mainDart, contains('class RogueBrowserApp'));
      expect(mainDart, contains('class RoguePwaApp'));
      expect(mainDart, contains("@pragma('vm:entry-point')"));
      expect(mainDart, contains('void pwaMain(List<String> args)'));
      expect(const RogueBrowserApp(), isA<Widget>());
      expect(
        const RoguePwaApp(
          appId: 'check',
          initialUrl: 'https://sarah-rogue.me',
          title: 'Check',
          profileId: 'default',
        ),
        isA<Widget>(),
      );

      const kotlinBase =
          'android/app/src/main/kotlin/io/github/sarahrogue81/rogue_browser';
      final mainActivity = File('${root.path}/$kotlinBase/MainActivity.kt');
      expect(mainActivity.existsSync(), isTrue);

      final pwaActivity = File('${root.path}/$kotlinBase/PwaActivity.kt');
      final pluginKt = File('${root.path}/$kotlinBase/RogueBrowserPlugin.kt');
      if (verifyApks || pwaActivity.existsSync() || pluginKt.existsSync()) {
        expect(pwaActivity.existsSync(), isTrue);
        expect(pluginKt.existsSync(), isTrue);
      }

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
          final archive = ZipDecoder().decodeBytes(apk.readAsBytesSync());
          final entryNames = archive.files.map((f) => f.name).toSet();
          expect(entryNames, contains('AndroidManifest.xml'));
          expect(entryNames, contains('lib/arm64-v8a/libflutter.so'));
          expect(entryNames, contains('lib/x86_64/libflutter.so'));
          expect(
            entryNames.any((n) => n.startsWith('lib/armeabi-v7a/')),
            isFalse,
            reason: 'Unexpected 32-bit armeabi-v7a ABI in ${apk.path}',
          );
          expect(
            entryNames.any((n) => n.startsWith('lib/x86/')),
            isFalse,
            reason: 'Unexpected 32-bit x86 ABI in ${apk.path}',
          );
        }

        final aapt2Path = _resolveBuildToolPath('aapt2', root);
        if (verifyApks || aapt2Path != null) {
          expect(
            aapt2Path,
            isNotNull,
            reason: 'aapt2 not found in PATH or Android SDK build-tools',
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
          final debugOut = debugBadging.stdout.toString();
          expect(
            debugOut,
            contains("name='io.github.sarahrogue81.rogue_browser.debug'"),
          );
          expect(debugOut, contains("minSdkVersion:'37'"));
          expect(debugOut, contains("targetSdkVersion:'37'"));
          expect(
            debugOut,
            contains("application-label:'Rogue Browser (Debug)'"),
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
          final releaseOut = releaseBadging.stdout.toString();
          expect(
            releaseOut,
            contains("name='io.github.sarahrogue81.rogue_browser'"),
          );
          expect(releaseOut, contains("minSdkVersion:'37'"));
          expect(releaseOut, contains("targetSdkVersion:'37'"));
          expect(releaseOut, contains("application-label:'Rogue Browser'"));
        }

        final apksignerPath = _resolveBuildToolPath('apksigner', root);
        if (verifyApks || apksignerPath != null) {
          expect(
            apksignerPath,
            isNotNull,
            reason: 'apksigner not found in PATH or Android SDK build-tools',
          );
          final apksignerResult = Process.runSync(apksignerPath!, <String>[
            'verify',
            '--verbose',
            releaseApk.path,
          ]);
          expect(
            apksignerResult.exitCode,
            equals(0),
            reason: '${apksignerResult.stdout}\n${apksignerResult.stderr}',
          );
        }
      }
    });
  });
}
