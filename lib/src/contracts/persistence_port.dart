import 'dart:convert';

abstract interface class PersistenceStore {
  /// Returns the JSON object stored under [key], or null if the key is
  /// missing, its contents are not valid JSON, or the JSON is not an object.
  /// Implementations must not throw for corrupt data.
  Future<Map<String, dynamic>?> readJson(String key);
  Future<void> writeJson(String key, Map<String, dynamic> value);
  Future<void> deleteKey(String key);
  Future<List<String>> listKeys({String? prefix});
}

class InMemoryPersistenceStore implements PersistenceStore {
  final Map<String, String> _storage = <String, String>{};

  @override
  Future<Map<String, dynamic>?> readJson(String key) async {
    final raw = _storage[key];
    if (raw == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return null;
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) async {
    _storage[key] = jsonEncode(value);
  }

  @override
  Future<void> deleteKey(String key) async {
    _storage.remove(key);
  }

  @override
  Future<List<String>> listKeys({String? prefix}) async {
    final keys = _storage.keys.where((k) => prefix == null || k.startsWith(prefix)).toList()
      ..sort();
    return keys;
  }
}
