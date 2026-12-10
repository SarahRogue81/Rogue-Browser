import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/dnr_compiler.dart';

void main() {
  const extId = 'abcdefghijklmnopabcdefghijklmnop';

  group('DnrCompiler & DnrEvaluator positive cases', () {
    test('compiles and evaluates unpacked_dnr_blocker/rules.json accurately', () async {
      final rulesJson = await File(
        'test/fixtures/e2e/unpacked_dnr_blocker/rules.json',
      ).readAsString();
      final rules = DnrCompiler.compileJsonString(rulesJson, extensionId: extId);
      expect(rules, hasLength(4));

      // Rule 1: ||ads.sarah-rogue.me^ on script/image/xmlhttprequest
      final blockAdScript = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://ads.sarah-rogue.me/banner.js',
          resourceType: 'script',
        ),
      );
      expect(blockAdScript.isBlocked, isTrue);

      final blockSubAdImg = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://sub.ads.sarah-rogue.me/ad.png',
          resourceType: 'image',
        ),
      );
      expect(blockSubAdImg.isBlocked, isTrue);

      final allowBadAds = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://badads.sarah-rogue.me/a.js',
          resourceType: 'script',
        ),
      );
      expect(allowBadAds.decision, DnrDecision.noMatch);

      final allowMainFrameAds = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://ads.sarah-rogue.me/page',
          resourceType: 'main_frame',
        ),
      );
      expect(allowMainFrameAds.decision, DnrDecision.noMatch);

      // Rule 2: *://tracking.example.net/pixel*
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://tracking.example.net/pixel.gif?t=1',
            resourceType: 'image',
          ),
        ).isBlocked,
        isTrue,
      );

      // Rule 3: redirect beacon.js -> stub.js
      final redirectBeacon = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://analytics.example.org/beacon.js',
          resourceType: 'script',
        ),
      );
      expect(redirectBeacon.isRedirected, isTrue);
      expect(redirectBeacon.redirectUrl, 'https://clean.example.org/stub.js');

      // Rule 4: redirect malware landing -> chrome-extension://<extId>/blocked.html
      final redirectMalware = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://malware.example.test/landing',
          resourceType: 'main_frame',
        ),
      );
      expect(redirectMalware.isRedirected, isTrue);
      expect(
        redirectMalware.redirectUrl,
        'chrome-extension://$extId/blocked.html',
      );
    });

    test('enforces priority and allow vs block precedence', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 2,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{'urlFilter': '||blocked.test^'},
          },
          <String, dynamic>{
            'id': 2,
            'priority': 2,
            'action': <String, dynamic>{'type': 'allow'},
            'condition': <String, dynamic>{'urlFilter': '||blocked.test/ok'},
          },
          <String, dynamic>{
            'id': 3,
            'priority': 1,
            'action': <String, dynamic>{'type': 'allow'},
            'condition': <String, dynamic>{'urlFilter': '||blocked.test/low'},
          },
        ],
        extensionId: extId,
      );

      // Equal priority: allow > block
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(url: 'https://blocked.test/ok'),
        ).decision,
        DnrDecision.allow,
      );

      // Lower priority allow cannot override higher priority block
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(url: 'https://blocked.test/low'),
        ).decision,
        DnrDecision.block,
      );
    });

    test('supports upgradeScheme and regexFilter + regexSubstitution', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 1,
            'action': <String, dynamic>{'type': 'upgradeScheme'},
            'condition': <String, dynamic>{'urlFilter': '||insecure.sarah-rogue.me^'},
          },
          <String, dynamic>{
            'id': 2,
            'priority': 2,
            'action': <String, dynamic>{
              'type': 'redirect',
              'redirect': <String, dynamic>{
                'regexSubstitution': r'https://mirror.sarah-rogue.me/\1',
              },
            },
            'condition': <String, dynamic>{
              'regexFilter': r'^https://cdn\.sarah-rogue\.me/v1/(.*)$',
            },
          },
        ],
        extensionId: extId,
      );

      final upgraded = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(url: 'http://insecure.sarah-rogue.me/a'),
      );
      expect(upgraded.decision, DnrDecision.upgradeScheme);
      expect(upgraded.redirectUrl, 'https://insecure.sarah-rogue.me/a');

      final alreadyHttps = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(url: 'https://insecure.sarah-rogue.me/a'),
      );
      expect(alreadyHttps.decision, DnrDecision.noMatch);

      final regexSub = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(url: 'https://cdn.sarah-rogue.me/v1/lib.js'),
      );
      expect(regexSub.decision, DnrDecision.redirect);
      expect(regexSub.redirectUrl, 'https://mirror.sarah-rogue.me/lib.js');
    });

    test('supports modifyHeaders and applyHeaderModifications', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 1,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Test',
                  'operation': 'set',
                  'value': 'one',
                },
                <String, dynamic>{
                  'header': 'Accept',
                  'operation': 'append',
                  'value': 'application/json',
                },
                <String, dynamic>{
                  'header': 'Referer',
                  'operation': 'remove',
                },
              ],
              'responseHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Frame-Options',
                  'operation': 'remove',
                },
              ],
            },
            'condition': <String, dynamic>{'urlFilter': '||api.sarah-rogue.me^'},
          },
        ],
        extensionId: extId,
      );

      final res = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(url: 'https://api.sarah-rogue.me/v1'),
      );
      expect(res.requestHeaderOps, hasLength(3));
      expect(res.responseHeaderOps, hasLength(1));

      final modifiedReq = DnrEvaluator.applyHeaderModifications(
        const <String, String>{
          'Accept': 'text/plain',
          'referer': 'https://origin.test/',
        },
        res.requestHeaderOps,
      );
      expect(modifiedReq['X-Test'], 'one');
      expect(modifiedReq['Accept'], 'text/plain, application/json');
      expect(modifiedReq.containsKey('referer'), isFalse);
    });

    test('supports initiatorDomains, requestMethods, case sensitivity, and native round-trip', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 10,
            'priority': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'urlFilter': '|https://exact.sarah-rogue.me/CaseSensitive|',
              'isUrlFilterCaseSensitive': true,
              'initiatorDomains': <String>['publisher.com'],
              'excludedInitiatorDomains': <String>['vip.publisher.com'],
              'requestMethods': <String>['POST'],
            },
          },
        ],
        extensionId: extId,
      );

      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://exact.sarah-rogue.me/CaseSensitive',
            method: 'post',
            initiatorUrl: 'https://news.publisher.com/article',
          ),
        ).isBlocked,
        isTrue,
      );

      // Excluded initiator domain
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://exact.sarah-rogue.me/CaseSensitive',
            method: 'POST',
            initiatorUrl: 'https://vip.publisher.com/article',
          ),
        ).isBlocked,
        isFalse,
      );

      // Case mismatch
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://exact.sarah-rogue.me/casesensitive',
            method: 'POST',
            initiatorUrl: 'https://publisher.com/',
          ),
        ).isBlocked,
        isFalse,
      );

      // Native JSON round-trip
      final payload = DnrCompiler.toNativeRulesPayload(rules);
      final roundTripped = CompiledDnrRule.fromNativeJson(payload.first);
      expect(roundTripped.id, 10);
      expect(roundTripped.compiledUrlRegex, rules.first.compiledUrlRegex);
      expect(roundTripped.isUrlFilterCaseSensitive, isTrue);
    });

    test('supports domainType, requestDomains, legacy domains, and allow + higher-priority modifyHeaders', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 1,
            'action': <String, dynamic>{'type': 'allow'},
            'condition': <String, dynamic>{
              'urlFilter': '||cdn.third.test^',
              'domainType': 'thirdParty',
              'domains': <String>['site.test'],
              'excludedDomains': <String>['blocked.site.test'],
            },
          },
          <String, dynamic>{
            'id': 2,
            'priority': 5,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{'header': 'X-Allowed', 'operation': 'set', 'value': '1'},
              ],
            },
            'condition': <String, dynamic>{
              'requestDomains': <String>['cdn.third.test'],
              'excludedRequestDomains': <String>['skip.cdn.third.test'],
            },
          },
        ],
        extensionId: extId,
      );

      final res = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://cdn.third.test/lib.js',
          initiatorUrl: 'https://app.site.test/home',
        ),
      );
      expect(res.decision, DnrDecision.allow);
      expect(res.requestHeaderOps, hasLength(1));

      final excludedRes = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(
          url: 'https://skip.cdn.third.test/lib.js',
          initiatorUrl: 'https://blocked.site.test/home',
        ),
      );
      expect(excludedRes.decision, DnrDecision.noMatch);
      expect(excludedRes.requestHeaderOps, isEmpty);
    });

    test('higher-priority modifyHeaders rules win for set/remove and append in ascending priority', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 10,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Test',
                  'operation': 'set',
                  'value': 'high-priority',
                },
                <String, dynamic>{
                  'header': 'X-Removed-By-High',
                  'operation': 'remove',
                },
                <String, dynamic>{
                  'header': 'X-Restored-By-High',
                  'operation': 'set',
                  'value': 'restored',
                },
                <String, dynamic>{
                  'header': 'Accept',
                  'operation': 'append',
                  'value': 'high-accept',
                },
              ],
            },
            'condition': <String, dynamic>{'urlFilter': '||api.sarah-rogue.me^'},
          },
          <String, dynamic>{
            'id': 2,
            'priority': 5,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Test',
                  'operation': 'set',
                  'value': 'low-priority',
                },
                <String, dynamic>{
                  'header': 'X-Removed-By-High',
                  'operation': 'set',
                  'value': 'should-be-removed',
                },
                <String, dynamic>{
                  'header': 'X-Restored-By-High',
                  'operation': 'remove',
                },
                <String, dynamic>{
                  'header': 'Accept',
                  'operation': 'append',
                  'value': 'low-accept',
                },
              ],
            },
            'condition': <String, dynamic>{'urlFilter': '||api.sarah-rogue.me^'},
          },
          // Equal priority tie-breaker: smaller rule id (3) beats larger rule id (4)
          <String, dynamic>{
            'id': 4,
            'priority': 7,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Tie',
                  'operation': 'set',
                  'value': 'from-id-4',
                },
              ],
            },
            'condition': <String, dynamic>{'urlFilter': '||api.sarah-rogue.me^'},
          },
          <String, dynamic>{
            'id': 3,
            'priority': 7,
            'action': <String, dynamic>{
              'type': 'modifyHeaders',
              'requestHeaders': <Map<String, dynamic>>[
                <String, dynamic>{
                  'header': 'X-Tie',
                  'operation': 'set',
                  'value': 'from-id-3',
                },
              ],
            },
            'condition': <String, dynamic>{'urlFilter': '||api.sarah-rogue.me^'},
          },
        ],
        extensionId: extId,
      );

      final res = DnrEvaluator.evaluate(
        rules,
        const DnrRequestContext(url: 'https://api.sarah-rogue.me/v1'),
      );
      final headers = DnrEvaluator.applyHeaderModifications(
        const <String, String>{
          'Accept': 'text/plain',
          'X-Restored-By-High': 'orig',
        },
        res.requestHeaderOps,
      );

      expect(headers['X-Test'], 'high-priority');
      expect(headers.containsKey('X-Removed-By-High'), isFalse);
      expect(headers['X-Restored-By-High'], 'restored');
      expect(headers['X-Tie'], 'from-id-3');
      expect(headers['Accept'], 'text/plain, low-accept, high-accept');
    });

    test('matches requestDomains on URLs containing spaces and pipes in query strings', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'requestDomains': <String>['sarah-rogue.me'],
            },
          },
        ],
        extensionId: extId,
      );

      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://sarah-rogue.me/search?q=hello world',
          ),
        ).isBlocked,
        isTrue,
      );
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(
            url: 'https://sarah-rogue.me/api?q=a|b',
          ),
        ).isBlocked,
        isTrue,
      );
    });

    test('normalizes IPv6 [::1] and ::1 in requestDomains/initiatorDomains and rejects non-numeric ports', () {
      final bareIpv6Rule = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'priority': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'requestDomains': <String>['::1'],
            },
          },
        ],
        extensionId: extId,
      );
      final bracketedIpv6Rule = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 2,
            'priority': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'requestDomains': <String>['[::1]'],
              'initiatorDomains': <String>['[::1]'],
              'domainType': 'firstParty',
            },
          },
        ],
        extensionId: extId,
      );
      final domainRule = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 3,
            'priority': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'requestDomains': <String>['sarah-rogue.me'],
            },
          },
        ],
        extensionId: extId,
      );

      expect(
        DnrEvaluator.evaluate(
          bareIpv6Rule,
          const DnrRequestContext(url: 'http://[::1]:8080/test'),
        ).isBlocked,
        isTrue,
      );
      expect(
        DnrEvaluator.evaluate(
          bracketedIpv6Rule,
          const DnrRequestContext(
            url: 'http://[::1]:8080/test',
            initiatorUrl: 'http://[::1]/app',
          ),
        ).isBlocked,
        isTrue,
      );
      expect(
        DnrEvaluator.evaluate(
          domainRule,
          const DnrRequestContext(url: 'http://sarah-rogue.me:abc/test'),
        ).decision,
        DnrDecision.noMatch,
      );
    });
  });

  group('DnrCompiler negative validation', () {
    test('rejects invalid rulesets and malformed rule definitions', () {
      expect(
        () => DnrCompiler.compileJsonString('{"not": "a list"}', extensionId: extId),
        throwsA(isA<DnrCompileException>()),
      );

      final invalidRules = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 0,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'priority': 0,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'unknownAction'},
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{
            'type': 'redirect',
            'redirect': <String, dynamic>{},
          },
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{
            'type': 'modifyHeaders',
            'requestHeaders': <Map<String, dynamic>>[],
          },
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{
            'type': 'modifyHeaders',
            'requestHeaders': <Map<String, dynamic>>[
              <String, dynamic>{'header': 'X-A', 'operation': 'set'},
            ],
          },
          'condition': <String, dynamic>{'urlFilter': '||a.com'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'urlFilter': '||a.com',
            'regexFilter': '.*',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{'regexFilter': '[unclosed'},
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue.me/{id}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue.me/{}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue.me/a{,3}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue.me/a{5,2}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/[a[b]',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/(?<my_group>abc)',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/(?<1bad>abc)',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/\u{41}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/a{2147483648}',
          },
        },
        <String, dynamic>{
          'id': 1,
          'action': <String, dynamic>{'type': 'block'},
          'condition': <String, dynamic>{
            'regexFilter': r'https://sarah-rogue\.me/a{1,2147483648}',
          },
        },
      ];

      for (final raw in invalidRules) {
        expect(
          () => DnrCompiler.compileRule(raw, extensionId: extId),
          throwsA(isA<DnrCompileException>()),
          reason: jsonEncode(raw),
        );
      }

      // Duplicate IDs
      expect(
        () => DnrCompiler.compileRules(
          const <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 5,
              'action': <String, dynamic>{'type': 'block'},
              'condition': <String, dynamic>{'urlFilter': '||a.com'},
            },
            <String, dynamic>{
              'id': 5,
              'action': <String, dynamic>{'type': 'block'},
              'condition': <String, dynamic>{'urlFilter': '||b.com'},
            },
          ],
          extensionId: extId,
        ),
        throwsA(isA<DnrCompileException>()),
      );
    });

    test('accepts valid quantifiers, escaped braces, braces in character classes, Java named groups, and lookbehinds', () {
      final rules = DnrCompiler.compileRules(
        const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'regexFilter': r'^https://sarah-rogue\.me/v[0-9]{1,3}/a{2}/b{1,}/\{id\}/[{id}]$',
            },
          },
          <String, dynamic>{
            'id': 2,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'regexFilter': r'^https://sarah-rogue\.me/(?<myGroup1>abc)/(?<=abc/)ok$',
            },
          },
        ],
        extensionId: extId,
      );
      expect(rules, hasLength(2));
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(url: 'https://sarah-rogue.me/v12/aa/bbb/{id}/i'),
        ).isBlocked,
        isTrue,
      );
      expect(
        DnrEvaluator.evaluate(
          rules,
          const DnrRequestContext(url: 'https://sarah-rogue.me/abc/ok'),
        ).isBlocked,
        isTrue,
      );
    });
  });

  group('DnrCompiler.compileJsonStringLenient (Chrome static ruleset semantics)', () {
    test('skips invalid rules but keeps valid ones', () {
      final result = DnrCompiler.compileJsonStringLenient(
        jsonEncode(<Object?>[
          <String, Object?>{
            'id': 1,
            'action': <String, Object?>{'type': 'block'},
            'condition': <String, Object?>{'urlFilter': '||ads.sarah-rogue.me^'},
          },
          <String, Object?>{
            'id': 2,
            'action': <String, Object?>{'type': 'bogus_invalid_action'},
          },
          'not-an-object',
          <String, Object?>{
            'id': 1,
            'action': <String, Object?>{'type': 'block'},
            'condition': <String, Object?>{'urlFilter': 'dup'},
          },
        ]),
        extensionId: 'ext',
      );
      expect(result.rules.map((r) => r.id), <int>[1]);
      expect(result.skipped, hasLength(3));
    });

    test('still rejects malformed JSON and non-array roots', () {
      expect(
        () => DnrCompiler.compileJsonStringLenient('{oops', extensionId: 'e'),
        throwsA(isA<DnrCompileException>()),
      );
      expect(
        () => DnrCompiler.compileJsonStringLenient('{}', extensionId: 'e'),
        throwsA(isA<DnrCompileException>()),
      );
    });
  });
}
