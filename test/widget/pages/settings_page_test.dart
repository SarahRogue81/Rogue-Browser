import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/download_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/pages/settings_page.dart';
import 'package:rogue_browser/src/routing/internal_url_router.dart';

class _FakeSettingsDownloadPort implements DownloadPlatformPort {
  SafTreeSelection? nextSelection = const SafTreeSelection(
    treeUri: 'content://com.android.externalstorage/tree/primary%3ACustom',
    displayName: 'Internal storage/Custom',
  );
  Future<SafTreeSelection?> Function()? pickOverride;
  int pickCalls = 0;

  @override
  Stream<DownloadPlatformEvent> get events => const Stream.empty();

  @override
  Future<SafTreeSelection?> pickDownloadTreeUri() async {
    pickCalls += 1;
    if (pickOverride != null) {
      return pickOverride!();
    }
    return nextSelection;
  }

  @override
  Future<void> cancelDownload(String downloadId) async {}

  @override
  Future<SafTreeSelection?> getPersistedTreeUri() async => null;

  @override
  Future<bool> openUri(String uri) async => true;

  @override
  Future<String?> pickSaveFileUri({
    required String suggestedFileName,
    required String mimeType,
  }) async => null;

  @override
  Future<String?> saveBytesToSaf({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<String?> saveLocalFileToSaf({
    required String localPath,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
  }) async => null;

  @override
  Future<DownloadItem> startDownload({
    required String downloadId,
    required String profileId,
    required String url,
    required String fileName,
    required String mimeType,
    String? treeUri,
    String? targetFileUri,
    Map<String, String>? headers,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  testWidgets('downloads section shows default switches, location, and SAF picker update', (
    tester,
  ) async {
    final downloadPort = _FakeSettingsDownloadPort();
    var currentSettings = const AppSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              downloadPort: downloadPort,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );

    expect(find.byKey(AppKeys.settingsPage), findsOneWidget);
    expect(find.byKey(AppKeys.settingsDownloadsLocationText), findsOneWidget);
    expect(find.text('Default Downloads folder'), findsOneWidget);

    final askSwitch = tester.widget<SwitchListTile>(
      find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch),
    );
    expect(askSwitch.value, isFalse);

    final showDoneSwitch = tester.widget<SwitchListTile>(
      find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch),
    );
    expect(showDoneSwitch.value, isTrue);

    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pumpAndSettle();

    expect(downloadPort.pickCalls, 1);
    expect(currentSettings.downloadDisplayPath, 'Internal storage/Custom');
    expect(find.text('Internal storage/Custom'), findsOneWidget);

    await tester.tap(find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch));
    await tester.pump();
    expect(currentSettings.askBeforeDownloading, isTrue);

    await tester.tap(find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch));
    await tester.pump();
    expect(currentSettings.showDownloadsWhenDone, isFalse);
  });

  testWidgets('settings nav keys are unique at narrow and wide widths and switch sections cleanly', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;

    var currentSettings = const AppSettings();
    final sections = <SettingsSection>[];

    for (final size in <Size>[const Size(320, 640), const Size(1024, 768)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return SettingsPage(
                settings: currentSettings,
                onSectionChanged: sections.add,
                onUpdateSettings: (updated) {
                  setState(() => currentSettings = updated);
                },
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exactly 1 mounted widget per settingsNav* key.
      expect(find.byKey(AppKeys.settingsNavDownloads), findsOneWidget);
      expect(find.byKey(AppKeys.settingsNavAppearance), findsOneWidget);
      expect(find.byKey(AppKeys.settingsNavSearch), findsOneWidget);
      expect(find.byKey(AppKeys.settingsNavStartup), findsOneWidget);
      expect(find.byKey(AppKeys.settingsNavPrivacy), findsOneWidget);
      expect(find.byKey(AppKeys.settingsNavAbout), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    // Appearance controls
    await tester.tap(find.byKey(AppKeys.settingsNavAppearance));
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.settingsThemeModeSelector), findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(currentSettings.themeMode, AppThemeMode.dark);

    await tester.tap(find.byKey(AppKeys.settingsBookmarksBarSwitch));
    await tester.pump();
    expect(currentSettings.showBookmarksBar, isFalse);

    await tester.tap(find.byKey(AppKeys.settingsDesktopUaSwitch));
    await tester.pump();
    expect(currentSettings.desktopUserAgent, isFalse);

    // Search engine selector
    await tester.tap(find.byKey(AppKeys.settingsNavSearch));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DuckDuckGo').last);
    await tester.pumpAndSettle();
    expect(currentSettings.defaultSearchEngineName, 'DuckDuckGo');
    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://duckduckgo.com/?q={query}',
    );
  });

  testWidgets('unmounting SettingsPage during pending SAF picker does not throw or update settings', (
    tester,
  ) async {
    final completer = Completer<SafTreeSelection?>();
    final downloadPort = _FakeSettingsDownloadPort()
      ..pickOverride = () => completer.future;
    var updateCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          settings: const AppSettings(),
          downloadPort: downloadPort,
          onUpdateSettings: (_) {
            updateCalls += 1;
          },
        ),
      ),
    );

    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pump();
    expect(downloadPort.pickCalls, 1);

    // Unmount SettingsPage while SAF picker future is still pending.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpAndSettle();

    completer.complete(
      const SafTreeSelection(
        treeUri: 'content://com.android.externalstorage/tree/primary%3ALate',
        displayName: 'Late',
      ),
    );
    await tester.pumpAndSettle();

    expect(updateCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Custom search engine selection persists without snapping back and saves custom URL', (
    tester,
  ) async {
    var currentSettings = const AppSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.search,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Select 'Custom' while URL still equals Google's default template.
    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Custom');
    final dropdownAfterCustom = tester.widget<DropdownButton<String>>(
      find.byKey(AppKeys.settingsSearchEngineSelector),
    );
    expect(dropdownAfterCustom.value, 'Custom');

    // Edit custom URL template and confirm immediate persistence + Apply button.
    await tester.enterText(
      find.byType(TextField),
      'https://kagi.com/search?q={query}',
    );
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://kagi.com/search?q={query}',
    );

    // Explicit submit / Apply with custom template without {query} also persists.
    await tester.enterText(
      find.byType(TextField),
      'https://search.example.org/?term=',
    );
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://search.example.org/?term=',
    );

    // Switching back to a preset restores the preset name and URL.
    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google').last);
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Google');
    expect(currentSettings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
  });

  testWidgets('Custom search URL rejects invalid and non-http(s) templates on Apply and submit with inline error', (
    tester,
  ) async {
    var currentSettings = const AppSettings(
      defaultSearchEngineName: 'Custom',
      defaultSearchEngineUrl: 'https://initial.example/search?q={query}',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.search,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Invalid URL via Apply button must not persist and must surface errorText.
    await tester.enterText(find.byType(TextField), 'not a url');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://initial.example/search?q={query}',
    );
    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsOneWidget,
    );

    // Unsafe javascript: scheme via keyboard Done (onSubmitted) must not persist.
    await tester.enterText(find.byType(TextField), 'javascript:alert(1)');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://initial.example/search?q={query}',
    );
    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsOneWidget,
    );

    // Submitting a valid https:// template clears the error and persists.
    await tester.enterText(
      find.byType(TextField),
      'https://valid.example/search?q={query}',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://valid.example/search?q={query}',
    );
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsNothing,
    );
  });

  testWidgets('Custom search URL rejects internal whitespace while tolerating trimmed leading/trailing whitespace', (
    tester,
  ) async {
    const initialUrl = 'https://initial.example/search?q={query}';
    var currentSettings = const AppSettings(
      defaultSearchEngineName: 'Custom',
      defaultSearchEngineUrl: initialUrl,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.search,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    const invalidInputs = <String>[
      'http://exa mple.com',
      'https://not a url',
      'http://foo\tbar.com',
      'https://sarah-rogue.me/search?q={query} extra',
    ];

    for (final invalid in invalidInputs) {
      // onChanged
      await tester.enterText(find.byType(TextField), invalid);
      await tester.pump();
      expect(
        currentSettings.defaultSearchEngineUrl,
        initialUrl,
        reason: 'onChanged must not persist "$invalid"',
      );
      expect(
        find.text('Enter a valid http:// or https:// URL template'),
        findsOneWidget,
        reason: 'onChanged must show error for "$invalid"',
      );

      // Apply button
      await tester.tap(find.text('Apply'));
      await tester.pump();
      expect(
        currentSettings.defaultSearchEngineUrl,
        initialUrl,
        reason: 'Apply must not persist "$invalid"',
      );
      expect(
        find.text('Enter a valid http:// or https:// URL template'),
        findsOneWidget,
        reason: 'Apply must show error for "$invalid"',
      );

      // onSubmitted
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(
        currentSettings.defaultSearchEngineUrl,
        initialUrl,
        reason: 'onSubmitted must not persist "$invalid"',
      );
      expect(
        find.text('Enter a valid http:// or https:// URL template'),
        findsOneWidget,
        reason: 'onSubmitted must show error for "$invalid"',
      );
    }

    // Leading/trailing whitespace around a valid URL is trimmed and persisted.
    await tester.enterText(
      find.byType(TextField),
      '  https://kagi.com/search?q={query}  ',
    );
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://kagi.com/search?q={query}',
    );
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsNothing,
    );
  });

  testWidgets('Downloads settings section renders without overflow at 240x320', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(240, 320);

    final downloadPort = _FakeSettingsDownloadPort();
    var currentSettings = const AppSettings(
      downloadDisplayPath:
          'Internal storage/Documents/Very/Long/Download/Folder/Path',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              downloadPort: downloadPort,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(AppKeys.settingsDownloadsLocationText), findsOneWidget);
    expect(find.byKey(AppKeys.settingsDownloadsChangeButton), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(AppKeys.settingsDownloadsChangeButton),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pumpAndSettle();
    expect(downloadPort.pickCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Custom search URL rejects Unicode/invisible whitespace and malformed authorities while accepting valid URLs', (
    tester,
  ) async {
    const initialUrl = 'https://initial.example/search?q={query}';
    var currentSettings = const AppSettings(
      defaultSearchEngineName: 'Custom',
      defaultSearchEngineUrl: initialUrl,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.search,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    const invalidInputs = <String>[
      'https://exa\u00A0mple.com/?q={query}',
      'https://exa\u2003mple.com/?q={query}',
      'https://exa\u3000mple.com/?q={query}',
      'https://exa\u200Bmple.com/?q={query}',
      'https://exa\u0085mple.com/?q={query}',
      'http://:8080',
      'http://user@',
      'http://user@:8080',
      'http://sarah-rogue.me:notaport',
      'http://sarah-rogue.me:0',
      'http://sarah-rogue.me:99999',
      'http://sarah-rogue.me:',
      'http://[]',
      'http://[not-ipv6]',
      'http://exa%20mple.com',
      'http://..',
      'http://-bad.com',
      'https://not',
    ];

    for (final invalid in invalidInputs) {
      await tester.enterText(find.byType(TextField), invalid);
      await tester.pump();
      expect(
        currentSettings.defaultSearchEngineUrl,
        initialUrl,
        reason: 'Must reject "$invalid"',
      );
      expect(
        find.text('Enter a valid http:// or https:// URL template'),
        findsOneWidget,
        reason: 'Must show inline error for "$invalid"',
      );
    }

    const validInputs = <String>[
      'https://kagi.com/search?q={query}',
      'http://localhost:8080/?q={query}',
      'http://127.0.0.1:8080/?q={query}',
      'http://[::1]:8080/?q={query}',
    ];

    for (final valid in validInputs) {
      await tester.enterText(find.byType(TextField), valid);
      await tester.pump();
      expect(
        currentSettings.defaultSearchEngineUrl,
        valid,
        reason: 'Must accept "$valid"',
      );
      expect(
        find.text('Enter a valid http:// or https:// URL template'),
        findsNothing,
        reason: 'Must clear error for "$valid"',
      );
    }
  });

  testWidgets('Custom <-> preset dropdown transitions preserve invalid text and keep Custom when URL matches preset', (
    tester,
  ) async {
    var currentSettings = const AppSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.search,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Enter invalid text while Google is selected.
    await tester.enterText(find.byType(TextField), 'http://-bad.com');
    await tester.pump();
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsOneWidget,
    );

    // Switching dropdown to Custom keeps the existing valid URL in settings
    // and keeps the invalid text visible with error in the TextField.
    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom').last);
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Custom');
    expect(currentSettings.defaultSearchEngineUrl, kDefaultSearchEngineUrl);
    expect(
      tester.widget<DropdownButton<String>>(
        find.byKey(AppKeys.settingsSearchEngineSelector),
      ).value,
      'Custom',
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'http://-bad.com',
    );

    // Selecting Bing clears error and sets Bing template.
    await tester.tap(find.byKey(AppKeys.settingsSearchEngineSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bing').last);
    await tester.pumpAndSettle();

    expect(currentSettings.defaultSearchEngineName, 'Bing');
    expect(
      currentSettings.defaultSearchEngineUrl,
      'https://www.bing.com/search?q={query}',
    );
    expect(
      find.text('Enter a valid http:// or https:// URL template'),
      findsNothing,
    );
  });

  testWidgets('same-frame rapid consecutive toggles in SettingsPage do not clobber each other', (
    tester,
  ) async {
    final updates = <AppSettings>[];
    // Intentionally do NOT call setState synchronously so widget.settings stays stale.
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          settings: const AppSettings(),
          onUpdateSettings: updates.add,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(AppKeys.settingsAskBeforeDownloadingSwitch));
    await tester.tap(find.byKey(AppKeys.settingsShowDownloadsWhenDoneSwitch));
    await tester.pump();

    expect(updates.length, 2);
    expect(updates.last.askBeforeDownloading, isTrue);
    expect(updates.last.showDownloadsWhenDone, isFalse);
  });

  testWidgets('SAF picker guards against double-taps and recovers from null and thrown exceptions', (
    tester,
  ) async {
    final firstCompleter = Completer<SafTreeSelection?>();
    final downloadPort = _FakeSettingsDownloadPort()
      ..pickOverride = () => firstCompleter.future;
    var currentSettings = const AppSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              downloadPort: downloadPort,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );

    // Rapid double-tap while first picker future is pending -> only 1 call.
    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pump();
    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton), warnIfMissed: false);
    await tester.pump();
    expect(downloadPort.pickCalls, 1);

    // Complete with null (user cancelled).
    firstCompleter.complete(null);
    await tester.pumpAndSettle();
    expect(currentSettings.downloadTreeUri, isNull);

    // Next tap throws exception; button must recover and stay responsive.
    downloadPort.pickOverride = () async => throw StateError('SAF unavailable');
    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pumpAndSettle();
    expect(downloadPort.pickCalls, 2);
    expect(tester.takeException(), isNull);

    // Subsequent tap succeeds.
    downloadPort.pickOverride = () async => const SafTreeSelection(
      treeUri: 'content://tree/recovered',
      displayName: 'Recovered',
    );
    await tester.tap(find.byKey(AppKeys.settingsDownloadsChangeButton));
    await tester.pumpAndSettle();
    expect(downloadPort.pickCalls, 3);
    expect(currentSettings.downloadDisplayPath, 'Recovered');
  });

  testWidgets('On startup chooses as Chrome does and keeps a list of pages', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 768);
    var currentSettings = const AppSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.startup,
              currentPages: () => <String>[
                'https://sarah-rogue.me/',
                'https://sarah-rogue.me/about/',
              ],
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Settings carries Rogue Browser's icon, as Chrome's carries its own.
    expect(find.byIcon(Icons.public), findsOneWidget);
    expect(find.text('Open the new tab page'), findsOneWidget);
    expect(find.byKey(AppKeys.settingsStartupAddPage), findsNothing);

    await tester.tap(find.text('Continue where you left off'));
    await tester.pump();
    expect(currentSettings.startupMode, StartupMode.continueWhereLeftOff);

    await tester.tap(find.text('Open a specific page or set of pages'));
    await tester.pumpAndSettle();
    expect(currentSettings.startupMode, StartupMode.specificPages);

    // A bare host is fixed up; something that isn't a page can't be added.
    await tester.tap(find.byKey(AppKeys.settingsStartupAddPage));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a page');
    await tester.pump();
    expect(find.text('Enter a valid URL'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'sarah-rogue.me');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(currentSettings.startupPages, <String>['https://sarah-rogue.me/']);

    await tester.tap(find.byKey(AppKeys.settingsStartupUseCurrent));
    await tester.pumpAndSettle();
    expect(currentSettings.startupPages, <String>[
      'https://sarah-rogue.me/',
      'https://sarah-rogue.me/about/',
    ]);

    await tester.tap(find.byTooltip('More actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(currentSettings.startupPages, <String>[
      'https://sarah-rogue.me/about/',
    ]);
    expect(tester.takeException(), isNull);
  });


  testWidgets('Privacy and About sections render details and invoke onClearHistory', (
    tester,
  ) async {
    var cleared = false;
    var currentSettings = const AppSettings(
      customUserAgent: 'CustomRogueUA/2.0',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return SettingsPage(
              settings: currentSettings,
              initialSection: SettingsSection.privacy,
              appVersion: '2.4.0',
              onClearHistory: () => cleared = true,
              onUpdateSettings: (updated) {
                setState(() => currentSettings = updated);
              },
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Block third-party cookies'));
    await tester.pump();
    expect(currentSettings.blockThirdPartyCookies, isTrue);

    await tester.tap(find.text('Clear browsing history'));
    await tester.pump();
    expect(cleared, isTrue);

    await tester.tap(find.byKey(AppKeys.settingsNavAbout));
    await tester.pumpAndSettle();
    expect(find.text('Version 2.4.0'), findsOneWidget);
    expect(find.text('CustomRogueUA/2.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('didUpdateWidget syncs genuine external search URL changes and preserves input when onUpdateSettings is a no-op', (
    tester,
  ) async {
    var settings = const AppSettings();
    late void Function(VoidCallback) outerSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return SettingsPage(
              settings: settings,
              initialSection: SettingsSection.search,
              // Intentionally does NOT update `settings` synchronously.
              onUpdateSettings: (_) {},
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // User types a valid URL; widget.settings.defaultSearchEngineUrl stays Google.
    await tester.enterText(find.byType(TextField), 'http://localhost');
    await tester.pump();

    // Unrelated rebuild with unchanged defaultSearchEngineUrl preserves user input.
    outerSetState(() {
      settings = settings.copyWith(askBeforeDownloading: true);
    });
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'http://localhost',
    );

    // Genuine external search URL change syncs the TextField.
    outerSetState(() {
      settings = settings.copyWith(
        defaultSearchEngineName: 'DuckDuckGo',
        defaultSearchEngineUrl: 'https://duckduckgo.com/?q={query}',
      );
    });
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'https://duckduckgo.com/?q={query}',
    );
  });
}
