import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'crx3_fixture_builder.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _fixturesPath() {
  final dir = Directory('test/fixtures/e2e');
  if (dir.existsSync()) {
    return dir.path;
  }
  throw StateError('Must run from repository root containing test/fixtures/e2e');
}

Map<String, Uint8List> _readDiskDir(Directory dir) {
  final out = <String, Uint8List>{};
  final prefix = dir.path.endsWith('/') ? dir.path : '${dir.path}/';
  for (final entity in dir.listSync(recursive: true)) {
    if (entity is File) {
      final rel = entity.path.startsWith(prefix)
          ? entity.path.substring(prefix.length)
          : entity.uri.pathSegments.last;
      out[rel] = entity.readAsBytesSync();
    }
  }
  return out;
}

void _expectValidPng48(Uint8List bytes) {
  expect(bytes.length, greaterThan(33));
  expect(
    bytes.sublist(0, 8),
    equals(<int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  );
  expect(ascii.decode(bytes.sublist(12, 16)), equals('IHDR'));
  final view = ByteData.sublistView(bytes);
  expect(view.getUint32(16, Endian.big), equals(48));
  expect(view.getUint32(20, Endian.big), equals(48));
  expect(ascii.decode(bytes.sublist(bytes.length - 8, bytes.length - 4)), equals('IEND'));
}

void main() {
  group('Cryptographic & Checksum Primitives', () {
    test('IEEE 802.3 CRC-32 matches standard test vectors', () {
      expect(crc32(const <int>[]), equals(0x00000000));
      expect(crc32(ascii.encode('123456789')), equals(0xcbf43926));
    });

    test('FIPS 180-4 SHA-256 matches NIST test vectors', () {
      expect(
        _hex(sha256(const <int>[])),
        equals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      );
      expect(
        _hex(sha256(ascii.encode('abc'))),
        equals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'),
      );
      expect(
        _hex(sha256(ascii.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'))),
        equals('248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1'),
      );
    });

    test('Chromium a-p extension ID derivation round-trips cleanly', () {
      final key = utf8.encode('rogue-e2e-test-public-key');
      final extId = deriveExtensionIdFromPublicKey(key);
      expect(extId.length, equals(32));
      expect(RegExp(r'^[a-p]{32}$').hasMatch(extId), isTrue);

      final raw = extensionIdToCrxIdBytes(extId);
      expect(raw, equals(sha256(key).sublist(0, 16)));
      expect(crxIdBytesToExtensionId(raw), equals(extId));
    });
  });

  group('Builder Round-Trips (ZIP, CRX3, PNG)', () {
    test('PKZIP supports both DEFLATE (method 8) and STORE (method 0) including empty entry', () {
      final entries = <String, List<int>>{
        'manifest.json': utf8.encode('{"manifest_version":3,"name":"Test","version":"1.0"}'),
        'empty.txt': const <int>[],
        'nested/hello.txt': utf8.encode('Hello Rogue UTF-8 ✓'),
      };

      for (final compress in <bool>[true, false]) {
        final zipBytes = buildZip(entries, compress: compress);
        final extracted = Crx3Inspector.extractAndVerifyZip(zipBytes);
        expect(extracted.keys.toSet(), equals(entries.keys.toSet()));
        for (final key in entries.keys) {
          expect(extracted[key], equals(entries[key]));
        }
      }
    });

    test('CRX3 builder and inspector round-trip protobuf header and ZIP payload', () {
      final entries = <String, List<int>>{
        'manifest.json': utf8.encode('{"manifest_version":3,"name":"RoundTrip","version":"1.0.0"}'),
        'popup.html': utf8.encode('<!DOCTYPE html><html><body>Hi</body></html>'),
      };
      final crx = buildCrx3FromEntries(entries, keySeed: 'roundtrip_seed');
      final info = Crx3Inspector.inspect(crx);

      expect(info.magic, equals('Cr24'));
      expect(info.version, equals(3));
      expect(info.headerSize, greaterThan(0));
      expect(info.zipOffset, equals(12 + info.headerSize));
      expect(info.publicKey, isNotNull);
      expect(info.extensionId, equals(deriveExtensionIdFromPublicKey(info.publicKey!)));
      expect(info.manifest?['name'], equals('RoundTrip'));
      expect(info.entries['popup.html'], equals(entries['popup.html']));
    });

    test('generateAllE2eFixtures creates all 10 .crx files in an isolated temp directory', () {
      final tempDir = Directory.systemTemp.createTempSync('rogue_e2e_builder_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final generated = generateAllE2eFixtures(tempDir);
      expect(generated.length, equals(10));
      for (final file in generated) {
        expect(file.existsSync(), isTrue);
        expect(file.lengthSync(), greaterThan(0));
      }
    });
  });

  group('Committed On-Disk Valid Fixtures', () {
    test('unpacked_dnr_blocker and unpacked_content_popup have valid 48x48 PNG icons', () {
      final base = _fixturesPath();
      _expectValidPng48(File('$base/unpacked_dnr_blocker/icon48.png').readAsBytesSync());
      _expectValidPng48(File('$base/unpacked_content_popup/icon48.png').readAsBytesSync());
    });

    test('valid_dnr_blocker.crx matches unpacked_dnr_blocker/ byte-for-byte', () {
      final base = _fixturesPath();
      final bytes = File('$base/valid_dnr_blocker.crx').readAsBytesSync();
      final result = Crx3Inspector.inspect(bytes);

      expect(result.magic, equals('Cr24'));
      expect(result.version, equals(3));
      expect(RegExp(r'^[a-p]{32}$').hasMatch(result.extensionId), isTrue);
      expect(result.manifest?['manifest_version'], equals(3));
      expect(result.manifest?['permissions'], contains('declarativeNetRequest'));

      final rules = jsonDecode(utf8.decode(result.entries['rules.json']!)) as List<dynamic>;
      expect(rules.length, equals(4));

      final unpacked = _readDiskDir(Directory('$base/unpacked_dnr_blocker'));
      expect(result.entries.keys.toSet(), equals(unpacked.keys.toSet()));
      for (final name in unpacked.keys) {
        expect(result.entries[name], equals(unpacked[name]), reason: 'Mismatch on $name');
      }
    });

    test('valid_content_popup.crx matches unpacked_content_popup/ byte-for-byte', () {
      final base = _fixturesPath();
      final bytes = File('$base/valid_content_popup.crx').readAsBytesSync();
      final result = Crx3Inspector.inspect(bytes);

      expect(result.magic, equals('Cr24'));
      expect(result.version, equals(3));
      expect(RegExp(r'^[a-p]{32}$').hasMatch(result.extensionId), isTrue);
      expect(result.manifest?['manifest_version'], equals(3));
      expect(result.manifest?['permissions'], equals(<String>['storage', 'tabs']));

      final scripts = result.manifest?['content_scripts'] as List<dynamic>;
      expect(scripts.length, equals(3));
      expect(
        scripts.map((s) => (s as Map<String, dynamic>)['run_at']).toList(),
        equals(<String>['document_start', 'document_end', 'document_idle']),
      );

      final unpacked = _readDiskDir(Directory('$base/unpacked_content_popup'));
      expect(result.entries.keys.toSet(), equals(unpacked.keys.toSet()));
      for (final name in unpacked.keys) {
        expect(result.entries[name], equals(unpacked[name]), reason: 'Mismatch on $name');
      }
    });

    test('valid_minimal.crx is a valid minimal MV3 CRX3 archive', () {
      final base = _fixturesPath();
      final bytes = File('$base/valid_minimal.crx').readAsBytesSync();
      final result = Crx3Inspector.inspect(bytes);

      expect(result.version, equals(3));
      expect(result.entries.keys, equals(<String>['manifest.json']));
      expect(result.manifest?['manifest_version'], equals(3));
      expect(result.manifest?['name'], equals('Rogue Minimal MV3'));
      expect(result.manifest?['version'], equals('0.1.0'));
    });
  });

  group('Committed On-Disk Negative Fixtures', () {
    test('invalid_magic.crx fails magic check with BAD!', () {
      final bytes = File('${_fixturesPath()}/invalid_magic.crx').readAsBytesSync();
      expect(ascii.decode(bytes.sublist(0, 4)), equals('BAD!'));
      expect(
        () => Crx3Inspector.inspect(bytes),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Invalid CRX magic'))),
      );
    });

    test('crx2_legacy.crx fails version check with version == 2', () {
      final bytes = File('${_fixturesPath()}/crx2_legacy.crx').readAsBytesSync();
      expect(ascii.decode(bytes.sublist(0, 4)), equals('Cr24'));
      expect(ByteData.sublistView(bytes).getUint32(4, Endian.little), equals(2));
      expect(
        () => Crx3Inspector.inspect(bytes),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Unsupported CRX version 2'))),
      );
    });

    test('truncated_header.crx declares headerSize larger than file length', () {
      final bytes = File('${_fixturesPath()}/truncated_header.crx').readAsBytesSync();
      final declaredHeaderSize = ByteData.sublistView(bytes).getUint32(8, Endian.little);
      expect(12 + declaredHeaderSize, greaterThan(bytes.length));
      expect(
        () => Crx3Inspector.inspect(bytes),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Truncated CRX3 header'))),
      );
    });

    test('corrupt_zip.crx has valid CRX3 header and fails ZIP extraction', () {
      final bytes = File('${_fixturesPath()}/corrupt_zip.crx').readAsBytesSync();
      expect(ascii.decode(bytes.sublist(0, 4)), equals('Cr24'));
      expect(ByteData.sublistView(bytes).getUint32(4, Endian.little), equals(3));
      expect(
        () => Crx3Inspector.inspect(bytes),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('ZIP'))),
      );
    });

    test('missing_manifest.crx extracts cleanly with no manifest.json', () {
      final bytes = File('${_fixturesPath()}/missing_manifest.crx').readAsBytesSync();
      final result = Crx3Inspector.inspect(bytes);
      expect(result.manifest, isNull);
      expect(result.entries.containsKey('manifest.json'), isFalse);
      expect(result.entries.containsKey('README.txt'), isTrue);
      expect(result.entries.containsKey('popup.html'), isTrue);
    });

    test('malformed_manifest.crx extracts ZIP and fails JSON decoding', () {
      final bytes = File('${_fixturesPath()}/malformed_manifest.crx').readAsBytesSync();
      expect(
        () => Crx3Inspector.inspect(bytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('mv2_unsupported.crx extracts valid JSON with manifest_version == 2', () {
      final bytes = File('${_fixturesPath()}/mv2_unsupported.crx').readAsBytesSync();
      final result = Crx3Inspector.inspect(bytes);
      expect(result.manifest, isNotNull);
      expect(result.manifest?['manifest_version'], equals(2));
      expect(result.manifest?['browser_action'], isNotNull);
    });
  });

  group('Sample HTML & MHTML Web Fixtures', () {
    test('sample_page.html contains required title, banner, link, video, and 5 body rogue tokens', () {
      final html = File('${_fixturesPath()}/sample_page.html').readAsStringSync();
      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains('<title>Rogue Browser Sample Page</title>'));
      expect(html, contains('id="rogue-e2e-banner"'));
      expect(html, contains('<a href="https://sarah-rogue.me/next">Next Page</a>'));
      expect(html, contains('<video id="sample-video" controls poster="poster.png"></video>'));

      final bodyStart = html.indexOf('<body>');
      final bodyEnd = html.indexOf('</body>');
      final bodyHtml = html.substring(bodyStart, bodyEnd);
      final visibleText = bodyHtml.replaceAll(RegExp(r'<[^>]+>'), ' ');
      final matches = RegExp(r'\brogue\b', caseSensitive: false).allMatches(visibleText);
      expect(matches.length, equals(5));
    });

    test('sample_page.mht is valid RFC 2557 multipart/related Blink archive', () {
      final mht = File('${_fixturesPath()}/sample_page.mht').readAsStringSync();
      expect(mht, contains('From: <Saved by Blink>'));
      expect(mht, contains('Snapshot-Content-Location: https://sarah-rogue.me/sample_page.html'));
      expect(mht, contains('MIME-Version: 1.0'));
      expect(mht, contains('Content-Type: multipart/related;'));
      expect(mht, contains('boundary="----=_NextPart_000_0000_ROGUEE2E"'));
      expect(mht, contains('Content-Transfer-Encoding: quoted-printable'));
      expect(mht, contains('Content-Transfer-Encoding: base64'));
      expect(mht, contains('------=_NextPart_000_0000_ROGUEE2E--'));
    });
  });
}
