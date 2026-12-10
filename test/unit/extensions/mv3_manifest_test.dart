import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/crx3_parser.dart';
import 'package:rogue_browser/src/extensions/mv3_manifest.dart';

void main() {
  group('Mv3Manifest positive parsing', () {
    test('parses unpacked_content_popup/manifest.json into ExtensionRecord', () async {
      final rawJson = await File(
        'test/fixtures/e2e/unpacked_content_popup/manifest.json',
      ).readAsString();
      final manifest = Mv3Manifest.parseJsonString(rawJson);

      expect(manifest.manifestVersion, 3);
      expect(manifest.name, 'Rogue E2E Content & Popup');
      expect(manifest.version, '1.2.0');
      expect(manifest.permissions, <String>['storage', 'tabs']);
      expect(manifest.hostPermissions, <String>['<all_urls>']);
      expect(manifest.action?.defaultPopup, 'popup.html');
      expect(manifest.bestIconPath, 'icon48.png');
      expect(manifest.contentScripts, hasLength(3));

      final record = manifest.toExtensionRecord(
        id: 'abcdefghijklmnopabcdefghijklmnop',
        installPath: '/tmp/ext1',
      );
      expect(record.popupPath, 'popup.html');
      expect(record.iconPath, 'icon48.png');
      expect(record.contentScripts[0].runAt, 'document_start');
      expect(record.contentScripts[0].cssFiles, <String>['content.css']);
      expect(record.contentScripts[1].runAt, 'document_end');
      expect(record.contentScripts[2].runAt, 'document_idle');
    });

    test('parses unpacked_dnr_blocker/manifest.json and enabled DNR files', () async {
      final rawJson = await File(
        'test/fixtures/e2e/unpacked_dnr_blocker/manifest.json',
      ).readAsString();
      final manifest = Mv3Manifest.parseJsonString(rawJson);

      expect(manifest.name, 'Rogue E2E DNR Blocker');
      expect(manifest.permissions, <String>['declarativeNetRequest']);
      expect(manifest.enabledDnrRuleFiles, <String>['rules.json']);
    });

    test('supports string default_icon, background.service_worker, and web_accessible_resources', () {
      final manifest = Mv3Manifest.parseJsonString(jsonEncode(<String, dynamic>{
        'manifest_version': 3,
        'name': 'Full MV3',
        'version': '2.0.1',
        'action': <String, dynamic>{
          'default_popup': '/ui/popup.html',
          'default_icon': '/icons/icon.png',
        },
        'background': <String, dynamic>{
          'service_worker': '/bg/sw.js',
          'type': 'module',
        },
        'web_accessible_resources': <Map<String, dynamic>>[
          <String, dynamic>{
            'resources': <String>['assets/*.png', 'injected.js'],
            'matches': <String>['https://*.sarah-rogue.me/*'],
            'extension_ids': <String>['pppppppppppppppppppppppppppppppp'],
          },
        ],
      }));

      expect(manifest.bestIconPath, 'icons/icon.png');
      expect(manifest.backgroundServiceWorker, 'bg/sw.js');
      expect(manifest.backgroundType, 'module');
      expect(
        manifest.isWebAccessibleResource(
          'assets/logo.png',
          initiatorUrl: 'https://sub.sarah-rogue.me/page',
        ),
        isTrue,
      );
      expect(
        manifest.isWebAccessibleResource(
          'assets/logo.png',
          initiatorUrl: 'https://other.org/page',
        ),
        isFalse,
      );
      expect(
        manifest.isWebAccessibleResource(
          'injected.js',
          initiatorUrl: 'chrome-extension://pppppppppppppppppppppppppppppppp/bg.html',
        ),
        isTrue,
      );
      expect(
        manifest.isWebAccessibleResource(
          'injected.js',
          initiatorUrl: 'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/bg.html',
        ),
        isFalse,
      );
    });

    test('isWebAccessibleResource rejects .. traversal, drive prefixes, and NUL bytes', () {
      final manifest = Mv3Manifest.parseJsonString(jsonEncode(<String, dynamic>{
        'manifest_version': 3,
        'name': 'WAR Traversal Test',
        'version': '1.0.0',
        'web_accessible_resources': <Map<String, dynamic>>[
          <String, dynamic>{
            'resources': <String>['sub/*', '*'],
            'matches': <String>['https://sarah-rogue.me/*'],
          },
        ],
      }));

      expect(
        manifest.isWebAccessibleResource(
          'sub/allowed.txt',
          initiatorUrl: 'https://sarah-rogue.me/page',
        ),
        isTrue,
      );

      for (final unsafe in <String>[
        'sub/../secret.txt',
        '../secret.txt',
        r'sub\..\secret.txt',
        r'C:\secret.txt',
        '/C:/secret.txt',
        './C:/secret.txt',
        '/./C:/secret.txt',
        './//C:/secret.txt',
        'sub/%2e%2e/secret.txt',
        'sub/%2E%2E/secret.txt',
        'sub%2f..%2fsecret.txt',
        'sub%5c..%5csecret.txt',
        '/%43:/secret.txt',
        'sub/%252e%252e/secret.txt',
        'sub/bad%00.txt',
        'sub/bad\x00.txt',
      ]) {
        expect(
          manifest.isWebAccessibleResource(
            unsafe,
            initiatorUrl: 'https://sarah-rogue.me/page',
          ),
          isFalse,
          reason: 'Should reject unsafe WAR resource "$unsafe"',
        );
      }
      expect(
        manifest.isWebAccessibleResource(
          'sub/logo%201.png',
          initiatorUrl: 'https://sarah-rogue.me/page',
        ),
        isTrue,
      );
    });

    test('matchingContentScripts respects matches, exclude_matches, and runAt', () async {
      final rawJson = await File(
        'test/fixtures/e2e/unpacked_content_popup/manifest.json',
      ).readAsString();
      final manifest = Mv3Manifest.parseJsonString(rawJson);

      // https://sub.sarah-rogue.me/page matches start, end, idle
      expect(
        manifest.matchingContentScripts(
          'https://sub.sarah-rogue.me/page',
          runAt: 'document_start',
        ),
        hasLength(1),
      );
      expect(
        manifest.matchingContentScripts(
          'https://sub.sarah-rogue.me/page',
          runAt: 'document_end',
        ),
        hasLength(1),
      );
      expect(
        manifest.matchingContentScripts(
          'https://sub.sarah-rogue.me/page',
          runAt: 'document_idle',
        ),
        hasLength(1),
      );

      // https://admin.sarah-rogue.me/panel is excluded by all three
      expect(
        manifest.matchingContentScripts('https://admin.sarah-rogue.me/panel'),
        isEmpty,
      );

      // http://sarah-rogue.me matches start (http://*.sarah-rogue.me/*) and idle (<all_urls>), not end
      expect(
        manifest.matchingContentScripts(
          'http://sarah-rogue.me',
          runAt: 'document_start',
        ),
        hasLength(1),
      );
      expect(
        manifest.matchingContentScripts(
          'http://sarah-rogue.me',
          runAt: 'document_end',
        ),
        isEmpty,
      );
    });
  });

  group('MatchPattern semantics', () {
    test('<all_urls> matches web/file/ftp and rejects internal schemes', () {
      final pattern = MatchPattern.parse('<all_urls>');
      expect(pattern.matches('http://sarah-rogue.me'), isTrue);
      expect(pattern.matches('https://sarah-rogue.me/path?q=1'), isTrue);
      expect(pattern.matches('file:///sdcard/index.html'), isTrue);
      expect(pattern.matches('ftp://files.sarah-rogue.me/pub'), isTrue);

      expect(pattern.matches('rb://settings'), isFalse);
      expect(pattern.matches('chrome://extensions'), isFalse);
      expect(pattern.matches('chrome-extension://abcdefghijklmnopabcdefghijklmnop/popup.html'), isFalse);
      expect(pattern.matches('about:blank'), isFalse);
      expect(pattern.matches('javascript:alert(1)'), isFalse);
    });

    test('wildcard host and path matching handle subdomains and queries', () {
      final pattern = MatchPattern.parse('*://*.sarah-rogue.me/*');
      expect(pattern.matches('http://sarah-rogue.me'), isTrue);
      expect(pattern.matches('https://sarah-rogue.me/'), isTrue);
      expect(pattern.matches('https://sub.sarah-rogue.me/a/b?x=1#frag'), isTrue);

      expect(pattern.matches('https://notsarah-rogue.me/'), isFalse);
      expect(pattern.matches('https://sarah-rogue.me.evil.org/'), isFalse);
      expect(pattern.matches('ftp://sarah-rogue.me/'), isFalse);
    });

    test('matches bracketed IPv6 hosts such as [::1] with or without port', () {
      final ipv6Pattern = MatchPattern.parse('http://[::1]/*');
      expect(ipv6Pattern.matches('http://[::1]:8080/test'), isTrue);
      expect(ipv6Pattern.matches('http://[::1]/test'), isTrue);
      expect(ipv6Pattern.matches('http://[2001:db8::1]/test'), isFalse);
      expect(ipv6Pattern.matches('https://[::1]:8080/test'), isFalse);
    });

    test('accepts ports as Chrome does', () {
      expect(MatchPattern.parse('http://localhost:8000/*').port, 8000);
      expect(MatchPattern.parse('http://localhost:*/*').port, isNull);
      expect(MatchPattern.parse('http://*:*/*').port, isNull);
      expect(MatchPattern.parse('http://[::1]:80/*').host, '[::1]');
      expect(
        Mv3Manifest.parseJsonString(
          jsonEncode(<String, Object?>{
            'manifest_version': 3,
            'name': 'Ports',
            'version': '1',
            'content_scripts': <Object?>[
              <String, Object?>{
                'matches': <String>[
                  'http://localhost:8000/*/webextension/premium-announcement*',
                ],
                'js': <String>['a.js'],
              },
            ],
          }),
        ).contentScripts.single.matches,
        hasLength(1),
      );
    });

    test('rejects invalid match patterns', () {
      for (final bad in <String>[
        '',
        'http://a.com:/*',
        'http://a.com:abc/*',
        'http://a.com:65536/*',
        'http://a:b:80/*',
        'https://foo*/*',
        'https://*./*',
        'chrome://*/*',
        'https://sarah-rogue.me',
        'file://host/path',
        'http://[]/*',
      ]) {
        expect(
          () => MatchPattern.parse(bad),
          throwsA(isA<Mv3ManifestException>()),
          reason: bad,
        );
      }
    });
  });

  group('Mv3Manifest negative cases', () {
    test('rejects mv2_unsupported.crx and malformed_manifest.crx fixtures', () async {
      final mv2Bytes =
          await File('test/fixtures/e2e/mv2_unsupported.crx').readAsBytes();
      final mv2Pkg = Crx3Parser.parseBytes(mv2Bytes);
      expect(
        () => Mv3Manifest.parseJsonString(
          utf8.decode(mv2Pkg.entries['manifest.json']!),
        ),
        throwsA(isA<Mv3ManifestException>()),
      );

      final malformedBytes =
          await File('test/fixtures/e2e/malformed_manifest.crx').readAsBytes();
      final malformedPkg = Crx3Parser.parseBytes(malformedBytes);
      expect(
        () => Mv3Manifest.parseJsonString(
          utf8.decode(malformedPkg.entries['manifest.json']!),
        ),
        throwsA(isA<Mv3ManifestException>()),
      );
    });

    test('rejects missing name/version, invalid run_at, and empty content_scripts matches', () {
      expect(
        () => Mv3Manifest.parseMap(const <String, dynamic>{
          'manifest_version': 3,
          'version': '1.0',
        }),
        throwsA(isA<Mv3ManifestException>()),
      );
      expect(
        () => Mv3Manifest.parseMap(const <String, dynamic>{
          'manifest_version': 3,
          'name': 'App',
        }),
        throwsA(isA<Mv3ManifestException>()),
      );
      expect(
        () => Mv3Manifest.parseMap(const <String, dynamic>{
          'manifest_version': 3,
          'name': 'App',
          'version': '1.0',
          'content_scripts': <Map<String, dynamic>>[
            <String, dynamic>{
              'matches': <String>['https://sarah-rogue.me/*'],
              'run_at': 'invalid_phase',
            },
          ],
        }),
        throwsA(isA<Mv3ManifestException>()),
      );
      expect(
        () => Mv3Manifest.parseMap(const <String, dynamic>{
          'manifest_version': 3,
          'name': 'App',
          'version': '1.0',
          'content_scripts': <Map<String, dynamic>>[
            <String, dynamic>{
              'matches': <String>[],
            },
          ],
        }),
        throwsA(isA<Mv3ManifestException>()),
      );
    });

    test('reads each content script\'s world, ISOLATED by default', () {
      Map<String, dynamic> manifest(Object? world) => <String, dynamic>{
        'manifest_version': 3,
        'name': 'App',
        'version': '1.0',
        'content_scripts': <Map<String, dynamic>>[
          <String, dynamic>{
            'matches': <String>['https://sarah-rogue.me/*'],
            'js': <String>['a.js'],
            'world': ?world,
          },
        ],
      };
      expect(
        Mv3Manifest.parseMap(manifest(null)).contentScripts.single.world,
        'ISOLATED',
      );
      expect(
        Mv3Manifest.parseMap(manifest('MAIN')).contentScripts.single.world,
        'MAIN',
      );
      expect(
        () => Mv3Manifest.parseMap(manifest('PAGE')),
        throwsA(isA<Mv3ManifestException>()),
      );
    });
  });
}
