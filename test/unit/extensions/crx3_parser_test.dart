import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:rogue_browser/src/extensions/crx3_parser.dart';
import '../../fixtures/e2e/crx3_fixture_builder.dart' as e2e_fixtures;

Uint8List _wrapCrx3WithRawHeader(Uint8List headerBytes, Uint8List zipBytes) {
  final prefix = Uint8List(12);
  prefix.setAll(0, ascii.encode('Cr24'));
  ByteData.sublistView(prefix)
    ..setUint32(4, 3, Endian.little)
    ..setUint32(8, headerBytes.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(prefix)
        ..add(headerBytes)
        ..add(zipBytes))
      .toBytes();
}

List<int> _encodeVarint(int value) {
  var v = value;
  final out = <int>[];
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>>= 7;
  }
  out.add(v);
  return out;
}

List<int> _protoBytes(int fieldNumber, List<int> data) {
  return <int>[
    ..._encodeVarint((fieldNumber << 3) | 2),
    ..._encodeVarint(data.length),
    ...data,
  ];
}

Uint8List _singleEntryZipWithRawPath(
  String rawEntryName,
  List<int> content, {
  bool isSymlink = false,
}) {
  final nameBytes = utf8.encode(rawEntryName);
  final data = Uint8List.fromList(content);
  final entryCrc = e2e_fixtures.crc32(data);
  final externalAttrs = isSymlink ? (0xA1FF << 16) : 0;

  final lfh = Uint8List(30 + nameBytes.length);
  ByteData.sublistView(lfh)
    ..setUint32(0, 0x04034b50, Endian.little)
    ..setUint16(4, 20, Endian.little)
    ..setUint16(6, 0x0800, Endian.little)
    ..setUint16(8, 0, Endian.little)
    ..setUint32(14, entryCrc, Endian.little)
    ..setUint32(18, data.length, Endian.little)
    ..setUint32(22, data.length, Endian.little)
    ..setUint16(26, nameBytes.length, Endian.little);
  lfh.setAll(30, nameBytes);

  final cdfh = Uint8List(46 + nameBytes.length);
  ByteData.sublistView(cdfh)
    ..setUint32(0, 0x02014b50, Endian.little)
    ..setUint16(4, 0x031E, Endian.little) // Unix creator OS
    ..setUint16(6, 20, Endian.little)
    ..setUint16(8, 0x0800, Endian.little)
    ..setUint16(10, 0, Endian.little)
    ..setUint32(16, entryCrc, Endian.little)
    ..setUint32(20, data.length, Endian.little)
    ..setUint32(24, data.length, Endian.little)
    ..setUint16(28, nameBytes.length, Endian.little)
    ..setUint32(38, externalAttrs, Endian.little)
    ..setUint32(42, 0, Endian.little);
  cdfh.setAll(46, nameBytes);

  final cdOffset = lfh.length + data.length;
  final eocd = Uint8List(22);
  ByteData.sublistView(eocd)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint32(12, cdfh.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little);

  return (BytesBuilder(copy: false)
        ..add(lfh)
        ..add(data)
        ..add(cdfh)
        ..add(eocd))
      .toBytes();
}

void main() {
  group('Crx3Parser SHA-256 and ID derivation', () {
    test('FIPS 180-4 SHA-256 matches known NIST test vectors', () {
      final emptyHex = Crx3Parser.sha256(const <int>[])
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(
        emptyHex,
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );

      final abcHex = Crx3Parser.sha256(ascii.encode('abc'))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(
        abcHex,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      final multiBlockHex = Crx3Parser.sha256(
        ascii.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(
        multiBlockHex,
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });

    test('validates extension ID format and converts 16-byte CRX IDs', () {
      expect(
        Crx3Parser.isValidExtensionId('cjpalhdlnbpafiamejdnhcphjbkeiagm'),
        isTrue,
      );
      expect(Crx3Parser.isValidExtensionId('short'), isFalse);
      expect(
        Crx3Parser.isValidExtensionId('z' * 32),
        isFalse,
      );

      final bytes = List<int>.generate(16, (i) => i * 17);
      final id = Crx3Parser.crxIdBytesToExtensionId(bytes);
      expect(Crx3Parser.isValidExtensionId(id), isTrue);
      expect(id, e2e_fixtures.crxIdBytesToExtensionId(bytes));
    });
  });

  group('Crx3Parser positive parsing and unpacking', () {
    test('parses committed valid CRX3 fixtures matching Crx3Inspector', () async {
      final fixtureNames = <String>[
        'valid_minimal.crx',
        'valid_content_popup.crx',
        'valid_dnr_blocker.crx',
      ];

      for (final name in fixtureNames) {
        final bytes = await File('test/fixtures/e2e/$name').readAsBytes();
        final parsed = Crx3Parser.parseBytes(bytes);
        final inspected = e2e_fixtures.Crx3Inspector.inspect(bytes);

        expect(parsed.version, 3, reason: name);
        expect(parsed.extensionId, inspected.extensionId, reason: name);
        expect(parsed.headerLength, inspected.headerSize, reason: name);
        expect(parsed.zipOffset, inspected.zipOffset, reason: name);
        expect(parsed.entries.keys.toSet(), inspected.entries.keys.toSet());
        for (final entry in inspected.entries.entries) {
          expect(parsed.entries[entry.key], entry.value, reason: '$name/${entry.key}');
        }
      }
    });

    test('unpackToDirectory extracts files cleanly and rejects nothing valid', () async {
      final bytes =
          await File('test/fixtures/e2e/valid_content_popup.crx').readAsBytes();
      final tempDir = await Directory.systemTemp.createTemp('rogue_crx_unpack_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final res = await Crx3Parser.unpackToDirectory(bytes, tempDir);
      expect(res.extractedFiles, contains('manifest.json'));
      expect(res.extractedFiles, contains('popup.html'));
      expect(res.extractedFiles, contains('popup.js'));

      final unpackedManifest =
          await File('${res.installPath}/manifest.json').readAsBytes();
      final expectedManifest =
          await File('test/fixtures/e2e/unpacked_content_popup/manifest.json')
              .readAsBytes();
      expect(unpackedManifest, expectedManifest);
    });

    test('handles empty headerLength == 0, sha256_with_ecdsa, and unknown wire types', () {
      final zip = e2e_fixtures.buildZip(<String, List<int>>{
        'manifest.json': utf8.encode('{"manifest_version":3,"name":"X","version":"1.0"}'),
      });

      // Empty header -> uses extensionIdHint when valid.
      final emptyHeaderCrx = _wrapCrx3WithRawHeader(Uint8List(0), zip);
      const hint = 'abcdefghijklmnopabcdefghijklmnop';
      final parsedHint = Crx3Parser.parseBytes(emptyHeaderCrx, extensionIdHint: hint);
      expect(parsedHint.extensionId, hint);

      // Empty header without hint -> deterministic sha256(zip) fallback.
      final parsedNoHint = Crx3Parser.parseBytes(emptyHeaderCrx);
      expect(Crx3Parser.isValidExtensionId(parsedNoHint.extensionId), isTrue);

      // Field 3 (sha256_with_ecdsa) + unknown fields with wire types 0, 1, 5.
      final ecdsaKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 5));
      final proof = _protoBytes(1, ecdsaKey);
      final headerBytes = Uint8List.fromList(<int>[
        (7 << 3) | 0, 150, 1, // unknown varint field 7
        (8 << 3) | 1, 1, 2, 3, 4, 5, 6, 7, 8, // unknown 64-bit field 8
        (9 << 3) | 5, 1, 2, 3, 4, // unknown 32-bit field 9
        ..._protoBytes(3, proof),
      ]);
      final ecdsaCrx = _wrapCrx3WithRawHeader(headerBytes, zip);
      final parsedEcdsa = Crx3Parser.parseBytes(ecdsaCrx);
      expect(
        parsedEcdsa.extensionId,
        Crx3Parser.deriveExtensionIdFromPublicKey(ecdsaKey),
      );
      expect(parsedEcdsa.publicKey, ecdsaKey);
    });

    test('supports 64-bit protobuf varints up to 10 bytes and rejects >64-bit varint overflow', () {
      final zip = e2e_fixtures.buildZip(<String, List<int>>{
        'manifest.json': utf8.encode('{"manifest_version":3,"name":"V64","version":"1.0"}'),
      });
      // Field 7 wire type 0 with a 10-byte 64-bit varint (0x80 repeated 9x, 0x01)
      final varint64Header = Uint8List.fromList(<int>[
        (7 << 3) | 0,
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01,
      ]);
      final parsed = Crx3Parser.parseBytes(
        _wrapCrx3WithRawHeader(varint64Header, zip),
      );
      expect(parsed.entries.containsKey('manifest.json'), isTrue);

      // 10-byte varint with 10th byte > 0x01 (bits >= 64) -> throws Crx3ParseException
      final bit64OverflowHeader = Uint8List.fromList(<int>[
        (7 << 3) | 0,
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02,
      ]);
      expect(
        () => Crx3Parser.parseBytes(
          _wrapCrx3WithRawHeader(bit64OverflowHeader, zip),
        ),
        throwsA(
          isA<Crx3ParseException>().having(
            (e) => e.message,
            'message',
            contains('Protobuf varint overflow'),
          ),
        ),
      );

      // 11-byte varint exceeds 64 bits (shift > 63) -> throws Crx3ParseException
      final overflowVarintHeader = Uint8List.fromList(<int>[
        (7 << 3) | 0,
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01,
      ]);
      expect(
        () => Crx3Parser.parseBytes(
          _wrapCrx3WithRawHeader(overflowVarintHeader, zip),
        ),
        throwsA(isA<Crx3ParseException>()),
      );
    });
  });

  group('Crx3Parser negative and security guards', () {
    test('rejects committed negative CRX3 fixtures with Crx3ParseException', () async {
      for (final name in <String>[
        'invalid_magic.crx',
        'crx2_legacy.crx',
        'truncated_header.crx',
        'corrupt_zip.crx',
      ]) {
        final bytes = await File('test/fixtures/e2e/$name').readAsBytes();
        expect(
          () => Crx3Parser.parseBytes(bytes),
          throwsA(isA<Crx3ParseException>()),
          reason: name,
        );
      }
    });

    test('rejects short inputs, header overflow, empty ZIP, and truncated protobuf', () {
      expect(
        () => Crx3Parser.parseBytes(Uint8List(8)),
        throwsA(isA<Crx3ParseException>()),
      );

      // headerLength = 0xFFFFFFFF overflow guard
      final overflow = Uint8List(24);
      overflow.setAll(0, ascii.encode('Cr24'));
      ByteData.sublistView(overflow)
        ..setUint32(4, 3, Endian.little)
        ..setUint32(8, 0xffffffff, Endian.little);
      expect(
        () => Crx3Parser.parseBytes(overflow),
        throwsA(isA<Crx3ParseException>()),
      );

      // Empty ZIP payload (zipOffset == bytes.length)
      final emptyZip = _wrapCrx3WithRawHeader(Uint8List(0), Uint8List(0));
      expect(
        () => Crx3Parser.parseBytes(emptyZip),
        throwsA(isA<Crx3ParseException>()),
      );

      // Truncated protobuf field inside header
      final badHeader = Uint8List.fromList(<int>[(2 << 3) | 2, 50, 1, 2]);
      final zip = e2e_fixtures.buildZip(<String, List<int>>{'a.txt': [1]});
      expect(
        () => Crx3Parser.parseBytes(_wrapCrx3WithRawHeader(badHeader, zip)),
        throwsA(isA<Crx3ParseException>()),
      );
    });

    test('rejects zip-slip traversal, absolute/drive paths, NUL bytes, and symlinks', () {
      final unsafePaths = <String>[
        '../evil.txt',
        'a/../../evil.txt',
        '/etc/passwd',
        r'C:\evil.txt',
        r'sub\..\evil.txt',
        'bad\x00.txt',
      ];

      for (final unsafe in unsafePaths) {
        final zip = _singleEntryZipWithRawPath(unsafe, utf8.encode('pwn'));
        final crx = e2e_fixtures.buildCrx3(zip, keySeed: 'unsafe_$unsafe');
        expect(
          () => Crx3Parser.parseBytes(crx),
          throwsA(isA<Crx3ParseException>()),
          reason: 'Should reject path "$unsafe"',
        );
      }

      // Symlink entry in ZIP
      final symlinkZip = _singleEntryZipWithRawPath(
        'link.txt',
        utf8.encode('/etc/passwd'),
        isSymlink: true,
      );
      final symlinkCrx = e2e_fixtures.buildCrx3(symlinkZip, keySeed: 'symlink');
      expect(
        () => Crx3Parser.parseBytes(symlinkCrx),
        throwsA(isA<Crx3ParseException>()),
      );
    });

    test('enforces entry count and uncompressed size limits', () {
      final zip = e2e_fixtures.buildZip(<String, List<int>>{
        'a.txt': utf8.encode('hello world'),
        'b.txt': utf8.encode('second file'),
      });
      final crx = e2e_fixtures.buildCrx3(zip, keySeed: 'limits');

      expect(
        () => Crx3Parser.parseBytes(crx, maxEntryCount: 1),
        throwsA(isA<Crx3ParseException>()),
      );
      expect(
        () => Crx3Parser.parseBytes(crx, maxTotalUncompressedBytes: 5),
        throwsA(isA<Crx3ParseException>()),
      );

      // Pre-check file.size before reading file.content: patch declared uncompressedSize
      // in LFH and CDFH to 200 MiB (> defaultMaxTotalUncompressedBytes) without allocating 200 MiB.
      final bombZip = Uint8List.fromList(
        _singleEntryZipWithRawPath('bomb.txt', utf8.encode('tiny')),
      );
      // LFH uncompressed size is at offset 22..25; CDFH is at 30 + 8 + 4 + 24 = 66..69
      ByteData.sublistView(bombZip).setUint32(22, 200 * 1024 * 1024, Endian.little);
      ByteData.sublistView(bombZip).setUint32(66, 200 * 1024 * 1024, Endian.little);
      final bombCrx = e2e_fixtures.buildCrx3(bombZip, keySeed: 'bomb_precheck');
      expect(
        () => Crx3Parser.parseBytes(bombCrx),
        throwsA(
          isA<Crx3ParseException>().having(
            (e) => e.message,
            'message',
            contains('exceeds maximum uncompressed size'),
          ),
        ),
      );
    });

    test('rejects corrupt CRC32 in ZIP', () {
      final rawZip = _singleEntryZipWithRawPath(
        'manifest.json',
        utf8.encode('test'),
      );
      // Local file header is 30 + 13 = 43 bytes; byte 43 is the first payload byte.
      final corrupted = Uint8List.fromList(rawZip);
      corrupted[43] ^= 0xff;
      final crx = e2e_fixtures.buildCrx3(corrupted, keySeed: 'crc');
      expect(
        () => Crx3Parser.parseBytes(crx),
        throwsA(isA<Crx3ParseException>()),
      );
    });
  });
}
