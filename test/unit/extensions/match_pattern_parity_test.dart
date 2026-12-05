import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/mv3_manifest.dart';

/// Dart half of the match-pattern parity suite. The same cases run against
/// the Kotlin `ExtensionPatternMatcher` (which decides content-script
/// injection on the device) in android/app/src/test, so the two matchers
/// cannot drift apart.
void main() {
  final fixture = jsonDecode(
    File('test/fixtures/match_pattern_cases.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  test('fixture has cases', () => expect(cases, isNotEmpty));

  for (final c in cases) {
    final pattern = c['pattern'] as String;
    final url = c['url'] as String;
    final expected = c['expected'] as bool;
    test('$pattern ${expected ? 'matches' : 'does not match'} $url', () {
      expect(MatchPattern.parse(pattern).matches(url), expected);
    });
  }
}
