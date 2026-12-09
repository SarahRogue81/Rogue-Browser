import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../contracts/persistence_port.dart';
import '../contracts/platform_port.dart';

export '../contracts/persistence_port.dart'
    show PersistenceStore, InMemoryPersistenceStore;

final class AppStoragePaths {
  const AppStoragePaths._();

  static Future<Directory> resolveStateDirectory({
    PlatformIntegrationPort? platformPort,
    Directory? overrideDirectory,
    String subdirectory = 'rogue_state',
  }) async {
    if (overrideDirectory != null) {
      if (!await overrideDirectory.exists()) {
        await overrideDirectory.create(recursive: true);
      }
      return overrideDirectory;
    }
    if (platformPort != null) {
      final dirs = await platformPort.getAppDirectories();
      final dir = Directory(p.join(dirs.filesDir, subdirectory));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }
    throw StateError(
      'Either overrideDirectory or platformPort must be provided.',
    );
  }
}

class FilePersistenceStore implements PersistenceStore {
  FilePersistenceStore(this.directory);

  final Directory directory;
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};
  int _tempCounter = 0;

  static Future<FilePersistenceStore> fromPlatformPort(
    PlatformIntegrationPort platformPort, {
    String subdirectory = 'rogue_state',
  }) async {
    final dir = await AppStoragePaths.resolveStateDirectory(
      platformPort: platformPort,
      subdirectory: subdirectory,
    );
    return FilePersistenceStore(dir);
  }

  @override
  Future<Map<String, dynamic>?> readJson(String key) {
    final stem = encodeKeyToStem(key);
    return _serialized(stem, () async {
      final file = _fileForStem(stem);
      if (!await file.exists()) {
        return null;
      }
      try {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
        return null;
      } on FormatException {
        return null;
      } on FileSystemException {
        return null;
      }
    });
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) {
    final stem = encodeKeyToStem(key);
    final encoded = jsonEncode(value);
    return _serialized(stem, () async {
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      final target = _fileForStem(stem);
      final tmpFile = File(
        p.join(directory.path, '$stem.tmp.$pid.${++_tempCounter}'),
      );
      try {
        await tmpFile.writeAsString(encoded, flush: true);
        await tmpFile.rename(target.path);
      } catch (e) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } on FileSystemException {
            // Best-effort cleanup of failed temp write.
          }
        }
        rethrow;
      }
    });
  }

  @override
  Future<void> deleteKey(String key) {
    final stem = encodeKeyToStem(key);
    return _serialized(stem, () async {
      final target = _fileForStem(stem);
      if (await target.exists()) {
        try {
          await target.delete();
        } on PathNotFoundException {
          // Already deleted.
        }
      }
    });
  }

  @override
  Future<List<String>> listKeys({String? prefix}) async {
    if (_keyQueues.isNotEmpty) {
      await Future.wait(_keyQueues.values.toList());
    }
    if (!await directory.exists()) {
      return const <String>[];
    }
    final keys = <String>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final base = p.basename(entity.path);
      if (!base.endsWith('.json')) continue;
      final stem = base.substring(0, base.length - '.json'.length);
      final decoded = decodeStemToKey(stem);
      if (decoded == null) continue;
      if (prefix == null || decoded.startsWith(prefix)) {
        keys.add(decoded);
      }
    }
    keys.sort();
    return keys;
  }

  Future<T> _serialized<T>(String stem, Future<T> Function() action) {
    final previous = _keyQueues[stem] ?? Future<void>.value();
    final future = previous.then((_) => action());
    final tracked = future.then<void>((_) {}, onError: (_) {});
    _keyQueues[stem] = tracked;
    tracked.whenComplete(() {
      if (identical(_keyQueues[stem], tracked)) {
        _keyQueues.remove(stem);
      }
    });
    return future;
  }

  File _fileForStem(String stem) => File(p.join(directory.path, '$stem.json'));

  @visibleForTesting
  static String encodeKeyToStem(String key) {
    if (key.isEmpty) {
      throw ArgumentError.value(key, 'key', 'Persistence key must not be empty');
    }
    final bytes = utf8.encode(key);
    final buffer = StringBuffer();
    for (final b in bytes) {
      final isAlphaNum =
          (b >= 0x30 && b <= 0x39) || // 0-9
          (b >= 0x41 && b <= 0x5A) || // A-Z
          (b >= 0x61 && b <= 0x7A) || // a-z
          b == 0x2D || // -
          b == 0x5F; // _
      if (isAlphaNum) {
        buffer.writeCharCode(b);
      } else {
        buffer.write('%');
        buffer.write(b.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }

  @visibleForTesting
  static String? decodeStemToKey(String stem) {
    if (stem.isEmpty) return null;
    final bytes = <int>[];
    for (var i = 0; i < stem.length; i++) {
      final unit = stem.codeUnitAt(i);
      if (unit == 0x25) {
        if (i + 2 >= stem.length) return null;
        final hex = stem.substring(i + 1, i + 3);
        final parsed = int.tryParse(hex, radix: 16);
        if (parsed == null) return null;
        bytes.add(parsed);
        i += 2;
      } else {
        bytes.add(unit);
      }
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }
}
