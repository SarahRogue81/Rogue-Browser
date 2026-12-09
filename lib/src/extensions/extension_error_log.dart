import 'package:flutter/foundation.dart';

/// One error an extension reported: what chrome://extensions lists under
/// "Errors" in Developer mode.
@immutable
class ExtensionError {
  const ExtensionError({
    required this.message,
    required this.context,
    required this.time,
    this.source = '',
    this.line = 0,
  });

  final String message;

  /// The page it came from, e.g. the service worker's.
  final String context;

  /// The script, and the line in it.
  final String source;
  final int line;
  final DateTime time;
}

/// Errors from extensions' background service workers, newest last,
/// [maxPerExtension] at most each (Chrome keeps 100). Kept in memory only,
/// as in Chrome, where they last until the browser restarts.
class ExtensionErrorLog extends ChangeNotifier {
  static const int maxPerExtension = 100;

  final Map<String, List<ExtensionError>> _byExtension =
      <String, List<ExtensionError>>{};

  List<ExtensionError> errorsFor(String extensionId) =>
      List<ExtensionError>.unmodifiable(
        _byExtension[extensionId] ?? const <ExtensionError>[],
      );

  void add(String extensionId, ExtensionError error) {
    final list = _byExtension.putIfAbsent(
      extensionId,
      () => <ExtensionError>[],
    );
    list.add(error);
    if (list.length > maxPerExtension) list.removeAt(0);
    notifyListeners();
  }

  void clear(String extensionId) {
    if (_byExtension.remove(extensionId) != null) notifyListeners();
  }
}
