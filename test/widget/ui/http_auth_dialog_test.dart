import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rogue_browser/src/contracts/webview_port.dart';
import 'package:rogue_browser/src/ui/http_auth_dialog.dart';

void main() {
  Future<Future<({String username, String password})?>> show(
    WidgetTester tester,
    HttpAuthRequestEvent request,
  ) async {
    late Future<({String username, String password})?> result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showHttpAuthDialog(context, request),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('shows Chrome\'s Sign in prompt and returns what was typed', (
    tester,
  ) async {
    final result = await show(
      tester,
      const HttpAuthRequestEvent(
        requestId: 'r',
        host: 'intranet.example',
        realm: 'Staff',
        origin: 'http://intranet.example',
      ),
    );
    expect(find.text('Sign in'), findsNWidgets(2)); // title and button
    expect(find.text('http://intranet.example'), findsOneWidget);
    expect(
      find.text('Your connection to this site is not private'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('rb_http_auth_username')),
      'ana',
    );
    await tester.enterText(
      find.byKey(const Key('rb_http_auth_password')),
      'pw',
    );
    await tester.tap(find.byKey(const Key('rb_http_auth_sign_in')));
    await tester.pumpAndSettle();
    final credentials = await result;
    expect(credentials?.username, 'ana');
    expect(credentials?.password, 'pw');
  });

  testWidgets('a secure origin has no warning, and Cancel returns null', (
    tester,
  ) async {
    final result = await show(
      tester,
      const HttpAuthRequestEvent(
        requestId: 'r',
        host: 'sarah-rogue.me',
        realm: '',
        origin: 'https://sarah-rogue.me',
      ),
    );
    expect(find.byKey(const Key('rb_http_auth_not_private')), findsNothing);
    await tester.tap(find.byKey(const Key('rb_http_auth_cancel')));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  test('not private: anything but https and loopback', () {
    expect(httpAuthConnectionIsNotPrivate('http://sarah-rogue.me'), isTrue);
    expect(httpAuthConnectionIsNotPrivate('https://sarah-rogue.me'), isFalse);
    expect(httpAuthConnectionIsNotPrivate('http://localhost:8765'), isFalse);
    expect(httpAuthConnectionIsNotPrivate('http://127.0.0.1'), isFalse);
    expect(httpAuthConnectionIsNotPrivate(null), isFalse);
  });
}
