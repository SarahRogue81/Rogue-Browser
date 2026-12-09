import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:path/path.dart' as p;

/// Exception thrown when a CRX3 package is malformed, unsupported, or unsafe.
class Crx3ParseException implements FormatException {
  const Crx3ParseException(
    this.message, {
    this.offset,
    this.source,
  });

  @override
  final String message;

  @override
  final int? offset;

  @override
  final Object? source;

  @override
  String toString() {
    if (offset == null) {
      return 'Crx3ParseException: $message';
    }
    return 'Crx3ParseException (at offset $offset): $message';
  }
}

/// Parsed in-memory representation of a CRX3 package.
@immutable
class Crx3Package {
  const Crx3Package({
    required this.extensionId,
    required this.version,
    required this.headerLength,
    required this.zipOffset,
    this.publicKey,
    required this.entries,
  });

  /// 32-character lowercase `[a-p]` Chromium extension identifier.
  final String extensionId;

  /// CRX format version (always 3).
  final int version;

  /// Protobuf header length in bytes.
  final int headerLength;

  /// Byte offset where the embedded PKZIP payload begins (`12 + headerLength`).
  final int zipOffset;

  /// Optional DER-encoded public key extracted from `CrxFileHeader`.
  final Uint8List? publicKey;

  /// Extracted archive files keyed by sanitized POSIX relative paths.
  final Map<String, Uint8List> entries;
}

/// Result of safely unpacking a CRX3 package into a directory on disk.
@immutable
class Crx3UnpackResult {
  const Crx3UnpackResult({
    required this.package,
    required this.installPath,
    required this.extractedFiles,
  });

  final Crx3Package package;
  final String installPath;
  final List<String> extractedFiles;
}

/// Pure-Dart CRX3 parser and safe ZIP unpacker.
///
/// Implements FIPS 180-4 SHA-256 directly without external transitive imports.
class Crx3Parser {
  Crx3Parser._();

  static const String magic = 'Cr24';
  static const int supportedVersion = 3;
  static const int minPrefixBytes = 12;
  static const int defaultMaxTotalUncompressedBytes = 128 * 1024 * 1024;
  static const int defaultMaxEntryCount = 4096;

  static final RegExp _extensionIdPattern = RegExp(r'^[a-p]{32}$');
  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');

  static const List<int> _sha256Init = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];

  static const List<int> _sha256K = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  /// Returns whether [id] is a valid 32-character `[a-p]` Chromium extension ID.
  static bool isValidExtensionId(String id) => _extensionIdPattern.hasMatch(id);

  /// Converts 16 raw CRX ID bytes into a 32-character `[a-p]` extension ID.
  static String crxIdBytesToExtensionId(List<int> crxIdBytes) {
    if (crxIdBytes.length < 16) {
      throw Crx3ParseException(
        'CRX ID must be at least 16 bytes, got ${crxIdBytes.length}',
      );
    }
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      final byte = crxIdBytes[i] & 0xff;
      buffer.writeCharCode(0x61 + ((byte >> 4) & 0x0f));
      buffer.writeCharCode(0x61 + (byte & 0x0f));
    }
    return buffer.toString();
  }

  /// Derives a Chromium extension ID from a DER-encoded public key.
  static String deriveExtensionIdFromPublicKey(List<int> publicKeyBytes) {
    if (publicKeyBytes.isEmpty) {
      throw const Crx3ParseException('Public key cannot be empty');
    }
    final digest = sha256(publicKeyBytes);
    return crxIdBytesToExtensionId(digest.sublist(0, 16));
  }

  static int _rotr32(int x, int n) {
    final v = x & 0xffffffff;
    return (v >>> n) | ((v << (32 - n)) & 0xffffffff);
  }

  /// Self-contained FIPS 180-4 SHA-256 implementation returning 32 bytes.
  static Uint8List sha256(List<int> data) {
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
        final s0 = _rotr32(w[i - 15], 7) ^
            _rotr32(w[i - 15], 18) ^
            (w[i - 15] >>> 3);
        final s1 = _rotr32(w[i - 2], 17) ^
            _rotr32(w[i - 2], 19) ^
            (w[i - 2] >>> 10);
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

  /// Parses CRX3 [bytes] into memory, validating header, protobuf, ZIP CRC32,
  /// entry count, size limits, and path safety.
  static Crx3Package parseBytes(
    Uint8List bytes, {
    String? extensionIdHint,
    int maxTotalUncompressedBytes = defaultMaxTotalUncompressedBytes,
    int maxEntryCount = defaultMaxEntryCount,
  }) {
    if (bytes.length < minPrefixBytes) {
      throw Crx3ParseException(
        'CRX3 data too short (${bytes.length} bytes, minimum $minPrefixBytes)',
        offset: 0,
      );
    }

    final magicStr = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
    if (magicStr != magic) {
      throw Crx3ParseException(
        'Invalid CRX magic header "$magicStr" (expected "$magic")',
        offset: 0,
      );
    }

    final view = ByteData.sublistView(bytes);
    final version = view.getUint32(4, Endian.little);
    if (version != supportedVersion) {
      throw Crx3ParseException(
        'Unsupported CRX version $version (expected $supportedVersion)',
        offset: 4,
      );
    }

    final headerLength = view.getUint32(8, Endian.little);
    if (headerLength > bytes.length - minPrefixBytes) {
      throw Crx3ParseException(
        'Truncated CRX3 header: declared $headerLength bytes, '
        'only ${bytes.length - minPrefixBytes} remaining',
        offset: 8,
      );
    }

    final zipOffset = minPrefixBytes + headerLength;
    if (zipOffset >= bytes.length) {
      throw Crx3ParseException(
        'Empty ZIP payload in CRX3 package',
        offset: zipOffset,
      );
    }

    final headerBytes = Uint8List.sublistView(bytes, minPrefixBytes, zipOffset);
    final headerMeta = _parseCrxFileHeader(headerBytes);

    final zipBytes = Uint8List.sublistView(bytes, zipOffset);
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
    } on ArchiveException catch (e) {
      throw Crx3ParseException(
        'Invalid ZIP payload in CRX3 package: ${e.message}',
        offset: zipOffset,
        source: e,
      );
    } on RangeError catch (e) {
      throw Crx3ParseException(
        'Corrupt ZIP payload bounds in CRX3 package: $e',
        offset: zipOffset,
        source: e,
      );
    } on StateError catch (e) {
      throw Crx3ParseException(
        'Corrupt ZIP payload state in CRX3 package: $e',
        offset: zipOffset,
        source: e,
      );
    } on FormatException catch (e) {
      throw Crx3ParseException(
        'Malformed ZIP payload in CRX3 package: ${e.message}',
        offset: zipOffset,
        source: e,
      );
    }

    if (archive.files.length > maxEntryCount) {
      throw Crx3ParseException(
        'CRX3 archive contains too many entries (${archive.files.length} > $maxEntryCount)',
      );
    }

    final entries = <String, Uint8List>{};
    var totalUncompressedBytes = 0;

    for (final file in archive.files) {
      if (file.isSymbolicLink) {
        throw Crx3ParseException(
          'Symbolic links are not permitted in CRX3 archives: ${file.name}',
        );
      }

      final rawSlashNormalized = file.name.replaceAll('\\', '/');
      if (!file.isFile || rawSlashNormalized.endsWith('/')) {
        // Still validate directory path segments before skipping.
        if (rawSlashNormalized.isNotEmpty) {
          _validateRawPathSegments(
            rawSlashNormalized.endsWith('/')
                ? rawSlashNormalized.substring(0, rawSlashNormalized.length - 1)
                : rawSlashNormalized,
            allowEmpty: true,
          );
        }
        continue;
      }

      final cleanPath = sanitizeArchiveEntryPath(file.name);
      if (file.size < 0 ||
          file.size > maxTotalUncompressedBytes ||
          totalUncompressedBytes + file.size > maxTotalUncompressedBytes) {
        throw Crx3ParseException(
          'CRX3 archive exceeds maximum uncompressed size ($maxTotalUncompressedBytes bytes)',
        );
      }
      final dynamic rawContent = file.content;
      final Uint8List fileBytes;
      if (rawContent is Uint8List) {
        fileBytes = rawContent;
      } else if (rawContent is List<int>) {
        fileBytes = Uint8List.fromList(rawContent);
      } else {
        throw Crx3ParseException(
          'Unsupported archive entry content type for "$cleanPath"',
        );
      }

      totalUncompressedBytes += fileBytes.length;
      if (totalUncompressedBytes > maxTotalUncompressedBytes) {
        throw Crx3ParseException(
          'CRX3 archive exceeds maximum uncompressed size ($maxTotalUncompressedBytes bytes)',
        );
      }

      entries[cleanPath] = fileBytes;
    }

    final String extensionId;
    if (headerMeta.crxId != null) {
      extensionId = crxIdBytesToExtensionId(headerMeta.crxId!);
    } else if (headerMeta.publicKey != null) {
      extensionId = deriveExtensionIdFromPublicKey(headerMeta.publicKey!);
    } else if (extensionIdHint != null &&
        isValidExtensionId(extensionIdHint)) {
      extensionId = extensionIdHint;
    } else {
      extensionId = crxIdBytesToExtensionId(sha256(zipBytes).sublist(0, 16));
    }

    return Crx3Package(
      extensionId: extensionId,
      version: version,
      headerLength: headerLength,
      zipOffset: zipOffset,
      publicKey: headerMeta.publicKey,
      entries: Map<String, Uint8List>.unmodifiable(entries),
    );
  }

  /// Parses CRX3 [bytes] and safely extracts all entries into [targetDirectory].
  static Future<Crx3UnpackResult> unpackToDirectory(
    Uint8List bytes,
    Directory targetDirectory, {
    String? extensionIdHint,
    int maxTotalUncompressedBytes = defaultMaxTotalUncompressedBytes,
    int maxEntryCount = defaultMaxEntryCount,
  }) async {
    final pkg = parseBytes(
      bytes,
      extensionIdHint: extensionIdHint,
      maxTotalUncompressedBytes: maxTotalUncompressedBytes,
      maxEntryCount: maxEntryCount,
    );

    if (!await targetDirectory.exists()) {
      await targetDirectory.create(recursive: true);
    }

    final rootCanonical = p.normalize(targetDirectory.absolute.path);
    final extractedFiles = <String>[];

    for (final entry in pkg.entries.entries) {
      final cleanPath = sanitizeArchiveEntryPath(entry.key);
      final outPath = p.normalize(
        p.joinAll(<String>[rootCanonical, ...cleanPath.split('/')]),
      );
      if (!p.isWithin(rootCanonical, outPath)) {
        throw Crx3ParseException(
          'Archive entry escapes target directory: "${entry.key}"',
        );
      }

      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(entry.value, flush: true);
      extractedFiles.add(cleanPath);
    }

    extractedFiles.sort();
    return Crx3UnpackResult(
      package: pkg,
      installPath: rootCanonical,
      extractedFiles: List<String>.unmodifiable(extractedFiles),
    );
  }

  /// Validates and normalizes a ZIP entry path, throwing [Crx3ParseException]
  /// if the path attempts directory traversal, uses absolute/drive prefixes, or
  /// contains NUL bytes.
  static String sanitizeArchiveEntryPath(String rawPath) {
    return _validateRawPathSegments(rawPath, allowEmpty: false);
  }

  static String _validateRawPathSegments(
    String rawPath, {
    required bool allowEmpty,
  }) {
    if (rawPath.contains('\x00')) {
      throw Crx3ParseException(
        'Archive entry path contains NUL byte: "$rawPath"',
      );
    }

    final slashNormalized = rawPath.replaceAll('\\', '/');
    if (slashNormalized.isEmpty) {
      if (allowEmpty) return '';
      throw const Crx3ParseException('Archive entry path cannot be empty');
    }

    if (slashNormalized.startsWith('/') ||
        _windowsDrivePrefix.hasMatch(slashNormalized)) {
      throw Crx3ParseException(
        'Absolute or drive-prefixed archive path is not allowed: "$rawPath"',
      );
    }

    final rawSegments = slashNormalized.split('/');
    final cleanSegments = <String>[];
    for (final segment in rawSegments) {
      if (segment == '..') {
        throw Crx3ParseException(
          'Path traversal segment ".." is not allowed: "$rawPath"',
        );
      }
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      cleanSegments.add(segment);
    }

    if (cleanSegments.isEmpty) {
      if (allowEmpty) return '';
      throw Crx3ParseException(
        'Archive entry path resolves to empty: "$rawPath"',
      );
    }

    final cleanPath = cleanSegments.join('/');
    if (!p.posix.isWithin('/ext', '/ext/$cleanPath')) {
      throw Crx3ParseException(
        'Archive entry path escapes virtual root: "$rawPath"',
      );
    }
    return cleanPath;
  }

  static _CrxHeaderMetadata _parseCrxFileHeader(Uint8List headerBytes) {
    Uint8List? publicKey;
    Uint8List? crxId;

    var pos = 0;
    while (pos < headerBytes.length) {
      final tagResult = _readVarint(headerBytes, pos, minPrefixBytes + pos);
      final tag = tagResult.value;
      pos = tagResult.nextPos;

      final fieldNumber = tag >>> 3;
      final wireType = tag & 0x07;
      if (fieldNumber == 0) {
        throw Crx3ParseException(
          'Invalid protobuf field number 0 in CRX3 header',
          offset: minPrefixBytes + pos,
        );
      }

      switch (wireType) {
        case 0: // Varint
          pos = _readVarint(headerBytes, pos, minPrefixBytes + pos).nextPos;
          break;
        case 1: // 64-bit fixed
          if (pos + 8 > headerBytes.length) {
            throw Crx3ParseException(
              'Truncated 64-bit protobuf field in CRX3 header',
              offset: minPrefixBytes + pos,
            );
          }
          pos += 8;
          break;
        case 2: // Length-delimited
          final lenResult = _readVarint(headerBytes, pos, minPrefixBytes + pos);
          final len = lenResult.value;
          pos = lenResult.nextPos;
          if (len < 0 || len > headerBytes.length - pos) {
            throw Crx3ParseException(
              'Truncated length-delimited field $fieldNumber in CRX3 header',
              offset: minPrefixBytes + pos,
            );
          }
          final payload = Uint8List.sublistView(headerBytes, pos, pos + len);
          pos += len;

          if (fieldNumber == 2 || fieldNumber == 3) {
            // sha256_with_rsa (2) or sha256_with_ecdsa (3) -> AsymmetricKeyProof
            final proofKey = _parseAsymmetricKeyProof(
              payload,
              minPrefixBytes + pos - len,
            );
            if (proofKey != null && proofKey.isNotEmpty) {
              publicKey ??= proofKey;
            }
          } else if (fieldNumber == 10000) {
            // signed_header_data -> SignedData
            final parsedCrxId = _parseSignedData(
              payload,
              minPrefixBytes + pos - len,
            );
            if (parsedCrxId != null) {
              crxId ??= parsedCrxId;
            }
          }
          break;
        case 5: // 32-bit fixed
          if (pos + 4 > headerBytes.length) {
            throw Crx3ParseException(
              'Truncated 32-bit protobuf field in CRX3 header',
              offset: minPrefixBytes + pos,
            );
          }
          pos += 4;
          break;
        default:
          throw Crx3ParseException(
            'Unsupported protobuf wire type $wireType in CRX3 header',
            offset: minPrefixBytes + pos,
          );
      }
    }

    return _CrxHeaderMetadata(publicKey: publicKey, crxId: crxId);
  }

  static Uint8List? _parseAsymmetricKeyProof(
    Uint8List payload,
    int baseOffset,
  ) {
    var pos = 0;
    while (pos < payload.length) {
      final tagResult = _readVarint(payload, pos, baseOffset + pos);
      final tag = tagResult.value;
      pos = tagResult.nextPos;

      final fieldNumber = tag >>> 3;
      final wireType = tag & 0x07;
      if (wireType == 2) {
        final lenResult = _readVarint(payload, pos, baseOffset + pos);
        final len = lenResult.value;
        pos = lenResult.nextPos;
        if (len < 0 || len > payload.length - pos) {
          throw Crx3ParseException(
            'Truncated AsymmetricKeyProof field in CRX3 header',
            offset: baseOffset + pos,
          );
        }
        final fieldBytes = Uint8List.sublistView(payload, pos, pos + len);
        pos += len;
        if (fieldNumber == 1) {
          return Uint8List.fromList(fieldBytes);
        }
      } else {
        pos = _skipField(payload, pos, wireType, baseOffset + pos);
      }
    }
    return null;
  }

  static Uint8List? _parseSignedData(Uint8List payload, int baseOffset) {
    var pos = 0;
    while (pos < payload.length) {
      final tagResult = _readVarint(payload, pos, baseOffset + pos);
      final tag = tagResult.value;
      pos = tagResult.nextPos;

      final fieldNumber = tag >>> 3;
      final wireType = tag & 0x07;
      if (wireType == 2) {
        final lenResult = _readVarint(payload, pos, baseOffset + pos);
        final len = lenResult.value;
        pos = lenResult.nextPos;
        if (len < 0 || len > payload.length - pos) {
          throw Crx3ParseException(
            'Truncated SignedData field in CRX3 header',
            offset: baseOffset + pos,
          );
        }
        final fieldBytes = Uint8List.sublistView(payload, pos, pos + len);
        pos += len;
        if (fieldNumber == 1) {
          if (fieldBytes.length != 16) {
            throw Crx3ParseException(
              'Invalid SignedData.crx_id length ${fieldBytes.length} (expected 16)',
              offset: baseOffset + pos - len,
            );
          }
          return Uint8List.fromList(fieldBytes);
        }
      } else {
        pos = _skipField(payload, pos, wireType, baseOffset + pos);
      }
    }
    return null;
  }

  static int _skipField(
    Uint8List bytes,
    int pos,
    int wireType,
    int errorOffset,
  ) {
    switch (wireType) {
      case 0:
        return _readVarint(bytes, pos, errorOffset).nextPos;
      case 1:
        if (pos + 8 > bytes.length) {
          throw Crx3ParseException(
            'Truncated 64-bit protobuf field in CRX3 header',
            offset: errorOffset,
          );
        }
        return pos + 8;
      case 2:
        final lenResult = _readVarint(bytes, pos, errorOffset);
        if (lenResult.value < 0 ||
            lenResult.value > bytes.length - lenResult.nextPos) {
          throw Crx3ParseException(
            'Truncated length-delimited protobuf field in CRX3 header',
            offset: errorOffset,
          );
        }
        return lenResult.nextPos + lenResult.value;
      case 5:
        if (pos + 4 > bytes.length) {
          throw Crx3ParseException(
            'Truncated 32-bit protobuf field in CRX3 header',
            offset: errorOffset,
          );
        }
        return pos + 4;
      default:
        throw Crx3ParseException(
          'Unsupported protobuf wire type $wireType in CRX3 header',
          offset: errorOffset,
        );
    }
  }

  static _VarintResult _readVarint(
    Uint8List bytes,
    int startPos,
    int errorOffset,
  ) {
    var result = 0;
    var shift = 0;
    var pos = startPos;
    while (pos < bytes.length) {
      final b = bytes[pos++];
      if (shift == 63 && b > 0x01) {
        throw Crx3ParseException(
          'Protobuf varint overflow in CRX3 header',
          offset: errorOffset,
        );
      }
      result |= (b & 0x7f) << shift;
      if ((b & 0x80) == 0) {
        return _VarintResult(result, pos);
      }
      shift += 7;
      if (shift > 63) {
        throw Crx3ParseException(
          'Protobuf varint overflow in CRX3 header',
          offset: errorOffset,
        );
      }
    }
    throw Crx3ParseException(
      'Truncated protobuf varint in CRX3 header',
      offset: errorOffset,
    );
  }
}

class _VarintResult {
  const _VarintResult(this.value, this.nextPos);
  final int value;
  final int nextPos;
}

class _CrxHeaderMetadata {
  const _CrxHeaderMetadata({this.publicKey, this.crxId});
  final Uint8List? publicKey;
  final Uint8List? crxId;
}
