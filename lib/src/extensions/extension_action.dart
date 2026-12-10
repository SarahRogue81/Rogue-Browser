import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Chrome's placeholder for an action count the extension may not read
/// (`action.getBadgeText` without `declarativeNetRequestFeedback`).
const String dnrActionCountPlaceholder = '<<declarativeNetRequestActionCount>>';

/// What a toolbar button shows for one extension on one tab.
@immutable
class ExtensionActionView {
  const ExtensionActionView({
    required this.title,
    required this.badgeText,
    required this.badgeBackground,
    required this.badgeTextColor,
    required this.enabled,
    required this.popupPath,
    this.icon,
  });

  final String title;

  /// Empty: no badge.
  final String badgeText;

  /// ARGB; null when unset (the theme's default).
  final int? badgeBackground;

  /// ARGB; null when unset (whichever of black or white contrasts most).
  final int? badgeTextColor;
  final bool enabled;

  /// The popup page's path in the extension; null: no popup (a click fires
  /// `action.onClicked`).
  final String? popupPath;

  /// An icon set with `action.setIcon` (PNG); null: the manifest's icon.
  final Uint8List? icon;
}

/// Chrome's `ExtensionAction` for one extension in one profile: each value
/// is set for every tab ([defaultTab]) or for one tab, a tab's own value
/// wins, and a tab's values go when it starts a new page or closes.
class _ActionState {
  _ActionState({required String title, required String? popupPath}) {
    titles[defaultTab] = title;
    popups[defaultTab] = popupPath ?? '';
    enabled[defaultTab] = true;
  }

  static const int defaultTab = -1;

  final Map<int, String> titles = <int, String>{};

  /// '' means no popup (kept for a tab, so the default doesn't show through).
  final Map<int, String> popups = <int, String>{};
  final Map<int, String> badgeTexts = <int, String>{};
  final Map<int, int> badgeBackgrounds = <int, int>{};
  final Map<int, int> badgeTextColors = <int, int>{};
  final Map<int, bool> enabled = <int, bool>{};
  final Map<int, Uint8List> icons = <int, Uint8List>{};

  /// Requests acted on by the extension's DNR rules, per tab; counted
  /// whether or not they are shown, as in Chrome.
  final Map<int, int> dnrCounts = <int, int>{};

  static T? valueFor<T>(Map<int, T> map, int tab) =>
      map[tab] ?? map[defaultTab];

  void clearTab(int tab, {required bool keepDnrCount}) {
    titles.remove(tab);
    popups.remove(tab);
    badgeTexts.remove(tab);
    badgeBackgrounds.remove(tab);
    badgeTextColors.remove(tab);
    enabled.remove(tab);
    icons.remove(tab);
    if (!keepDnrCount) dnrCounts.remove(tab);
  }
}

/// An error the extension sees, worded as Chrome words it.
class ExtensionActionException implements Exception {
  const ExtensionActionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Every extension's `chrome.action` state. Like Chrome, it isn't kept
/// across restarts: extensions set it again when they start.
class ExtensionActionStore extends ChangeNotifier {
  final Map<String, _ActionState> _states = <String, _ActionState>{};

  static String _key(String profileId, String extensionId) =>
      '$profileId/$extensionId';

  _ActionState _state(
    String profileId,
    String extensionId, {
    required String title,
    required String? popupPath,
  }) => _states.putIfAbsent(
    _key(profileId, extensionId),
    () => _ActionState(title: title, popupPath: popupPath),
  );

  /// Forgets [extensionId] (uninstalled, disabled or updated).
  void removeExtension(String extensionId) {
    final before = _states.length;
    _states.removeWhere((k, _) => k.endsWith('/$extensionId'));
    if (_states.length != before) notifyListeners();
  }

  /// The tab [tabId] started a new page, or [closed]: its own values go.
  /// A new page's count comes from native (which starts it again when the
  /// page starts), so only a closed tab's count goes here.
  void clearTab(int tabId, {bool closed = false}) {
    var changed = false;
    for (final state in _states.values) {
      final had =
          state.titles.containsKey(tabId) ||
          state.popups.containsKey(tabId) ||
          state.badgeTexts.containsKey(tabId) ||
          state.badgeBackgrounds.containsKey(tabId) ||
          state.badgeTextColors.containsKey(tabId) ||
          state.enabled.containsKey(tabId) ||
          state.icons.containsKey(tabId) ||
          (closed && state.dnrCounts.containsKey(tabId));
      if (had) {
        state.clearTab(tabId, keepDnrCount: !closed);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// The toolbar button of [extensionId] on the tab [tabId] (null: no tab).
  ExtensionActionView view({
    required String profileId,
    required String extensionId,
    required String title,
    required String? popupPath,
    required int? tabId,
    required bool showDnrCount,
  }) {
    final s = _states[_key(profileId, extensionId)];
    final tab = tabId ?? _ActionState.defaultTab;
    if (s == null) {
      return ExtensionActionView(
        title: title,
        badgeText: '',
        badgeBackground: null,
        badgeTextColor: null,
        enabled: true,
        popupPath: popupPath,
      );
    }
    final popup = _ActionState.valueFor(s.popups, tab) ?? '';
    return ExtensionActionView(
      title: _ActionState.valueFor(s.titles, tab) ?? title,
      badgeText: _displayBadgeText(s, tab, showDnrCount),
      badgeBackground: _ActionState.valueFor(s.badgeBackgrounds, tab),
      badgeTextColor: _ActionState.valueFor(s.badgeTextColors, tab),
      enabled: _ActionState.valueFor(s.enabled, tab) ?? true,
      popupPath: popup.isEmpty ? null : popup,
      icon: _ActionState.valueFor(s.icons, tab),
    );
  }

  /// Chrome's GetDisplayBadgeText: a tab's own text wins over the action
  /// count, which shows only once something was counted.
  static String _displayBadgeText(_ActionState s, int tab, bool showDnrCount) {
    final count = s.dnrCounts[tab] ?? 0;
    if (showDnrCount && !s.badgeTexts.containsKey(tab) && count > 0) {
      return '$count';
    }
    return _ActionState.valueFor(s.badgeTexts, tab) ?? '';
  }

  /// The extension's DNR rules have acted on [count] requests in [tabId].
  void setDnrCount({
    required String profileId,
    required String extensionId,
    required String title,
    required String? popupPath,
    required int tabId,
    required int count,
    bool clearBadgeText = false,
  }) {
    final s = _state(
      profileId,
      extensionId,
      title: title,
      popupPath: popupPath,
    );
    if (count <= 0) {
      s.dnrCounts.remove(tabId);
    } else {
      s.dnrCounts[tabId] = count;
    }
    if (clearBadgeText) s.badgeTexts.remove(tabId);
    notifyListeners();
  }

  int dnrCount(String profileId, String extensionId, int tabId) =>
      _states[_key(profileId, extensionId)]?.dnrCounts[tabId] ?? 0;

  /// The tabs with a count for [extensionId] (for when it turns the count on).
  List<int> dnrCountedTabs(String profileId, String extensionId) =>
      _states[_key(profileId, extensionId)]?.dnrCounts.keys.toList() ??
      const <int>[];

  /// A `chrome.action` call. [tabId] is the call's `tabId` (already checked
  /// to be a real tab) or null for every tab. [resolvePopup] turns a popup
  /// path into the extension's own path (null: not one of its pages).
  Object? handle({
    required String profileId,
    required String extensionId,
    required String title,
    required String? popupPath,
    required String method,
    required Map<String, dynamic> details,
    required int? tabId,
    required bool showDnrCount,
    required bool canReadDnrCount,
    required String Function(String path) popupUrl,
    required String? Function(String popup) resolvePopup,
  }) {
    final s = _state(
      profileId,
      extensionId,
      title: title,
      popupPath: popupPath,
    );
    final tab = tabId ?? _ActionState.defaultTab;
    switch (method) {
      case 'setTitle':
        final value = details['title'];
        if (value is! String) throw _invalidArgs('setTitle');
        s.titles[tab] = value;
      case 'getTitle':
        return _ActionState.valueFor(s.titles, tab) ?? title;
      case 'setBadgeText':
        final text = details['text'];
        if (text == null) {
          s.badgeTexts.remove(tab);
        } else if (text is! String) {
          throw _invalidArgs('setBadgeText');
        } else {
          final size = utf8.encode(text).length;
          if (size > 100) {
            throw ExtensionActionException(
              'Badge text size is $size bytes which exceeds the limit of '
              '100 bytes.',
            );
          }
          s.badgeTexts[tab] = text;
        }
      case 'getBadgeText':
        if (showDnrCount &&
            !s.badgeTexts.containsKey(tab) &&
            !canReadDnrCount) {
          return dnrActionCountPlaceholder;
        }
        return _displayBadgeText(s, tab, showDnrCount);
      case 'setBadgeBackgroundColor':
        s.badgeBackgrounds[tab] = _colorArg(details);
      case 'getBadgeBackgroundColor':
        return _colorList(_ActionState.valueFor(s.badgeBackgrounds, tab) ?? 0);
      case 'setBadgeTextColor':
        final color = _colorArg(details);
        if ((color >> 24) & 0xFF == 0) {
          throw const ExtensionActionException(_invalidColor);
        }
        s.badgeTextColors[tab] = color;
      case 'getBadgeTextColor':
        return _colorList(_ActionState.valueFor(s.badgeTextColors, tab) ?? 0);
      case 'setPopup':
        final popup = details['popup'];
        if (popup is! String) throw _invalidArgs('setPopup');
        if (popup.isEmpty) {
          s.popups[tab] = '';
        } else {
          final path = resolvePopup(popup);
          if (path == null) {
            throw const ExtensionActionException(
              'The specified popup path is invalid. Ensure it is a path to a '
              'file in this extension.',
            );
          }
          s.popups[tab] = path;
        }
      case 'getPopup':
        final popup = _ActionState.valueFor(s.popups, tab) ?? '';
        return popup.isEmpty ? '' : popupUrl(popup);
      case 'enable':
        s.enabled[tab] = true;
      case 'disable':
        s.enabled[tab] = false;
      case 'isEnabled':
        return _ActionState.valueFor(s.enabled, tab) ?? true;
      case 'setIcon':
        final images = details['imageData'];
        if (images is! Map || images.isEmpty) {
          throw _invalidArgs('setIcon');
        }
        final icon = _pickIcon(images);
        if (icon == null) {
          throw const ExtensionActionException('Icon invalid.');
        }
        s.icons[tab] = icon;
      default:
        throw ExtensionActionException('action.$method is not supported yet.');
    }
    notifyListeners();
    return null;
  }

  static ExtensionActionException _invalidArgs(String method) =>
      ExtensionActionException('Error in invocation of action.$method.');

  static const String _invalidColor =
      'The color specification could not be parsed.';

  static int _colorArg(Map<String, dynamic> details) {
    final value = details['color'];
    final color = parseActionColor(value);
    if (color == null) {
      if (value is String || value is List) {
        throw const ExtensionActionException(_invalidColor);
      }
      throw const ExtensionActionException(
        'Error in invocation of action.setBadgeBackgroundColor.',
      );
    }
    return color;
  }

  static List<int> _colorList(int argb) => <int>[
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
    (argb >> 24) & 0xFF,
  ];

  /// The image to show at the toolbar's size: the smallest of at least 32
  /// pixels, or else the largest. Each value is a PNG data URL the page's
  /// script drew from the extension's ImageData or image file.
  static Uint8List? _pickIcon(Map<dynamic, dynamic> images) {
    final sizes = <int, String>{};
    for (final entry in images.entries) {
      final size = int.tryParse('${entry.key}');
      if (size != null && size > 0 && entry.value is String) {
        sizes[size] = entry.value as String;
      }
    }
    if (sizes.isEmpty) return null;
    final ordered = sizes.keys.toList()..sort();
    final size = ordered.firstWhere((s) => s >= 32, orElse: () => ordered.last);
    final url = sizes[size]!;
    const prefix = 'data:image/png;base64,';
    if (!url.startsWith(prefix)) return null;
    try {
      final bytes = base64Decode(url.substring(prefix.length));
      return bytes.isEmpty ? null : bytes;
    } on FormatException {
      return null;
    }
  }
}

/// A badge color as Chrome accepts it: `[r, g, b, a]`, or a CSS color
/// string. ARGB, or null if it can't be read.
int? parseActionColor(Object? value) {
  if (value is List) {
    if (value.length != 4 || value.any((v) => v is! int)) return null;
    final c = value.cast<int>().map((v) => v & 0xFF).toList();
    return (c[3] << 24) | (c[0] << 16) | (c[1] << 8) | c[2];
  }
  if (value is! String) return null;
  final s = value.trim().toLowerCase();
  if (s.startsWith('#')) return _hexColor(s.substring(1));
  final named = _namedColors[s];
  if (named != null) return named;
  final fn = RegExp(r'^(rgba?|hsla?)\((.*)\)$').firstMatch(s);
  if (fn == null) return null;
  final parts = fn
      .group(2)!
      .replaceAll('/', ' / ')
      .split(RegExp(r'[\s,]+'))
      .where((p) => p.isNotEmpty && p != '/')
      .toList();
  if (parts.length != 3 && parts.length != 4) return null;
  double? alpha = 1;
  if (parts.length == 4) {
    final a = parts[3];
    alpha = a.endsWith('%')
        ? double.tryParse(a.substring(0, a.length - 1))?.let((v) => v / 100)
        : double.tryParse(a);
  }
  if (alpha == null) return null;
  final a = (alpha.clamp(0, 1) * 255).round();
  if (fn.group(1)!.startsWith('rgb')) {
    final rgb = <int>[];
    for (final p in parts.take(3)) {
      final v = p.endsWith('%')
          ? double.tryParse(p.substring(0, p.length - 1))
                ?.let((v) => v * 255 / 100)
          : double.tryParse(p);
      if (v == null) return null;
      rgb.add(v.clamp(0, 255).round());
    }
    return (a << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
  }
  final h = double.tryParse(parts[0].replaceAll('deg', ''));
  final sat = parts[1].endsWith('%')
      ? double.tryParse(parts[1].substring(0, parts[1].length - 1))
      : null;
  final light = parts[2].endsWith('%')
      ? double.tryParse(parts[2].substring(0, parts[2].length - 1))
      : null;
  if (h == null || sat == null || light == null) return null;
  final rgb = _hslToRgb(
    (h % 360 + 360) % 360,
    sat.clamp(0, 100) / 100,
    light.clamp(0, 100) / 100,
  );
  return (a << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

int? _hexColor(String hex) {
  if (!RegExp(r'^[0-9a-f]+$').hasMatch(hex)) return null;
  String expand(String h) => h.split('').map((c) => '$c$c').join();
  switch (hex.length) {
    case 3:
      return 0xFF000000 | int.parse(expand(hex), radix: 16);
    case 4:
      final full = expand(hex);
      return (int.parse(full.substring(6), radix: 16) << 24) |
          int.parse(full.substring(0, 6), radix: 16);
    case 6:
      return 0xFF000000 | int.parse(hex, radix: 16);
    case 8:
      return (int.parse(hex.substring(6), radix: 16) << 24) |
          int.parse(hex.substring(0, 6), radix: 16);
  }
  return null;
}

List<int> _hslToRgb(double h, double s, double l) {
  final c = (1 - (2 * l - 1).abs()) * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = l - c / 2;
  final (r, g, b) = switch (h ~/ 60) {
    0 => (c, x, 0.0),
    1 => (x, c, 0.0),
    2 => (0.0, c, x),
    3 => (0.0, x, c),
    4 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  return <int>[
    ((r + m) * 255).round(),
    ((g + m) * 255).round(),
    ((b + m) * 255).round(),
  ];
}

/// CSS named colors (ARGB).
const Map<String, int> _namedColors = <String, int>{
  'transparent': 0x00000000,
  'aliceblue': 0xFFF0F8FF,
  'antiquewhite': 0xFFFAEBD7,
  'aqua': 0xFF00FFFF,
  'aquamarine': 0xFF7FFFD4,
  'azure': 0xFFF0FFFF,
  'beige': 0xFFF5F5DC,
  'bisque': 0xFFFFE4C4,
  'black': 0xFF000000,
  'blanchedalmond': 0xFFFFEBCD,
  'blue': 0xFF0000FF,
  'blueviolet': 0xFF8A2BE2,
  'brown': 0xFFA52A2A,
  'burlywood': 0xFFDEB887,
  'cadetblue': 0xFF5F9EA0,
  'chartreuse': 0xFF7FFF00,
  'chocolate': 0xFFD2691E,
  'coral': 0xFFFF7F50,
  'cornflowerblue': 0xFF6495ED,
  'cornsilk': 0xFFFFF8DC,
  'crimson': 0xFFDC143C,
  'cyan': 0xFF00FFFF,
  'darkblue': 0xFF00008B,
  'darkcyan': 0xFF008B8B,
  'darkgoldenrod': 0xFFB8860B,
  'darkgray': 0xFFA9A9A9,
  'darkgreen': 0xFF006400,
  'darkgrey': 0xFFA9A9A9,
  'darkkhaki': 0xFFBDB76B,
  'darkmagenta': 0xFF8B008B,
  'darkolivegreen': 0xFF556B2F,
  'darkorange': 0xFFFF8C00,
  'darkorchid': 0xFF9932CC,
  'darkred': 0xFF8B0000,
  'darksalmon': 0xFFE9967A,
  'darkseagreen': 0xFF8FBC8F,
  'darkslateblue': 0xFF483D8B,
  'darkslategray': 0xFF2F4F4F,
  'darkslategrey': 0xFF2F4F4F,
  'darkturquoise': 0xFF00CED1,
  'darkviolet': 0xFF9400D3,
  'deeppink': 0xFFFF1493,
  'deepskyblue': 0xFF00BFFF,
  'dimgray': 0xFF696969,
  'dimgrey': 0xFF696969,
  'dodgerblue': 0xFF1E90FF,
  'firebrick': 0xFFB22222,
  'floralwhite': 0xFFFFFAF0,
  'forestgreen': 0xFF228B22,
  'fuchsia': 0xFFFF00FF,
  'gainsboro': 0xFFDCDCDC,
  'ghostwhite': 0xFFF8F8FF,
  'gold': 0xFFFFD700,
  'goldenrod': 0xFFDAA520,
  'gray': 0xFF808080,
  'green': 0xFF008000,
  'greenyellow': 0xFFADFF2F,
  'grey': 0xFF808080,
  'honeydew': 0xFFF0FFF0,
  'hotpink': 0xFFFF69B4,
  'indianred': 0xFFCD5C5C,
  'indigo': 0xFF4B0082,
  'ivory': 0xFFFFFFF0,
  'khaki': 0xFFF0E68C,
  'lavender': 0xFFE6E6FA,
  'lavenderblush': 0xFFFFF0F5,
  'lawngreen': 0xFF7CFC00,
  'lemonchiffon': 0xFFFFFACD,
  'lightblue': 0xFFADD8E6,
  'lightcoral': 0xFFF08080,
  'lightcyan': 0xFFE0FFFF,
  'lightgoldenrodyellow': 0xFFFAFAD2,
  'lightgray': 0xFFD3D3D3,
  'lightgreen': 0xFF90EE90,
  'lightgrey': 0xFFD3D3D3,
  'lightpink': 0xFFFFB6C1,
  'lightsalmon': 0xFFFFA07A,
  'lightseagreen': 0xFF20B2AA,
  'lightskyblue': 0xFF87CEFA,
  'lightslategray': 0xFF778899,
  'lightslategrey': 0xFF778899,
  'lightsteelblue': 0xFFB0C4DE,
  'lightyellow': 0xFFFFFFE0,
  'lime': 0xFF00FF00,
  'limegreen': 0xFF32CD32,
  'linen': 0xFFFAF0E6,
  'magenta': 0xFFFF00FF,
  'maroon': 0xFF800000,
  'mediumaquamarine': 0xFF66CDAA,
  'mediumblue': 0xFF0000CD,
  'mediumorchid': 0xFFBA55D3,
  'mediumpurple': 0xFF9370DB,
  'mediumseagreen': 0xFF3CB371,
  'mediumslateblue': 0xFF7B68EE,
  'mediumspringgreen': 0xFF00FA9A,
  'mediumturquoise': 0xFF48D1CC,
  'mediumvioletred': 0xFFC71585,
  'midnightblue': 0xFF191970,
  'mintcream': 0xFFF5FFFA,
  'mistyrose': 0xFFFFE4E1,
  'moccasin': 0xFFFFE4B5,
  'navajowhite': 0xFFFFDEAD,
  'navy': 0xFF000080,
  'oldlace': 0xFFFDF5E6,
  'olive': 0xFF808000,
  'olivedrab': 0xFF6B8E23,
  'orange': 0xFFFFA500,
  'orangered': 0xFFFF4500,
  'orchid': 0xFFDA70D6,
  'palegoldenrod': 0xFFEEE8AA,
  'palegreen': 0xFF98FB98,
  'paleturquoise': 0xFFAFEEEE,
  'palevioletred': 0xFFDB7093,
  'papayawhip': 0xFFFFEFD5,
  'peachpuff': 0xFFFFDAB9,
  'peru': 0xFFCD853F,
  'pink': 0xFFFFC0CB,
  'plum': 0xFFDDA0DD,
  'powderblue': 0xFFB0E0E6,
  'purple': 0xFF800080,
  'rebeccapurple': 0xFF663399,
  'red': 0xFFFF0000,
  'rosybrown': 0xFFBC8F8F,
  'royalblue': 0xFF4169E1,
  'saddlebrown': 0xFF8B4513,
  'salmon': 0xFFFA8072,
  'sandybrown': 0xFFF4A460,
  'seagreen': 0xFF2E8B57,
  'seashell': 0xFFFFF5EE,
  'sienna': 0xFFA0522D,
  'silver': 0xFFC0C0C0,
  'skyblue': 0xFF87CEEB,
  'slateblue': 0xFF6A5ACD,
  'slategray': 0xFF708090,
  'slategrey': 0xFF708090,
  'snow': 0xFFFFFAFA,
  'springgreen': 0xFF00FF7F,
  'steelblue': 0xFF4682B4,
  'tan': 0xFFD2B48C,
  'teal': 0xFF008080,
  'thistle': 0xFFD8BFD8,
  'tomato': 0xFFFF6347,
  'turquoise': 0xFF40E0D0,
  'violet': 0xFFEE82EE,
  'wheat': 0xFFF5DEB3,
  'white': 0xFFFFFFFF,
  'whitesmoke': 0xFFF5F5F5,
  'yellow': 0xFFFFFF00,
  'yellowgreen': 0xFF9ACD32,
};
