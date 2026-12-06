import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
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

  @override
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  }) async {}

  @override
  bool pinNewExtensionsFor(String profileId) => true;

  @override
  Future<void> setPinNewExtensions(String profileId, bool value) async {}

  @override
  bool developerModeFor(String profileId) => false;

  @override
  Future<void> setDeveloperMode(String profileId, bool value) async {}
}

void main() {
  testWidgets('ExtensionsPage toggles enabled, full access, pinned, and removes extension', (
    tester,
  ) async {
    final service = _FakeExtensionService(<ExtensionRecord>[
      ExtensionRecord(
        id: 'ext_abc',
        name: 'Sample Blocker',
        version: '1.2.0',
        description: 'Blocks trackers',
        installPath: '/ext/ext_abc',
        hostPermissions: const <String>['https://example.com/*'],
        installedAt: DateTime.utc(2026, 5, 1),
      ),
    ]);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          profileId: 'default',
          extensionService: service,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(AppKeys.extensionsPage), findsOneWidget);
    expect(find.text('Sample Blocker'), findsOneWidget);
    expect(find.text('https://example.com/*'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(service.installedExtensions.first.isEnabledFor('default'), isFalse);

    await tester.tap(find.text('Allow full access on all sites'));
    await tester.pump();
    expect(
      service.installedExtensions.first.hasFullAccessFor('default'),
      isTrue,
    );

    await tester.tap(find.text('Pin to toolbar'));
    await tester.pump();
    expect(service.installedExtensions.first.isPinnedFor('default'), isTrue);

    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(service.installedExtensions, isEmpty);
    expect(
      find.text('No extensions installed. Install from Chrome Web Store.'),
      findsOneWidget,
    );
  });

  testWidgets('ExtensionsPage handles null service, <all_urls> full access, profile isolation, and 320x480 long text', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 480);

    // 1. Null service renders empty state safely.
    await tester.pumpWidget(
      const MaterialApp(
        home: ExtensionsPage(profileId: 'default'),
      ),
    );
    await tester.pump();
    expect(find.text('0 installed'), findsOneWidget);
    expect(
      find.text('No extensions installed. Install from Chrome Web Store.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 2. <all_urls> defaults fullAccess to true and isolates per profile.
    final service = _FakeExtensionService(<ExtensionRecord>[
      ExtensionRecord(
        id: 'ext_very_long_extension_identifier_1234567890',
        name: 'Very Long Extension Name That Should Ellipsize Cleanly At Narrow Widths',
        version: '3.1.4',
        description: 'Handles broad host permissions safely.',
        installPath: '/ext/long',
        hostPermissions: const <String>[
          '<all_urls>',
          'https://very.long.subdomain.example.com/with/a/deep/path/*',
        ],
        // Installed in both profiles; toggles must stay isolated.
        enabledByProfile: const <String, bool>{
          'profile_a': true,
          'profile_b': true,
        },
        installedAt: DateTime.utc(2026, 5, 1),
      ),
    ]);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          profileId: 'profile_a',
          extensionService: service,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final fullAccessSwitchA = tester.widget<SwitchListTile>(
      find.byType(SwitchListTile),
    );
    expect(fullAccessSwitchA.value, isTrue);

    // Disable on profile_a only.
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(service.installedExtensions.first.isEnabledFor('profile_a'), isFalse);
    expect(service.installedExtensions.first.isEnabledFor('profile_b'), isTrue);

    // Switching widget to profile_b shows enabled = true.
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          profileId: 'profile_b',
          extensionService: service,
        ),
      ),
    );
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
  });

  testWidgets('ExtensionsPage guards Remove against double-tap and handles stream errors', (
    tester,
  ) async {
    final uninstallCompleter = Completer<void>();
    final service = _FakeExtensionService(<ExtensionRecord>[
      ExtensionRecord(
        id: 'ext_slow',
        name: 'Slow Uninstall',
        version: '1.0.0',
        description: '',
        installPath: '/ext/slow',
        installedAt: DateTime.utc(2026, 5, 1),
      ),
    ])..uninstallOverride = (_) => uninstallCompleter.future;
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionsPage(
          profileId: 'default',
          extensionService: service,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.tap(find.text('Remove'), warnIfMissed: false);
    await tester.pump();
    expect(service.uninstallCalls, 1);

    uninstallCompleter.complete();
    await tester.pump();

    service.emitError(StateError('stream failure'));
    await tester.pump();
    expect(find.text('Unable to load extensions.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
