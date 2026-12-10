import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../contracts/webview_port.dart';

/// Chrome's HTTP authentication prompt (chrome/browser/ui/login): "Sign in",
/// the origin asking, "Your connection to this site is not private" when
/// that origin isn't potentially trustworthy, then Username and Password.
/// Returns the credentials, or null when the user cancels.
Future<({String username, String password})?> showHttpAuthDialog(
  BuildContext context,
  HttpAuthRequestEvent request,
) {
  return showDialog<({String username, String password})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _HttpAuthDialog(request: request),
  );
}

/// Shows the dialog for [event] and answers [controller] with the result.
Future<void> answerHttpAuth(
  BuildContext context,
  WebViewControllerPort controller,
  HttpAuthRequestEvent event,
) async {
  final credentials = await showHttpAuthDialog(context, event);
  await controller.respondHttpAuth(
    event.requestId,
    username: credentials?.username,
    password: credentials?.password,
  );
}

/// Whether Chrome would show the "not private" line for [origin]: anything
/// but https and loopback hosts (network::IsUrlPotentiallyTrustworthy).
bool httpAuthConnectionIsNotPrivate(String? origin) {
  final uri = origin == null ? null : Uri.tryParse(origin);
  if (uri == null || uri.scheme.isEmpty) return false;
  if (uri.scheme == 'https' || uri.scheme == 'wss') return false;
  final host = uri.host.toLowerCase();
  final loopback =
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host == '::1' ||
      host == '[::1]' ||
      RegExp(r'^127\.\d+\.\d+\.\d+$').hasMatch(host);
  return !loopback;
}

class _HttpAuthDialog extends StatefulWidget {
  const _HttpAuthDialog({required this.request});

  final HttpAuthRequestEvent request;

  @override
  State<_HttpAuthDialog> createState() => _HttpAuthDialogState();
}

class _HttpAuthDialogState extends State<_HttpAuthDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _signIn() {
    Navigator.of(context)
        .pop((username: _username.text, password: _password.text));
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final authority = request.origin ?? request.host;
    return AlertDialog(
      key: const Key('rb_http_auth_dialog'),
      title: const Text('Sign in'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(authority, key: const Key('rb_http_auth_authority')),
            if (httpAuthConnectionIsNotPrivate(request.origin)) ...<Widget>[
              const SizedBox(height: 4),
              const Text(
                'Your connection to this site is not private',
                key: Key('rb_http_auth_not_private'),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              key: const Key('rb_http_auth_username'),
              controller: _username,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Username'),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('rb_http_auth_password'),
              controller: _password,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Password'),
              onSubmitted: (_) => _signIn(),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('rb_http_auth_cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('rb_http_auth_sign_in'),
          onPressed: _signIn,
          child: const Text('Sign in'),
        ),
      ],
    );
  }
}
