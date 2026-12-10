import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/extensions/extension_error_log.dart';
import 'package:rogue_browser/src/pages/extensions_page.dart';

class _FakeExtensionService implements ExtensionServicePort {
  _FakeExtensionService(List<ExtensionRecord> initial)
    : _records = List<ExtensionRecord>.from(initial);

  final StreamController<List<ExtensionRecord>> _controller =
      StreamController<List<ExtensionRecord>>.broadcast();
  final List<ExtensionRecord> _records;
  int uninstallCalls = 0;
  Future<void> Function(String extensionId)? uninstallOverride;

  @override
  Stream<List<ExtensionRecord>> get extensionsStream => _controller.stream;

  @override
  List<ExtensionRecord> get installedExtensions =>
      List<ExtensionRecord>.unmodifiable(_records);

  void _emit() => _controller.add(installedExtensions);

  void emitError(Object error) => _controller.addError(error);

  @override
  Future<void> setEnabled({
    required String extensionId,
    required String profileId,
    required bool enabled,
  }) async {
    final idx = _records.indexWhere((e) => e.id == extensionId);
    if (idx < 0) return;
    final map = Map<String, bool>.from(_records[idx].enabledByProfile);
    map[profileId] = enabled;
    _records[idx] = _records[idx].copyWith(enabledByProfile: map);
    _emit();
  }

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async {
    final idx = _records.indexWhere((e) => e.id == extensionId);
    if (idx < 0) return;
    final map = Map<String, bool>.from(_records[idx].pinnedByProfile);
    map[profileId] = pinned;
    _records[idx] = _records[idx].copyWith(pinnedByProfile: map);
    _emit();
  }

  @override
  Future<void> setFullAccess({
    required String extensionId,
    required String profileId,
    required bool fullAccess,
  }) async {
    final idx = _records.indexWhere((e) => e.id == extensionId);
    if (idx < 0) return;
    final map = Map<String, bool>.from(_records[idx].fullAccessByProfile);
    map[profileId] = fullAccess;
    _records[idx] = _records[idx].copyWith(fullAccessByProfile: map);
    _emit();
  }

  @override
  Future<void> uninstall(String extensionId) async {
    uninstallCalls += 1;
    if (uninstallOverride != null) {
      await uninstallOverride!(extensionId);
      return;
    }
    _records.removeWhere((e) => e.id == extensionId);
    _emit();
  }

  @override
  List<ExtensionRecord> getActiveExtensions({
    required String profileId,
    String? url,
  }) => const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getFullAccessExtensions(String profileId) =>
      const <ExtensionRecord>[];

  @override
  List<ExtensionRecord> getPinnedExtensions(String profileId) =>
      const <ExtensionRecord>[];

  @override
  Future<dynamic> handleJsApiCall({
    required String extensionId,
    required String profileId,
    required String namespace,
    required String method,
    Map<String, dynamic> args = const <String, dynamic>{},
    String? callerUrl,
    String? callerTabId,
    int callerFrameId = 0,
  }) async => null;

  @override
  Future<void> initialize() async {}

  @override
  Future<ExtensionInstallResult> installFromCrxBytes(
    Uint8List crxBytes, {
    String? extensionIdHint,
    String? profileId,
  }) async => const ExtensionInstallResult(success: false);

  @override
  Future<ExtensionInstallResult> installFromCws({
    required String extensionId,
    String? crxUrl,
    String? profileId,
    String? approvedManifestJson,
  }) async => const ExtensionInstallResult(success: false);

  @override
  String? resolveExtensionAssetUrl(String extensionId, String relativePath) =>
      null;

  @override
  Future<void> syncNative(String profileId) async {}

  Future<void> dispose() => _controller.close();

  final List<(SiteAccess, List<String>?)> siteAccessCalls =
      <(SiteAccess, List<String>?)>[];
  bool pinNew = true;
  bool devMode = false;

  @override
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  }) async {
    siteAccessCalls.add((access, allowedSites));
    final idx = _records.indexWhere((e) => e.id == extensionId);
    final r = _records[idx];
    _records[idx] = r.copyWith(
      fullAccessByProfile: <String, bool>{
        ...r.fullAccessByProfile,
        profileId: access == SiteAccess.onAllSites,
      },
      grantedHostsByProfile: <String, List<String>>{
        ...r.grantedHostsByProfile,
        profileId: access == SiteAccess.onSpecificSites
            ? (allowedSites ?? r.allowedSitesFor(profileId))
            : const <String>[],
      },
    );
    _emit();
  }

  @override
  bool pinNewExtensionsFor(String profileId) => pinNew;

  @override
  Future<void> setPinNewExtensions(String profileId, bool value) async {
    pinNew = value;
    _emit();
  }

  @override
  bool developerModeFor(String profileId) => devMode;

  @override
  Future<void> setDeveloperMode(String profileId, bool value) async {
    devMode = value;
    _emit();
  }
}

ExtensionRecord _record({
  String id = 'abcdefghijklmnopabcdefghijklmnop',
  String name = 'Sample Blocker',
  List<String> hosts = const <String>['https://sarah-rogue.me/*'],
  String description = 'Blocks samples',
}) => ExtensionRecord(
  id: id,
  name: name,
  version: '1.2.3',
  description: description,
  manifestVersion: 3,
  installPath: '',
  hostPermissions: hosts,
  permissions: const <String>['storage', 'tabs'],
  enabledByProfile: const <String, bool>{'p1': true},
  installedAt: DateTime.utc(2026),
);

Future<List<String>> _pump(
  WidgetTester tester,
  _FakeExtensionService? service, {
  Size size = const Size(1280, 900),
  String subpath = '',
  String? detailsId,
  String? errorsId,
  ExtensionErrorLog? errorLog,
  List<String>? newTabs,
}) async {
  final navigated = <String>[];
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: ExtensionsPage(
        profileId: 'p1',
        extensionService: service,
        subpath: subpath,
        detailsId: detailsId,
        errorsId: errorsId,
        errorLog: errorLog,
        onNavigate: navigated.add,
        onOpenNewTab: newTabs?.add,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return navigated;
}

void main() {
  testWidgets(
    'lays out like Chromium: toolbar, sidebar, All extensions, cards',
    (tester) async {
      final service = _FakeExtensionService(<ExtensionRecord>[_record()]);
      final newTabs = <String>[];
      final navigated = await _pump(tester, service, newTabs: newTabs);

      expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
      expect(find.text('Extensions'), findsOneWidget);
      expect(find.text('Search extensions'), findsOneWidget);
      expect(find.text('Developer mode'), findsOneWidget);
      expect(find.text('My extensions'), findsOneWidget);
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      expect(find.text('All extensions'), findsOneWidget);
      expect(find.text('Pin new extensions to toolbar'), findsOneWidget);
      expect(find.text('Sample Blocker'), findsOneWidget);
      expect(find.text('Blocks samples'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      // Gone, as in Chromium.
      expect(find.text('Allow full access on all sites'), findsNothing);
      // The ID only in developer mode.
      expect(find.textContaining('ID: '), findsNothing);
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('rb_ext_developer_mode')))
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('rb_ext_pin_new_switch')))
            .value,
        isTrue,
      );

      await tester.tap(find.byKey(const Key('rb_ext_developer_mode')));
      await tester.pumpAndSettle();
      expect(service.devMode, isTrue);
      expect(find.textContaining('ID: abcdefghij'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);

      await tester.tap(find.byKey(const Key('rb_ext_pin_new_switch')));
      await tester.pumpAndSettle();
      expect(service.pinNew, isFalse);

      await tester.tap(
        find.byKey(
          const Key('rb_ext_enabled_abcdefghijklmnopabcdefghijklmnop'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.installedExtensions.single.isEnabledFor('p1'), isFalse);

      await tester.tap(find.text('Details'));
      expect(
        navigated.last,
        'rb://extensions?id=abcdefghijklmnopabcdefghijklmnop',
      );
      await tester.tap(find.text('Keyboard shortcuts'));
      expect(navigated.last, 'rb://extensions/shortcuts');

      await tester.tap(find.byKey(const Key('rb_ext_sidebar_webstore')));
      expect(
        newTabs.single,
        startsWith(
          'https://chromewebstore.google.com/category/extensions?utm_source=ext_sidebar&hl=',
        ),
      );

      await tester.enterText(
        find.byKey(const Key('rb_ext_search')),
        'nothing like it',
      );
      await tester.pumpAndSettle();
      expect(find.text('No search results found'), findsOneWidget);
      await service.dispose();
    },
  );

  testWidgets('Remove asks first, as Chrome does', (tester) async {
    final service = _FakeExtensionService(<ExtensionRecord>[_record()]);
    await _pump(tester, service);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove "Sample Blocker"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.uninstallCalls, 0);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rb_ext_remove_confirm')));
    await tester.pumpAndSettle();
    expect(service.uninstallCalls, 1);
    expect(
      find.textContaining('Find extensions and themes in the'),
      findsOneWidget,
    );
    expect(find.text('Sample Blocker'), findsNothing);
    await service.dispose();
  });

  testWidgets('details page: header, sections and site access', (tester) async {
    final service = _FakeExtensionService(<ExtensionRecord>[
      _record(hosts: const <String>['<all_urls>']),
    ]);
    final newTabs = <String>[];
    final navigated = await _pump(
      tester,
      service,
      detailsId: 'abcdefghijklmnopabcdefghijklmnop',
      newTabs: newTabs,
    );
    expect(find.byKey(const Key('rb_ext_details')), findsOneWidget);
    for (final label in <String>[
      'Description',
      'Version',
      'Size',
      'Permissions',
      'Site access',
      'Pin to toolbar',
      'View in Chrome Web Store',
      'Source',
      'Remove extension',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('On'), findsOneWidget);
    expect(find.text('1.2.3'), findsOneWidget);
    expect(find.text('• Read your browsing history'), findsOneWidget);
    expect(find.text('On all sites'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rb_ext_site_access')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('On specific sites').last);
    await tester.pumpAndSettle();
    // No sites yet: it asks for one before switching.
    expect(service.siteAccessCalls, isEmpty);
    await tester.enterText(
      find.byKey(const Key('rb_ext_add_site_field')),
      'sarah-rogue.me',
    );
    await tester.tap(find.byKey(const Key('rb_ext_add_site_confirm')));
    await tester.pumpAndSettle();
    expect(service.siteAccessCalls.last.$1, SiteAccess.onSpecificSites);
    expect(service.siteAccessCalls.last.$2, <String>['https://sarah-rogue.me/*']);
    expect(find.text('Add a new page'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rb_ext_add_site')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('rb_ext_add_site_field')),
      'www.example.org',
    );
    await tester.tap(find.byKey(const Key('rb_ext_add_site_confirm')));
    await tester.pumpAndSettle();
    expect(
      service.siteAccessCalls.last.$2,
      contains('https://www.example.org/*'),
    );
    expect(find.text('https://www.example.org/*'), findsOneWidget);

    await tester.tap(find.text('View in Chrome Web Store'));
    expect(
      newTabs.single,
      'https://chromewebstore.google.com/detail/abcdefghijklmnopabcdefghijklmnop',
    );

    await tester.tap(find.byKey(const Key('rb_ext_details_back')));
    expect(navigated.last, 'rb://extensions');
    await service.dispose();
  });

  testWidgets(
    'site access offers "On all sites" only to extensions asking for it',
    (tester) async {
      final service = _FakeExtensionService(<ExtensionRecord>[_record()]);
      await _pump(
        tester,
        service,
        detailsId: 'abcdefghijklmnopabcdefghijklmnop',
      );
      await tester.tap(find.byKey(const Key('rb_ext_site_access')));
      await tester.pumpAndSettle();
      expect(find.text('On all sites'), findsNothing);
      expect(find.text('On click'), findsWidgets);
      await service.dispose();
    },
  );

  testWidgets('Developer mode shows Errors, as Chrome does', (tester) async {
    const id = 'abcdefghijklmnopabcdefghijklmnop';
    final service = _FakeExtensionService(<ExtensionRecord>[_record()]);
    final log = ExtensionErrorLog();
    addTearDown(log.dispose);
    service.devMode = true;
    final navigated = await _pump(tester, service, errorLog: log);
    // None yet: no button.
    expect(find.byKey(const Key('rb_ext_errors_$id')), findsNothing);

    log.add(
      id,
      ExtensionError(
        message: 'Uncaught TypeError: x is not a function',
        context: 'chrome-extension://$id/_generated_background_page.html',
        source: 'chrome-extension://$id/bg.js',
        line: 7,
        time: DateTime.utc(2026),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rb_ext_errors_$id')));
    expect(navigated.last, 'rb://extensions?errors=$id');

    await _pump(tester, service, errorLog: log, errorsId: id);
    expect(find.byKey(const Key('rb_ext_errors')), findsOneWidget);
    expect(find.text('Uncaught TypeError: x is not a function'), findsOneWidget);
    expect(
      find.text('Context: service worker\nchrome-extension://$id/bg.js:7'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('rb_ext_errors_clear')));
    await tester.pumpAndSettle();
    expect(find.text('No errors'), findsOneWidget);
    expect(log.errorsFor(id), isEmpty);

    // Without Developer mode, no button.
    service.devMode = false;
    log.add(
      id,
      ExtensionError(message: 'e', context: '', time: DateTime.utc(2026)),
    );
    await _pump(tester, service, errorLog: log);
    expect(find.byKey(const Key('rb_ext_errors_$id')), findsNothing);
    await service.dispose();
  });

  testWidgets('empty, error, null service and narrow screens', (tester) async {
    await _pump(tester, null, size: const Size(240, 400));
    expect(
      find.textContaining('Find extensions and themes in the'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    final service = _FakeExtensionService(<ExtensionRecord>[
      _record(name: 'A very long extension name ' * 4, description: 'x' * 400),
    ]);
    for (final size in const <Size>[
      Size(240, 400),
      Size(320, 480),
      Size(800, 600),
    ]) {
      await _pump(tester, service, size: size);
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await _pump(tester, service, size: const Size(320, 480));
    expect(find.byKey(const Key('rb_ext_sidebar_menu')), findsOneWidget);
    await _pump(
      tester,
      service,
      size: const Size(320, 480),
      detailsId: 'abcdefghijklmnopabcdefghijklmnop',
    );
    expect(tester.takeException(), isNull);

    service.emitError(StateError('boom'));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load extensions.'), findsOneWidget);
    await service.dispose();
  });
}
