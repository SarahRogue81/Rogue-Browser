import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/contracts/persistence_port.dart';
import 'package:rogue_browser/src/extensions/extension_alarms.dart';
import 'package:rogue_browser/src/extensions/extension_service.dart';
import 'package:rogue_browser/src/extensions/mv3_manifest.dart';

void main() {
  group('ExtensionAlarms', () {
    late InMemoryPersistenceStore store;
    late List<(String, String, Map<String, dynamic>)> fired;
    var now = DateTime.utc(2026, 1, 1);

    ExtensionAlarms make() => ExtensionAlarms(
          store: store,
          onAlarm: (p, e, a) => fired.add((p, e, a)),
          now: () => now,
        );

    setUp(() {
      store = InMemoryPersistenceStore();
      fired = <(String, String, Map<String, dynamic>)>[];
      now = DateTime.utc(2026, 1, 1);
    });

    test('a due alarm fires only while its extension runs', () async {
      final alarms = make();
      final due = now.millisecondsSinceEpoch - 1000;
      await alarms.create('p', 'ext', <Object?>[
        'once',
        <String, Object?>{'when': due},
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fired, isEmpty, reason: 'not running yet');

      await alarms.syncActive('p', <String>['ext']);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fired.single.$3, <String, dynamic>{
        'name': 'once',
        'scheduledTime': due.toDouble(),
      });
      expect(await alarms.getAll('p', 'ext'), isEmpty,
          reason: 'a one-off alarm is gone once it fires');
      alarms.dispose();
    });

    test('a periodic alarm reschedules, and survives a restart', () async {
      final alarms = make();
      await alarms.syncActive('p', <String>['ext']);
      final due = now.millisecondsSinceEpoch - 120000;
      await alarms.create('p', 'ext', <Object?>[
        'tick',
        <String, Object?>{'when': due, 'periodInMinutes': 1},
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fired, hasLength(1));
      final next = (await alarms.get('p', 'ext', 'tick'))!;
      // Past due by more than a period: next run is a period from now.
      expect(next['scheduledTime'], now.millisecondsSinceEpoch + 60000.0);
      alarms.dispose();

      final restarted = make();
      expect((await restarted.get('p', 'ext', 'tick'))!['periodInMinutes'], 1);
      await restarted.removeExtension('ext');
      expect(await restarted.getAll('p', 'ext'), isEmpty);
      expect(await store.listKeys(prefix: 'ext_alarms_ext_'), isEmpty);
      restarted.dispose();
    });

    test('at most 500 alarms per extension', () async {
      final alarms = make();
      for (var i = 0; i < ExtensionAlarms.maxAlarms; i++) {
        await alarms.create('p', 'ext', <Object?>[
          'a$i',
          <String, Object?>{'delayInMinutes': 5},
        ]);
      }
      await expectLater(
        alarms.create('p', 'ext', <Object?>[
          'one more',
          <String, Object?>{'delayInMinutes': 5},
        ]),
        throwsA(isA<ExtensionApiException>()),
      );
      // Replacing an existing alarm is still allowed.
      await alarms.create('p', 'ext', <Object?>[
        'a0',
        <String, Object?>{'delayInMinutes': 9},
      ]);
      alarms.dispose();
    });
  });

  group('MatchPattern.contains', () {
    bool contains(String a, String b) =>
        MatchPattern.parse(a).contains(MatchPattern.parse(b));

    test('follows URLPattern::Contains', () {
      expect(contains('<all_urls>', 'https://a.com/*'), isTrue);
      expect(contains('https://a.com/*', '<all_urls>'), isFalse);
      expect(contains('*://*/*', 'https://a.com/x'), isTrue);
      expect(contains('*://*/*', 'file:///x'), isFalse);
      expect(contains('https://*.a.com/*', 'https://b.a.com/*'), isTrue);
      expect(contains('https://*.a.com/*', 'https://*.b.a.com/*'), isTrue);
      expect(contains('https://*.a.com/*', 'https://a.com/*'), isTrue);
      expect(contains('https://b.a.com/*', 'https://*.a.com/*'), isFalse);
      expect(contains('https://a.com/*', 'http://a.com/*'), isFalse);
      expect(contains('https://a.com/x/*', 'https://a.com/*'), isFalse);
      expect(contains('https://a.com/*', 'https://a.com/x/*'), isTrue);
      expect(contains('https://a.com:8080/*', 'https://a.com/*'), isFalse);
      expect(contains('https://a.com/*', 'https://a.com:8080/*'), isTrue);
    });
  });
}
