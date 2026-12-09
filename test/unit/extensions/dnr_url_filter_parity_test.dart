import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/dnr_compiler.dart';

/// Dart half of the DNR urlFilter parity suite. The Dart compiler turns
/// urlFilter into the regex the device uses; the Kotlin interceptor has its
/// own fallback compiler. Both run test/fixtures/dnr_url_filter_cases.json
/// (Kotlin side: DnrRequestInterceptorTest in android/app/src/test).
void main() {
  final fixture = jsonDecode(
    File('test/fixtures/dnr_url_filter_cases.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  test('fixture has cases', () => expect(cases, isNotEmpty));

  for (final c in cases) {
    final filter = c['filter'] as String;
    final caseSensitive = c['caseSensitive'] as bool? ?? false;
    final regex = RegExp(
      DnrCompiler.compileUrlFilterToRegex(filter),
      caseSensitive: caseSensitive,
    );
    for (final url in (c['match'] as List).cast<String>()) {
      test('"$filter" matches $url', () => expect(regex.hasMatch(url), isTrue));
    }
    for (final url in (c['noMatch'] as List).cast<String>()) {
      test('"$filter" does not match $url',
          () => expect(regex.hasMatch(url), isFalse));
    }
  }
}
