import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/app_keys.dart';
import 'package:rogue_browser/src/contracts/extension_port.dart';
import 'package:rogue_browser/src/contracts/models.dart';
import 'package:rogue_browser/src/ui/browser/extension_ui.dart';

class _FakeService implements ExtensionServicePort {
  final List<(SiteAccess, List<String>?)> siteAccess =
      <(SiteAccess, List<String>?)>[];
  final List<bool> pinned = <bool>[];

  @override
  Future<void> setSiteAccess({
    required String extensionId,
    required String profileId,
    required SiteAccess access,
    List<String>? allowedSites,
  }) async => siteAccess.add((access, allowedSites));

  @override
  Future<void> setPinned({
    required String extensionId,
    required String profileId,
    required bool pinned,
  }) async => this.pinned.add(pinned);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ExtensionRecord _ext({List<String> hosts = const <String>['<all_urls>']}) =>
    ExtensionRecord(
      id: 'abcdefghijklmnopabcdefghijklmnop',
      name: 'Reader',
      version: '1.0',
      description: '',
      manifestVersion: 3,
      installPath: '',
      hostPermissions: hosts,
      enabledByProfile: const <String, bool>{'p1': true},
      pinnedByProfile: const <String, bool>{'p1': true},
      installedAt: DateTime.utc(2026),
    );

Future<BuildContext> _host(WidgetTester tester, {VoidCallback? onBelow}) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            ctx = context;
            return Align(
              alignment: Alignment.bottomCenter,
              child: TextButton(onPressed: onBelow, child: const Text('below')),
            );
          },
        ),
      ),
    ),
  );
  return ctx;
}

void main() {
  testWidgets('the added bubble says what Chrome says and does not block', (
    tester,
  ) async {
    var taps = 0;
    final ctx = await _host(tester, onBelow: () => taps++);
    var closed = false;
    showExtensionInstalledBubble(
      ctx,
      _ext(),
      pinned: true,
    ).then((_) => closed = true);
    await tester.pumpAndSettle();
    expect(find.byKey(AppKeys.extensionInstalledBubble), findsOneWidget);
    expect(find.text('Reader has been added to Rogue Browser'), findsOneWidget);
    expect(
      find.text(
        'Manage your extensions by clicking Extensions in the Tools menu.',
      ),
      findsOneWidget,
    );

    // A tap elsewhere closes it and still lands.
    await tester.tap(find.text('below'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(closed, isTrue);
    expect(find.byKey(AppKeys.extensionInstalledBubble), findsNothing);
  });

  testWidgets('the added bubble fits its text and ends at the icon', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final ctx = await _host(tester);
    showExtensionInstalledBubble(
      ctx,
      _ext(),
      pinned: true,
      top: 60,
      anchorX: 1000,
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byKey(AppKeys.extensionInstalledBubble));
    expect(rect.right, 1000);
    expect(rect.top, 60);
    // Just the text, not down to the bottom of the window.
    final lastLine = tester.getRect(
      find.text(
        'Manage your extensions by clicking Extensions in the Tools menu.',
      ),
    );
    expect(rect.bottom - lastLine.bottom, lessThanOrEqualTo(24));
    expect(rect.width, lessThanOrEqualTo(360));
    final material = tester.widget<Material>(
      find.byKey(AppKeys.extensionInstalledBubble),
    );
    expect(
      material.shape,
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    );

    // Near the left edge it stays on screen.
    await tester.tap(find.byKey(const Key('rb_ext_installed_bubble_close')));
    await tester.pumpAndSettle();
    showExtensionInstalledBubble(ctx, _ext(), pinned: true, anchorX: 100);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(AppKeys.extensionInstalledBubble)).left,
      greaterThanOrEqualTo(8),
    );
  });

  testWidgets('the toolbar icon menu sets site access like Chrome', (
    tester,
  ) async {
    final service = _FakeService();
    final newTabs = <String>[];
    final singletons = <String>[];
    var reloads = 0;
    final ctx = await _host(tester);

    Future<void> open(ExtensionRecord ext) async {
      showExtensionToolbarMenu(
        context: ctx,
        position: const Offset(400, 40),
        ext: ext,
        service: service,
        profileId: 'p1',
        pageUrl: 'https://www.news.com/story',
        onOpenNewTab: newTabs.add,
        onOpenSingleton: singletons.add,
        onReloadPage: () => reloads++,
      );
      await tester.pumpAndSettle();
    }

    await open(_ext());
    expect(find.text('Reader'), findsOneWidget);
    expect(find.text('Unpin'), findsOneWidget);
    expect(find.text('Remove from Rogue Browser'), findsOneWidget);
    expect(find.text('Manage extension'), findsOneWidget);
    await tester.tap(find.text('This can read and change site data'));
    await tester.pumpAndSettle();
    expect(find.text('When you click the extension'), findsOneWidget);
    expect(find.text('On news.com'), findsOneWidget);
    expect(find.text('On all sites'), findsOneWidget);
    expect(find.text('Learn more about site access'), findsOneWidget);
    await tester.tap(find.text('On news.com'));
    await tester.pumpAndSettle();
    expect(service.siteAccess.single.$1, SiteAccess.onSpecificSites);
    expect(service.siteAccess.single.$2, <String>['https://www.news.com/*']);
    await tester.tap(find.text('Reload'));
    expect(reloads, 1);

    await open(_ext());
    await tester.tap(find.text('This can read and change site data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Learn more about site access'));
    await tester.pumpAndSettle();
    expect(newTabs.single, kSiteAccessHelpUrl);

    await open(_ext());
    await tester.tap(find.text('Manage extension'));
    await tester.pumpAndSettle();
    expect(
      singletons.single,
      'rb://extensions?id=abcdefghijklmnopabcdefghijklmnop',
    );

    await open(_ext());
    await tester.tap(find.text('Unpin'));
    await tester.pumpAndSettle();
    expect(service.pinned.single, isFalse);

    // An extension that didn't ask for this site can't be given it here.
    await open(_ext(hosts: const <String>['https://sarah-rogue.me/*']));
    expect(find.text("Can't read or change site's data"), findsOneWidget);
    expect(find.text('This can read and change site data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the permissions prompt lists what it could do', (tester) async {
    final ctx = await _host(tester);
    bool? result;
    showExtensionPermissionsPrompt(ctx, _ext(), const <String>[
      'Read your browsing history',
    ]).then((v) => result = v);
    await tester.pumpAndSettle();
    expect(
      find.text('"Reader" has requested additional permissions.'),
      findsOneWidget,
    );
    expect(find.text('It could:'), findsOneWidget);
    expect(find.text('• Read your browsing history'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    showExtensionPermissionsPrompt(
      ctx,
      _ext(),
      const <String>[],
    ).then((v) => result = v);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
