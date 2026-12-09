import 'dart:convert';

/// An extension's localized messages, resolved the way Chromium does
/// (extensions/common/message_bundle.cc, extension_l10n_util.cc):
///
///  - Catalogs load from `_locales/<locale>/messages.json` for the UI
///    locale's lineage (en_GB, then en) and then `default_locale`; a nearer
///    locale wins.
///  - Message names are case-insensitive; `$placeholder$`s are expanded when
///    the catalog loads, and `$1`..`$9` when `chrome.i18n.getMessage` runs.
///  - Reserved messages: `@@extension_id`, `@@ui_locale`, `@@bidi_*`.
///  - `__MSG_name__` in the manifest's user-visible strings is replaced.
class ExtensionI18n {
  ExtensionI18n._(this.messages, this.uiLanguage, this.uiLocale);

  /// Lower-cased message name to message, including reserved messages.
  final Map<String, String> messages;

  /// The UI language as `chrome.i18n.getUILanguage()` reports it ("en-GB").
  final String uiLanguage;

  /// The same in Chromium's legacy form ("en_GB"), as in `@@ui_locale`.
  final String uiLocale;

  static final RegExp _validName = RegExp(r'^[A-Za-z0-9_@]+$');

  static const Set<String> _rtlLanguages = <String>{
    'ar',
    'dv',
    'fa',
    'he',
    'iw',
    'ckb',
    'ku',
    'ps',
    'sd',
    'ug',
    'ur',
    'yi',
  };

  /// "en-GB" / "en_GB" → "en_GB".
  static String legacyLocale(String languageTag) {
    final parts = languageTag
        .replaceAll('-', '_')
        .split('_')
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'en';
    parts[0] = parts[0].toLowerCase();
    return parts.join('_');
  }

  /// The locales whose catalogs are read, nearest first.
  static List<String> fallbackLocales(String uiLocale, String defaultLocale) {
    final out = <String>[];
    if (uiLocale != defaultLocale) {
      final parts = uiLocale.split('_');
      for (var n = parts.length; n >= 1; n--) {
        out.add(parts.sublist(0, n).join('_'));
      }
    }
    out.add(defaultLocale);
    final seen = <String>{};
    return out.where(seen.add).toList();
  }

  /// Loads the messages for an extension.
  ///
  /// [readFile] returns a package file's text (path relative to the
  /// extension root) or null; [hasLocalesDir] says whether `_locales`
  /// exists. Throws [FormatException] where Chrome refuses the extension.
  static ExtensionI18n load({
    required Map<String, dynamic> manifest,
    required String extensionId,
    required String uiLanguage,
    required String? Function(String path) readFile,
    required bool hasLocalesDir,
  }) {
    final uiLocale = legacyLocale(uiLanguage);
    final dictionary = <String, String>{};
    final rawDefault = manifest['default_locale'];
    final defaultLocale = rawDefault is String ? rawDefault.trim() : '';

    if (defaultLocale.isEmpty && rawDefault != null) {
      throw const FormatException('Invalid value for default locale.');
    }
    if (defaultLocale.isNotEmpty && !hasLocalesDir) {
      throw const FormatException(
        'Default locale was specified, but _locales subtree is missing.',
      );
    }
    if (defaultLocale.isEmpty && hasLocalesDir) {
      throw const FormatException(
        "Localization used, but default_locale wasn't specified in the "
        'manifest.',
      );
    }

    if (defaultLocale.isNotEmpty) {
      final catalogs = <Map<String, dynamic>>[];
      for (final locale in fallbackLocales(uiLocale, defaultLocale)) {
        final text = readFile('_locales/$locale/messages.json');
        if (text == null) {
          if (locale == defaultLocale) {
            throw FormatException(
              'Catalog file is missing for locale $defaultLocale.',
            );
          }
          continue;
        }
        catalogs.add(_parseCatalog(text, locale));
      }
      // Farthest first, so nearer locales overwrite.
      for (final catalog in catalogs.reversed) {
        catalog.forEach((name, value) {
          if (!_validName.hasMatch(name)) {
            throw FormatException(
              'Name of a key "$name" is invalid. Only ASCII [a-z], [A-Z], '
              '[0-9] and "_" are allowed.',
            );
          }
          dictionary[name.toLowerCase()] = _messageValue(name, value);
        });
      }
    }

    final language = uiLocale.split('_').first;
    final rtl = _rtlLanguages.contains(language);
    final reserved = <String, String>{
      '@@extension_id': extensionId,
      '@@ui_locale': uiLocale,
      '@@bidi_dir': rtl ? 'rtl' : 'ltr',
      '@@bidi_reversed_dir': rtl ? 'ltr' : 'rtl',
      '@@bidi_start_edge': rtl ? 'right' : 'left',
      '@@bidi_end_edge': rtl ? 'left' : 'right',
    };
    reserved.forEach((key, value) {
      if (dictionary.containsKey(key)) {
        throw FormatException('Reserved key $key found in message catalog.');
      }
      dictionary[key] = value;
    });

    return ExtensionI18n._(
      Map<String, String>.unmodifiable(dictionary),
      uiLanguage.replaceAll('_', '-'),
      uiLocale,
    );
  }

  static Map<String, dynamic> _parseCatalog(String text, String locale) {
    final clean = text.startsWith('﻿') ? text.substring(1) : text;
    final Object? decoded;
    try {
      decoded = jsonDecode(clean);
    } on FormatException catch (e) {
      throw FormatException(
        'Could not load messages for locale $locale: ${e.message}',
      );
    }
    if (decoded is! Map) {
      throw FormatException('Could not load messages for locale $locale.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  static String _messageValue(String key, Object? value) {
    if (value is! Map) {
      throw FormatException('Not a valid tree for key $key.');
    }
    final message = value['message'];
    if (message is! String) {
      throw FormatException('There is no "message" element for key $key.');
    }
    final placeholders = <String, String>{};
    final rawPlaceholders = value['placeholders'];
    if (rawPlaceholders != null) {
      if (rawPlaceholders is! Map) {
        throw FormatException(
          'Not a valid "placeholders" element for key $key.',
        );
      }
      rawPlaceholders.forEach((name, placeholder) {
        final n = '$name';
        if (!_validName.hasMatch(n)) {
          throw FormatException('Name of a key "$n" is invalid.');
        }
        final content = placeholder is Map ? placeholder['content'] : null;
        if (content is! String) {
          throw FormatException('Invalid "content" element for key $key.');
        }
        placeholders[n.toLowerCase()] = content;
      });
    }
    return replaceVariables(message, placeholders, r'$', r'$');
  }

  /// Chromium's `MessageBundle::ReplaceVariables`: replaces
  /// `<begin>name<end>` with `variables[name]` (names case-insensitive).
  /// Text that is not a valid name is left alone; a valid name with no
  /// value throws (or, if [lenient], stops replacing).
  static String replaceVariables(
    String text,
    Map<String, String> variables,
    String begin,
    String end, {
    bool lenient = false,
  }) {
    var message = text;
    var index = 0;
    while (true) {
      index = message.indexOf(begin, index);
      if (index < 0) return message;
      index += begin.length;
      if (index >= message.length) return message;
      final endIndex = message.indexOf(end, index);
      if (endIndex < 0) return message;
      final name = message.substring(index, endIndex);
      if (!_validName.hasMatch(name)) continue;
      final value = variables[name.toLowerCase()];
      if (value == null) {
        if (lenient) return message;
        throw FormatException('Variable $begin$name$end used but not defined.');
      }
      message = message.replaceRange(
        index - begin.length,
        endIndex + end.length,
        value,
      );
      index += value.length - begin.length;
    }
  }

  /// [text] with `__MSG_name__` replaced. Throws [FormatException] for an
  /// undefined message, unless [lenient] (as for CSS).
  String localize(String text, {bool lenient = false}) =>
      replaceVariables(text, messages, '__MSG_', '__', lenient: lenient);

  /// A copy of [manifest] with Chrome's localizable values localized, plus
  /// `current_locale`. Unchanged if the extension has no `default_locale`.
  Map<String, dynamic> localizeManifest(Map<String, dynamic> manifest) {
    final defaultLocale = manifest['default_locale'];
    if (defaultLocale is! String || defaultLocale.trim().isEmpty) {
      return manifest;
    }
    final out = _deepCopy(manifest) as Map<String, dynamic>;
    void at(Map<String, dynamic>? map, String key) {
      final value = map?[key];
      if (value is String) map![key] = localize(value);
    }

    Map<String, dynamic>? dict(Object? v) =>
        v is Map<String, dynamic> ? v : null;

    if (out['name'] is! String) {
      throw const FormatException("Required value 'name' is missing.");
    }
    at(out, 'name');
    at(out, 'short_name');
    at(out, 'description');
    for (final action in <String>['action', 'browser_action', 'page_action']) {
      at(dict(out[action]), 'default_title');
    }
    at(dict(out['omnibox']), 'keyword');
    final commands = dict(out['commands']);
    if (commands != null) {
      for (final command in commands.values) {
        at(dict(command), 'description');
      }
    }
    out['current_locale'] = uiLocale;
    return out;
  }

  /// What extension pages and content scripts get for `chrome.i18n`.
  String toNativeJson() => jsonEncode(<String, Object?>{
    'uiLanguage': uiLanguage,
    'messages': messages,
  });

  static Object? _deepCopy(Object? v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) '${e.key}': _deepCopy(e.value),
      };
    }
    if (v is List) return v.map(_deepCopy).toList();
    return v;
  }
}
