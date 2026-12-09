import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/extension_i18n.dart';

const _id = 'oldceeleldhonbafppcapldpdifcinji';

ExtensionI18n _load(
  Map<String, Object?> files, {
  String ui = 'en-GB',
  Map<String, dynamic>? manifest,
}) => ExtensionI18n.load(
  manifest:
      manifest ??
      <String, dynamic>{'name': '__MSG_appName__', 'default_locale': 'en'},
  extensionId: _id,
  uiLanguage: ui,
  readFile: (path) {
    final v = files[path];
    return v == null ? null : (v is String ? v : jsonEncode(v));
  },
  hasLocalesDir: files.keys.any((k) => k.startsWith('_locales/')),
);

Map<String, Object?> _msgs(Map<String, String> m) => <String, Object?>{
  for (final e in m.entries) e.key: <String, String>{'message': e.value},
};

void main() {
  test('legacy locale and fallback chain', () {
    expect(ExtensionI18n.legacyLocale('en-GB'), 'en_GB');
    expect(ExtensionI18n.legacyLocale('pt_BR'), 'pt_BR');
    expect(ExtensionI18n.fallbackLocales('en_GB', 'en'), <String>[
      'en_GB',
      'en',
    ]);
    expect(ExtensionI18n.fallbackLocales('de_DE', 'en'), <String>[
      'de_DE',
      'de',
      'en',
    ]);
    expect(ExtensionI18n.fallbackLocales('en', 'en'), <String>['en']);
  });

  test('nearest locale wins; names are case-insensitive', () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{
        'appName': 'Grammar Checker',
        'colour': 'color',
        'onlyDefault': 'default',
      }),
      '_locales/en_GB/messages.json': _msgs(<String, String>{
        'COLOUR': 'colour',
      }),
      '_locales/de/messages.json': _msgs(<String, String>{'appName': 'DE'}),
    });
    expect(i18n.messages['appname'], 'Grammar Checker');
    expect(i18n.messages['colour'], 'colour');
    expect(i18n.messages['onlydefault'], 'default');
    expect(i18n.uiLanguage, 'en-GB');
    expect(
      i18n.localize('__MSG_AppName__ / __MSG_colour__'),
      'Grammar Checker / colour',
    );
  });

  test('placeholders are expanded at load; \$1 stays for getMessage', () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json': <String, Object?>{
        'appName': <String, Object?>{'message': 'x'},
        'greet': <String, Object?>{
          'message': r'Hello $USER$, you have $count$ items',
          'placeholders': <String, Object?>{
            'user': <String, String>{'content': r'$1'},
            'COUNT': <String, String>{'content': '3'},
          },
        },
      },
    });
    expect(i18n.messages['greet'], r'Hello $1, you have 3 items');
  });

  test('reserved messages', () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{'appName': 'x'}),
    }, ui: 'he-IL');
    expect(i18n.messages['@@extension_id'], _id);
    expect(i18n.messages['@@ui_locale'], 'he_IL');
    expect(i18n.messages['@@bidi_dir'], 'rtl');
    expect(i18n.messages['@@bidi_start_edge'], 'right');
    expect(
      i18n.localize('url(chrome-extension://__MSG_@@extension_id__/a.png)'),
      'url(chrome-extension://$_id/a.png)',
    );
  });

  test('an extension without default_locale still has reserved messages', () {
    final i18n = _load(
      const <String, Object?>{},
      manifest: <String, dynamic>{'name': 'Plain'},
    );
    expect(i18n.messages['@@extension_id'], _id);
    final m = <String, dynamic>{'name': 'Plain'};
    expect(identical(i18n.localizeManifest(m), m), isTrue);
  });

  test("Chrome's refusals", () {
    void refuses(
      Map<String, Object?> files, {
      Map<String, dynamic>? manifest,
    }) => expect(
      () => _load(files, manifest: manifest),
      throwsA(isA<FormatException>()),
    );

    // default_locale without _locales, and _locales without default_locale.
    refuses(const <String, Object?>{});
    refuses(
      <String, Object?>{
        '_locales/en/messages.json': _msgs(<String, String>{'a': 'b'}),
      },
      manifest: <String, dynamic>{'name': 'x'},
    );
    // The default locale's catalog must exist.
    refuses(<String, Object?>{
      '_locales/fr/messages.json': _msgs(<String, String>{'a': 'b'}),
    });
    // Bad JSON, bad names, missing message, reserved collision.
    refuses(<String, Object?>{'_locales/en/messages.json': '{'});
    refuses(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{'bad-name': 'b'}),
    });
    refuses(<String, Object?>{
      '_locales/en/messages.json': <String, Object?>{
        'a': <String, String>{'description': 'no message'},
      },
    });
    refuses(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{'@@ui_locale': 'x'}),
    });
    // A placeholder that is used but not defined.
    refuses(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{'a': r'Hello $who$'}),
    });
  });

  test('a byte-order mark is allowed', () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json':
          '﻿${jsonEncode(_msgs(<String, String>{'appName': 'BOM'}))}',
    });
    expect(i18n.messages['appname'], 'BOM');
  });

  test("localizeManifest: Chrome's keys only, plus current_locale", () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{
        'appName': 'Grammar Checker',
        'short': 'GC',
        'desc': 'Checks grammar',
        'title': 'Check',
        'cmd': 'Run check',
        'other': 'NOT LOCALIZED',
      }),
    });
    final out = i18n.localizeManifest(<String, dynamic>{
      'name': '__MSG_appName__',
      'short_name': '__MSG_short__',
      'description': '__MSG_desc__',
      'default_locale': 'en',
      'action': <String, dynamic>{'default_title': '__MSG_title__'},
      'commands': <String, dynamic>{
        'run': <String, dynamic>{'description': '__MSG_cmd__'},
      },
      'homepage_url': '__MSG_other__',
    });
    expect(out['name'], 'Grammar Checker');
    expect(out['short_name'], 'GC');
    expect(out['description'], 'Checks grammar');
    expect((out['action'] as Map)['default_title'], 'Check');
    expect(
      ((out['commands'] as Map)['run'] as Map)['description'],
      'Run check',
    );
    expect(out['homepage_url'], '__MSG_other__');
    expect(out['current_locale'], 'en_GB');

    expect(
      () => i18n.localizeManifest(<String, dynamic>{
        'name': '__MSG_missing__',
        'default_locale': 'en',
      }),
      throwsA(isA<FormatException>()),
    );
  });

  test('lenient localization (CSS) stops at an unknown message', () {
    final i18n = _load(<String, Object?>{
      '_locales/en/messages.json': _msgs(<String, String>{'a': 'A'}),
    });
    expect(
      i18n.localize('__MSG_a__ __MSG_nope__ __MSG_a__', lenient: true),
      'A __MSG_nope__ __MSG_a__',
    );
    expect(i18n.localize('not__MSG_ a name__MSG_a__'), 'not__MSG_ a nameA');
  });
}
