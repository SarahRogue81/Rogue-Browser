import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Pure-Dart CRX3, PKZIP, SHA-256, CRC-32, and PNG fixture builder and inspector
/// for Rogue Browser E2E tests.
///
/// Imports ONLY `dart:convert`, `dart:io`, and `dart:typed_data`.

final Uint32List _crc32Table = _buildCrc32Table();

Uint32List _buildCrc32Table() {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var bit = 0; bit < 8; bit++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c;
  }
  return table;
}

/// Computes IEEE 802.3 CRC-32 (reflected polynomial 0xEDB88320).
int crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final b in data) {
    crc = _crc32Table[(crc ^ b) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

const List<int> _sha256Init = <int>[
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];

const List<int> _sha256K = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr32(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

/// Computes FIPS 180-4 SHA-256 digest (32 bytes).
Uint8List sha256(List<int> data) {
  final bitLen = data.length * 8;
  final padLen = ((56 - (data.length + 1) % 64) + 64) % 64;
  final padded = Uint8List(data.length + 1 + padLen + 8);
  padded.setAll(0, data);
  padded[data.length] = 0x80;
  final tailView = ByteData.sublistView(padded, padded.length - 8);
  tailView.setUint32(0, (bitLen ~/ 0x100000000) & 0xffffffff, Endian.big);
  tailView.setUint32(4, bitLen & 0xffffffff, Endian.big);

  final h = Uint32List.fromList(_sha256Init);
  final w = Uint32List(64);
  final blockView = ByteData.sublistView(padded);

  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = blockView.getUint32(offset + i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr32(w[i - 15], 7) ^ _rotr32(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr32(w[i - 2], 17) ^ _rotr32(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    var a = h[0];
    var b = h[1];
    var c = h[2];
    var d = h[3];
    var e = h[4];
    var f = h[5];
    var g = h[6];
    var hh = h[7];

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (hh + s1 + ch + _sha256K[i] + w[i]) & 0xffffffff;
      final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;

      hh = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }

  final digest = Uint8List(32);
  final outView = ByteData.sublistView(digest);
  for (var i = 0; i < 8; i++) {
    outView.setUint32(i * 4, h[i], Endian.big);
  }
  return digest;
}

/// Converts 16 raw CRX ID bytes to Chromium's 32-char lowercase `a`–`p` extension ID.
String crxIdBytesToExtensionId(List<int> crxIdBytes) {
  if (crxIdBytes.length != 16) {
    throw ArgumentError.value(crxIdBytes.length, 'crxIdBytes.length', 'Must be 16 bytes');
  }
  final buf = StringBuffer();
  for (final byte in crxIdBytes) {
    buf.writeCharCode(0x61 + ((byte >> 4) & 0x0f));
    buf.writeCharCode(0x61 + (byte & 0x0f));
  }
  return buf.toString();
}

/// Converts a 32-char lowercase `a`–`p` Chromium extension ID into 16 raw bytes.
Uint8List extensionIdToCrxIdBytes(String extensionId) {
  if (extensionId.length != 32) {
    throw ArgumentError.value(extensionId, 'extensionId', 'Must be 32 chars');
  }
  final out = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    final hi = extensionId.codeUnitAt(i * 2) - 0x61;
    final lo = extensionId.codeUnitAt(i * 2 + 1) - 0x61;
    if (hi < 0 || hi > 15 || lo < 0 || lo > 15) {
      throw FormatException('Invalid extension ID character in "$extensionId"');
    }
    out[i] = (hi << 4) | lo;
  }
  return out;
}

/// Derives Chromium's 32-char `a`–`p` extension ID from DER public key bytes.
String deriveExtensionIdFromPublicKey(List<int> publicKeyBytes) {
  final digest = sha256(publicKeyBytes);
  return crxIdBytesToExtensionId(digest.sublist(0, 16));
}

/// Generates a deterministic valid 48x48 RGBA PNG image.
Uint8List buildSolidPng48({
  int r = 0x1a,
  int g = 0x73,
  int b = 0xe8,
  int a = 0xff,
}) {
  const width = 48;
  const height = 48;
  final rawScanlines = BytesBuilder(copy: false);
  final row = Uint8List(1 + width * 4);
  row[0] = 0; // Filter type 0 (None)
  for (var x = 0; x < width; x++) {
    final p = 1 + x * 4;
    row[p] = r;
    row[p + 1] = g;
    row[p + 2] = b;
    row[p + 3] = a;
  }
  for (var y = 0; y < height; y++) {
    rawScanlines.add(row);
  }
  final compressed = ZLibCodec(level: 6).encode(rawScanlines.toBytes());

  final ihdr = Uint8List(13);
  ByteData.sublistView(ihdr)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 6) // RGBA
    ..setUint8(10, 0) // compression
    ..setUint8(11, 0) // filter
    ..setUint8(12, 0); // interlace

  Uint8List makeChunk(String type, List<int> data) {
    final typeBytes = ascii.encode(type);
    final chunk = Uint8List(12 + data.length);
    final view = ByteData.sublistView(chunk);
    view.setUint32(0, data.length, Endian.big);
    chunk.setAll(4, typeBytes);
    chunk.setAll(8, data);
    final crcVal = crc32(chunk.sublist(4, 8 + data.length));
    view.setUint32(8 + data.length, crcVal, Endian.big);
    return chunk;
  }

  final png = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
    ..add(makeChunk('IHDR', ihdr))
    ..add(makeChunk('IDAT', compressed))
    ..add(makeChunk('IEND', const <int>[]));
  return png.toBytes();
}

/// Builds a deterministic PKZIP archive using Method 8 DEFLATE (`ZLibCodec(raw: true, level: 6)`)
/// or Method 0 STORE, with UTF-8 flag (`0x0800`) and ZIP-relative offsets.
Uint8List buildZip(
  Map<String, List<int>> files, {
  bool compress = true,
}) {
  final sortedPaths = files.keys.toList()..sort();
  final archiveBuilder = BytesBuilder(copy: false);
  final centralDirBuilder = BytesBuilder(copy: false);
  final deflateCodec = ZLibCodec(raw: true, level: 6);

  var currentOffset = 0;

  for (final rawPath in sortedPaths) {
    final normalizedPath = rawPath.startsWith('/') ? rawPath.substring(1) : rawPath;
    final nameBytes = utf8.encode(normalizedPath);
    final uncompressed = Uint8List.fromList(files[rawPath]!);
    final entryCrc = crc32(uncompressed);
    final method = compress ? 8 : 0;
    final payload = compress
        ? Uint8List.fromList(deflateCodec.encode(uncompressed))
        : uncompressed;

    const dosTime = 0x6000;
    const dosDate = 0x597e;
    const utf8Flag = 0x0800;

    final lfh = Uint8List(30 + nameBytes.length);
    ByteData.sublistView(lfh)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, utf8Flag, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint16(10, dosTime, Endian.little)
      ..setUint16(12, dosDate, Endian.little)
      ..setUint32(14, entryCrc, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, uncompressed.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    lfh.setAll(30, nameBytes);

    final cdfh = Uint8List(46 + nameBytes.length);
    ByteData.sublistView(cdfh)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, utf8Flag, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint16(12, dosTime, Endian.little)
      ..setUint16(14, dosDate, Endian.little)
      ..setUint32(16, entryCrc, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, uncompressed.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, 0, Endian.little)
      ..setUint32(42, currentOffset, Endian.little);
    cdfh.setAll(46, nameBytes);

    archiveBuilder.add(lfh);
    archiveBuilder.add(payload);
    centralDirBuilder.add(cdfh);

    currentOffset += lfh.length + payload.length;
  }

  final centralDirOffset = currentOffset;
  final centralDirBytes = centralDirBuilder.toBytes();
  archiveBuilder.add(centralDirBytes);

  final eocd = Uint8List(22);
  ByteData.sublistView(eocd)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, sortedPaths.length, Endian.little)
    ..setUint16(10, sortedPaths.length, Endian.little)
    ..setUint32(12, centralDirBytes.length, Endian.little)
    ..setUint32(16, centralDirOffset, Endian.little)
    ..setUint16(20, 0, Endian.little);
  archiveBuilder.add(eocd);

  return archiveBuilder.toBytes();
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

List<int> _encodeProtoBytesField(int fieldNumber, List<int> data) {
  final tag = (fieldNumber << 3) | 2;
  return <int>[
    ..._encodeVarint(tag),
    ..._encodeVarint(data.length),
    ...data,
  ];
}

Uint8List _syntheticPublicKey(String seed) {
  final raw = utf8.encode('rogue-e2e-rsa-spki:$seed');
  final out = Uint8List(64);
  for (var i = 0; i < out.length; i++) {
    out[i] = raw[i % raw.length];
  }
  return out;
}

Uint8List _syntheticSignature(List<int> publicKey, List<int> zipBytes) {
  final input = BytesBuilder(copy: false)
    ..add(ascii.encode('CRX3 SignedData\x00'))
    ..add(publicKey)
    ..add(zipBytes);
  final h1 = sha256(input.toBytes());
  final h2 = sha256(<int>[...h1, ...publicKey]);
  return Uint8List.fromList(<int>[...h1, ...h2]);
}

/// Encodes a CRX3 `CrxFileHeader` protobuf containing `sha256_with_rsa` (field 2)
/// and `signed_header_data` (field 10000) wrapping `SignedData.crx_id` (field 1).
Uint8List buildCrx3HeaderProto({
  required Uint8List publicKey,
  required Uint8List signature,
  required Uint8List crxIdBytes,
}) {
  if (crxIdBytes.length != 16) {
    throw ArgumentError.value(crxIdBytes.length, 'crxIdBytes.length', 'Must be 16 bytes');
  }
  final proof = <int>[
    ..._encodeProtoBytesField(1, publicKey),
    ..._encodeProtoBytesField(2, signature),
  ];
  final signedData = _encodeProtoBytesField(1, crxIdBytes);
  final header = BytesBuilder(copy: false)
    ..add(_encodeProtoBytesField(2, proof))
    ..add(_encodeProtoBytesField(10000, signedData));
  return header.toBytes();
}

/// Builds a valid CRX3 binary wrapping [zipBytes].
Uint8List buildCrx3(
  Uint8List zipBytes, {
  String keySeed = 'default',
}) {
  final publicKey = _syntheticPublicKey(keySeed);
  final crxIdBytes = sha256(publicKey).sublist(0, 16);
  final signature = _syntheticSignature(publicKey, zipBytes);
  final header = buildCrx3HeaderProto(
    publicKey: publicKey,
    signature: signature,
    crxIdBytes: crxIdBytes,
  );

  final prefix = Uint8List(12);
  prefix.setAll(0, ascii.encode('Cr24'));
  ByteData.sublistView(prefix)
    ..setUint32(4, 3, Endian.little)
    ..setUint32(8, header.length, Endian.little);

  final out = BytesBuilder(copy: false)
    ..add(prefix)
    ..add(header)
    ..add(zipBytes);
  return out.toBytes();
}

/// Builds a CRX3 from text/binary entries directly.
Uint8List buildCrx3FromEntries(
  Map<String, List<int>> entries, {
  String keySeed = 'default',
  bool compress = true,
}) {
  return buildCrx3(buildZip(entries, compress: compress), keySeed: keySeed);
}

Uint8List _minimalMv3Zip() {
  final manifest = const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'manifest_version': 3,
    'name': 'Rogue Minimal MV3',
    'version': '0.1.0',
  });
  return buildZip(<String, List<int>>{
    'manifest.json': utf8.encode('$manifest\n'),
  });
}

/// Negative fixture: magic != "Cr24" ("BAD!").
Uint8List buildInvalidMagicCrx() {
  final valid = buildCrx3(_minimalMv3Zip(), keySeed: 'invalid_magic');
  final out = Uint8List.fromList(valid);
  out.setAll(0, ascii.encode('BAD!'));
  return out;
}

/// Negative fixture: legacy CRX2 (`version == 2`).
Uint8List buildCrx2Legacy() {
  final zip = _minimalMv3Zip();
  final pubKey = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
  final sig = Uint8List.fromList(List<int>.generate(16, (i) => 0x80 + i));

  final header = Uint8List(16);
  header.setAll(0, ascii.encode('Cr24'));
  ByteData.sublistView(header)
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, pubKey.length, Endian.little)
    ..setUint32(12, sig.length, Endian.little);

  return (BytesBuilder(copy: false)
        ..add(header)
        ..add(pubKey)
        ..add(sig)
        ..add(zip))
      .toBytes();
}

/// Negative fixture: declared `headerSize` (256) exceeds remaining bytes (16).
Uint8List buildTruncatedHeaderCrx() {
  final out = Uint8List(28);
  out.setAll(0, ascii.encode('Cr24'));
  ByteData.sublistView(out)
    ..setUint32(4, 3, Endian.little)
    ..setUint32(8, 256, Endian.little);
  for (var i = 12; i < out.length; i++) {
    out[i] = i & 0xff;
  }
  return out;
}

/// Negative fixture: valid CRX3 header followed by corrupt non-ZIP payload.
Uint8List buildCorruptZipCrx() {
  final corruptPayload = Uint8List.fromList(
    List<int>.generate(32, (i) => const <int>[0xde, 0xad, 0xbe, 0xef][i % 4]),
  );
  return buildCrx3(corruptPayload, keySeed: 'corrupt_zip');
}

/// Negative fixture: valid CRX3 + valid ZIP without `manifest.json`.
Uint8List buildMissingManifestCrx() {
  final zip = buildZip(<String, List<int>>{
    'README.txt': utf8.encode('This extension package intentionally omits manifest.json.\n'),
    'popup.html': utf8.encode('<!DOCTYPE html><html><body>No manifest</body></html>\n'),
  });
  return buildCrx3(zip, keySeed: 'missing_manifest');
}

/// Negative fixture: valid CRX3 + valid ZIP with malformed JSON `manifest.json`.
Uint8List buildMalformedManifestCrx() {
  final zip = buildZip(<String, List<int>>{
    'manifest.json': utf8.encode('{"manifest_version": 3, "name": "Broken", '),
  });
  return buildCrx3(zip, keySeed: 'malformed_manifest');
}

/// Negative fixture: valid CRX3 + valid ZIP with Manifest V2 (`manifest_version: 2`).
Uint8List buildMv2UnsupportedCrx() {
  final mv2Manifest = const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'manifest_version': 2,
    'name': 'Legacy MV2 Extension',
    'version': '1.0.0',
    'permissions': <String>['webRequest', 'webRequestBlocking', '<all_urls>'],
    'browser_action': <String, Object?>{
      'default_popup': 'popup.html',
    },
  });
  final zip = buildZip(<String, List<int>>{
    'manifest.json': utf8.encode('$mv2Manifest\n'),
    'popup.html': utf8.encode('<!DOCTYPE html><html><body>MV2 Popup</body></html>\n'),
  });
  return buildCrx3(zip, keySeed: 'mv2_unsupported');
}

/// Structured result of inspecting a CRX3 binary.
class Crx3InspectionResult {
  const Crx3InspectionResult({
    required this.magic,
    required this.version,
    required this.headerSize,
    required this.zipOffset,
    required this.extensionId,
    required this.publicKey,
    required this.entries,
    required this.manifest,
  });

  final String magic;
  final int version;
  final int headerSize;
  final int zipOffset;
  final String extensionId;
  final Uint8List? publicKey;
  final Map<String, Uint8List> entries;
  final Map<String, Object?>? manifest;
}

class _VarintRead {
  const _VarintRead(this.value, this.nextOffset);
  final int value;
  final int nextOffset;
}

/// Pure-Dart CRX3 & PKZIP inspector that verifies header, protobuf fields,
/// ZIP structure, DEFLATE/STORE decompression, and IEEE 802.3 CRC-32 checksums.
class Crx3Inspector {
  static _VarintRead _readVarint(Uint8List bytes, int offset) {
    var value = 0;
    var shift = 0;
    var pos = offset;
    while (pos < bytes.length) {
      final b = bytes[pos++];
      value |= (b & 0x7f) << shift;
      if ((b & 0x80) == 0) {
        return _VarintRead(value, pos);
      }
      shift += 7;
      if (shift > 35) {
        throw const FormatException('Protobuf varint overflow');
      }
    }
    throw const FormatException('Truncated protobuf varint');
  }

  static ({String? extensionId, Uint8List? publicKey}) _parseCrxFileHeader(
    Uint8List headerBytes,
  ) {
    Uint8List? publicKey;
    Uint8List? crxId;
    var pos = 0;
    while (pos < headerBytes.length) {
      final tagRead = _readVarint(headerBytes, pos);
      pos = tagRead.nextOffset;
      final fieldNumber = tagRead.value >>> 3;
      final wireType = tagRead.value & 0x07;
      if (wireType != 2) {
        throw FormatException('Unsupported protobuf wire type $wireType');
      }
      final lenRead = _readVarint(headerBytes, pos);
      pos = lenRead.nextOffset;
      final end = pos + lenRead.value;
      if (end > headerBytes.length) {
        throw const FormatException('Truncated protobuf field in CrxFileHeader');
      }
      final payload = headerBytes.sublist(pos, end);
      pos = end;

      if (fieldNumber == 2 && publicKey == null) {
        // AsymmetricKeyProof: field 1 = public_key
        var pPos = 0;
        while (pPos < payload.length) {
          final pTag = _readVarint(payload, pPos);
          pPos = pTag.nextOffset;
          final pField = pTag.value >>> 3;
          final pWire = pTag.value & 0x07;
          if (pWire != 2) {
            throw FormatException('Unsupported proof wire type $pWire');
          }
          final pLen = _readVarint(payload, pPos);
          pPos = pLen.nextOffset;
          final pEnd = pPos + pLen.value;
          if (pEnd > payload.length) {
            throw const FormatException('Truncated AsymmetricKeyProof');
          }
          if (pField == 1) {
            publicKey = Uint8List.fromList(payload.sublist(pPos, pEnd));
          }
          pPos = pEnd;
        }
      } else if (fieldNumber == 10000) {
        // SignedData: field 1 = crx_id
        var sPos = 0;
        while (sPos < payload.length) {
          final sTag = _readVarint(payload, sPos);
          sPos = sTag.nextOffset;
          final sField = sTag.value >>> 3;
          final sWire = sTag.value & 0x07;
          if (sWire != 2) {
            throw FormatException('Unsupported SignedData wire type $sWire');
          }
          final sLen = _readVarint(payload, sPos);
          sPos = sLen.nextOffset;
          final sEnd = sPos + sLen.value;
          if (sEnd > payload.length) {
            throw const FormatException('Truncated SignedData');
          }
          if (sField == 1) {
            crxId = Uint8List.fromList(payload.sublist(sPos, sEnd));
          }
          sPos = sEnd;
        }
      }
    }

    String? extId;
    if (crxId != null) {
      extId = crxIdBytesToExtensionId(crxId);
    } else if (publicKey != null) {
      extId = deriveExtensionIdFromPublicKey(publicKey);
    }
    return (extensionId: extId, publicKey: publicKey);
  }

  /// Parses and verifies a PKZIP archive slice (CRC-32 and sizes).
  static Map<String, Uint8List> extractAndVerifyZip(Uint8List zipBytes) {
    if (zipBytes.length < 22) {
      throw const FormatException('ZIP payload too small for EOCD');
    }

    var eocdOffset = -1;
    final minOffset = zipBytes.length > 65557 ? zipBytes.length - 65557 : 0;
    final view = ByteData.sublistView(zipBytes);
    for (var i = zipBytes.length - 22; i >= minOffset; i--) {
      if (view.getUint32(i, Endian.little) == 0x06054b50) {
        eocdOffset = i;
        break;
      }
    }
    if (eocdOffset < 0) {
      throw const FormatException('ZIP End of Central Directory not found');
    }

    final totalEntries = view.getUint16(eocdOffset + 10, Endian.little);
    final centralDirSize = view.getUint32(eocdOffset + 12, Endian.little);
    final centralDirOffset = view.getUint32(eocdOffset + 16, Endian.little);
    if (centralDirOffset + centralDirSize > eocdOffset) {
      throw const FormatException('ZIP Central Directory out of bounds');
    }

    final inflateCodec = ZLibCodec(raw: true);
    final entries = <String, Uint8List>{};
    var cdPos = centralDirOffset;

    for (var idx = 0; idx < totalEntries; idx++) {
      if (cdPos + 46 > eocdOffset ||
          view.getUint32(cdPos, Endian.little) != 0x02014b50) {
        throw const FormatException('Invalid ZIP Central Directory header');
      }
      final method = view.getUint16(cdPos + 10, Endian.little);
      final expectedCrc = view.getUint32(cdPos + 16, Endian.little);
      final compressedSize = view.getUint32(cdPos + 20, Endian.little);
      final uncompressedSize = view.getUint32(cdPos + 24, Endian.little);
      final nameLen = view.getUint16(cdPos + 28, Endian.little);
      final extraLen = view.getUint16(cdPos + 30, Endian.little);
      final commentLen = view.getUint16(cdPos + 32, Endian.little);
      final localHeaderOffset = view.getUint32(cdPos + 42, Endian.little);

      final nameStart = cdPos + 46;
      final entryName = utf8.decode(zipBytes.sublist(nameStart, nameStart + nameLen));
      cdPos = nameStart + nameLen + extraLen + commentLen;

      if (localHeaderOffset + 30 > centralDirOffset ||
          view.getUint32(localHeaderOffset, Endian.little) != 0x04034b50) {
        throw FormatException('Invalid ZIP Local File Header for $entryName');
      }
      final lfhNameLen = view.getUint16(localHeaderOffset + 26, Endian.little);
      final lfhExtraLen = view.getUint16(localHeaderOffset + 28, Endian.little);
      final dataStart = localHeaderOffset + 30 + lfhNameLen + lfhExtraLen;
      final dataEnd = dataStart + compressedSize;
      if (dataEnd > centralDirOffset) {
        throw FormatException('Truncated ZIP entry data for $entryName');
      }

      final compressedSlice = zipBytes.sublist(dataStart, dataEnd);
      final Uint8List rawBytes;
      if (method == 0) {
        rawBytes = Uint8List.fromList(compressedSlice);
      } else if (method == 8) {
        rawBytes = Uint8List.fromList(inflateCodec.decode(compressedSlice));
      } else {
        throw FormatException('Unsupported ZIP compression method $method');
      }

      if (rawBytes.length != uncompressedSize) {
        throw FormatException('Uncompressed size mismatch for $entryName');
      }
      if (crc32(rawBytes) != expectedCrc) {
        throw FormatException('CRC-32 mismatch for $entryName');
      }

      entries[entryName] = rawBytes;
    }

    return entries;
  }

  /// Inspects a binary CRX3 buffer, validating magic, version, header length,
  /// protobuf header, ZIP archive, and optional `manifest.json`.
  static Crx3InspectionResult inspect(Uint8List bytes) {
    if (bytes.length < 12) {
      throw const FormatException('CRX file shorter than 12-byte header prefix');
    }
    final magic = String.fromCharCodes(bytes.sublist(0, 4));
    if (magic != 'Cr24') {
      throw FormatException('Invalid CRX magic "$magic" (expected "Cr24")');
    }

    final view = ByteData.sublistView(bytes);
    final version = view.getUint32(4, Endian.little);
    if (version != 3) {
      throw FormatException('Unsupported CRX version $version (expected 3)');
    }

    final headerSize = view.getUint32(8, Endian.little);
    final zipOffset = 12 + headerSize;
    if (zipOffset > bytes.length) {
      throw FormatException(
        'Truncated CRX3 header: expected $zipOffset bytes, found ${bytes.length}',
      );
    }

    final headerBytes = bytes.sublist(12, zipOffset);
    final parsedHeader = _parseCrxFileHeader(headerBytes);
    final extensionId = parsedHeader.extensionId;
    if (extensionId == null) {
      throw const FormatException('CRX3 header missing crx_id and public_key');
    }

    final zipBytes = bytes.sublist(zipOffset);
    final entries = extractAndVerifyZip(zipBytes);

    Map<String, Object?>? manifest;
    final manifestBytes = entries['manifest.json'];
    if (manifestBytes != null) {
      final decoded = jsonDecode(utf8.decode(manifestBytes));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('manifest.json root must be a JSON object');
      }
      manifest = decoded;
    }

    return Crx3InspectionResult(
      magic: magic,
      version: version,
      headerSize: headerSize,
      zipOffset: zipOffset,
      extensionId: extensionId,
      publicKey: parsedHeader.publicKey,
      entries: entries,
      manifest: manifest,
    );
  }
}

Map<String, Uint8List> _readDirectoryEntries(Directory dir) {
  final out = <String, Uint8List>{};
  final rootPath = dir.path.endsWith('/') ? dir.path : '${dir.path}/';
  for (final entity in dir.listSync(recursive: true)) {
    if (entity is File) {
      final relPath = entity.path.startsWith(rootPath)
          ? entity.path.substring(rootPath.length)
          : entity.uri.pathSegments.last;
      out[relPath] = entity.readAsBytesSync();
    }
  }
  return out;
}

Map<String, Uint8List> _defaultDnrBlockerEntries() {
  final manifest = const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'manifest_version': 3,
    'name': 'Rogue E2E DNR Blocker',
    'version': '1.0.0',
    'description': 'Synthetic MV3 declarativeNetRequest blocker and redirector for E2E testing.',
    'permissions': <String>['declarativeNetRequest'],
    'host_permissions': <String>['<all_urls>'],
    'declarative_net_request': <String, Object?>{
      'rule_resources': <Map<String, Object?>>[
        <String, Object?>{
          'id': 'ruleset_1',
          'enabled': true,
          'path': 'rules.json',
        },
      ],
    },
    'action': <String, Object?>{
      'default_popup': 'popup.html',
      'default_title': 'Rogue DNR Blocker',
      'default_icon': <String, String>{'48': 'icon48.png'},
    },
    'icons': <String, String>{'48': 'icon48.png'},
  });

  final rules = const JsonEncoder.withIndent('  ').convert(<Map<String, Object?>>[
    <String, Object?>{
      'id': 1,
      'priority': 1,
      'action': <String, Object?>{'type': 'block'},
      'condition': <String, Object?>{
        'urlFilter': '||ads.sarah-rogue.me^',
        'resourceTypes': <String>['script', 'image', 'xmlhttprequest'],
      },
    },
    <String, Object?>{
      'id': 2,
      'priority': 1,
      'action': <String, Object?>{'type': 'block'},
      'condition': <String, Object?>{
        'urlFilter': '*://tracking.example.net/pixel*',
        'resourceTypes': <String>['image', 'sub_frame'],
      },
    },
    <String, Object?>{
      'id': 3,
      'priority': 2,
      'action': <String, Object?>{
        'type': 'redirect',
        'redirect': <String, Object?>{'url': 'https://clean.example.org/stub.js'},
      },
      'condition': <String, Object?>{
        'urlFilter': '||analytics.example.org/beacon.js',
        'resourceTypes': <String>['script'],
      },
    },
    <String, Object?>{
      'id': 4,
      'priority': 2,
      'action': <String, Object?>{
        'type': 'redirect',
        'redirect': <String, Object?>{'extensionPath': '/blocked.html'},
      },
      'condition': <String, Object?>{
        'urlFilter': '||malware.example.test/landing',
        'resourceTypes': <String>['main_frame'],
      },
    },
  ]);

  return <String, Uint8List>{
    'manifest.json': Uint8List.fromList(utf8.encode('$manifest\n')),
    'rules.json': Uint8List.fromList(utf8.encode('$rules\n')),
    'blocked.html': Uint8List.fromList(
      utf8.encode(
        '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Blocked by Rogue DNR Blocker</title></head><body><h1>Request Blocked</h1></body></html>\n',
      ),
    ),
    'popup.html': Uint8List.fromList(
      utf8.encode(
        '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Rogue DNR Blocker</title></head><body><h1 id="title">Rogue DNR Blocker</h1><p id="status">Loading ruleset...</p><script src="popup.js"></script></body></html>\n',
      ),
    ),
    'popup.js': Uint8List.fromList(
      utf8.encode('console.log(chrome.runtime.getManifest().name);\n'),
    ),
    'icon48.png': buildSolidPng48(r: 0x1a, g: 0x73, b: 0xe8),
  };
}

Map<String, Uint8List> _defaultContentPopupEntries() {
  final manifest = const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'manifest_version': 3,
    'name': 'Rogue E2E Content & Popup',
    'version': '1.2.0',
    'description': 'Synthetic MV3 content script (all run_at phases + exclude_matches + CSS) and popup exercising chrome.storage/runtime/tabs.',
    'permissions': <String>['storage', 'tabs'],
    'host_permissions': <String>['<all_urls>'],
    'action': <String, Object?>{
      'default_popup': 'popup.html',
      'default_title': 'Rogue Content & Popup',
      'default_icon': <String, String>{'48': 'icon48.png'},
    },
    'icons': <String, String>{'48': 'icon48.png'},
    'content_scripts': <Map<String, Object?>>[
      <String, Object?>{
        'matches': <String>['https://*.sarah-rogue.me/*', 'http://*.sarah-rogue.me/*'],
        'exclude_matches': <String>['https://admin.sarah-rogue.me/*'],
        'js': <String>['content_start.js'],
        'css': <String>['content.css'],
        'run_at': 'document_start',
      },
      <String, Object?>{
        'matches': <String>['https://*.sarah-rogue.me/*'],
        'exclude_matches': <String>['https://admin.sarah-rogue.me/*'],
        'js': <String>['content_end.js'],
        'run_at': 'document_end',
      },
      <String, Object?>{
        'matches': <String>['<all_urls>'],
        'exclude_matches': <String>['https://admin.sarah-rogue.me/*'],
        'js': <String>['content_idle.js'],
        'run_at': 'document_idle',
      },
    ],
  });

  return <String, Uint8List>{
    'manifest.json': Uint8List.fromList(utf8.encode('$manifest\n')),
    'content.css': Uint8List.fromList(
      utf8.encode('#rogue-e2e-banner { border: 2px solid #1a73e8; padding: 8px; }\n'),
    ),
    'content_start.js': Uint8List.fromList(
      utf8.encode("window.__rogueContentStart = true;\n"),
    ),
    'content_end.js': Uint8List.fromList(
      utf8.encode("window.__rogueContentEnd = true;\n"),
    ),
    'content_idle.js': Uint8List.fromList(
      utf8.encode("window.__rogueContentIdle = true;\n"),
    ),
    'popup.html': Uint8List.fromList(
      utf8.encode(
        '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Rogue Content &amp; Popup</title></head><body><p id="status">Initializing...</p><script src="popup.js"></script></body></html>\n',
      ),
    ),
    'popup.js': Uint8List.fromList(
      utf8.encode('console.log(chrome.runtime.getManifest().name);\n'),
    ),
    'icon48.png': buildSolidPng48(r: 0x34, g: 0xa8, b: 0x53),
  };
}

/// Generates all 10 valid and negative `.crx` E2E fixtures in [outDir].
///
/// When `unpacked_dnr_blocker/` or `unpacked_content_popup/` exist under [outDir],
/// their exact on-disk files are packaged into `valid_dnr_blocker.crx` and
/// `valid_content_popup.crx` so binary archives match the unpacked directories
/// byte-for-byte.
List<File> generateAllE2eFixtures(Directory outDir) {
  outDir.createSync(recursive: true);

  final dnrDir = Directory('${outDir.path}/unpacked_dnr_blocker');
  final dnrEntries = dnrDir.existsSync()
      ? _readDirectoryEntries(dnrDir)
      : _defaultDnrBlockerEntries();

  final contentDir = Directory('${outDir.path}/unpacked_content_popup');
  final contentEntries = contentDir.existsSync()
      ? _readDirectoryEntries(contentDir)
      : _defaultContentPopupEntries();

  final fixtures = <String, Uint8List>{
    'valid_dnr_blocker.crx': buildCrx3FromEntries(
      dnrEntries,
      keySeed: 'valid_dnr_blocker',
    ),
    'valid_content_popup.crx': buildCrx3FromEntries(
      contentEntries,
      keySeed: 'valid_content_popup',
    ),
    'valid_minimal.crx': buildCrx3(_minimalMv3Zip(), keySeed: 'valid_minimal'),
    'invalid_magic.crx': buildInvalidMagicCrx(),
    'crx2_legacy.crx': buildCrx2Legacy(),
    'truncated_header.crx': buildTruncatedHeaderCrx(),
    'corrupt_zip.crx': buildCorruptZipCrx(),
    'missing_manifest.crx': buildMissingManifestCrx(),
    'malformed_manifest.crx': buildMalformedManifestCrx(),
    'mv2_unsupported.crx': buildMv2UnsupportedCrx(),
  };

  final written = <File>[];
  for (final entry in fixtures.entries) {
    final file = File('${outDir.path}/${entry.key}');
    file.writeAsBytesSync(entry.value, flush: true);
    written.add(file);
  }
  return written;
}
