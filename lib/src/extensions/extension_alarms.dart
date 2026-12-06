import 'dart:async';

import '../contracts/persistence_port.dart';
import 'extension_service.dart' show ExtensionApiException;

/// `chrome.alarms`, as Chromium's AlarmManager runs it
/// (extensions/browser/api/alarms):
///
///  - Alarms are per extension and profile, keyed by name ("" by default);
///    creating one replaces an alarm of the same name.
///  - `when` and `delayInMinutes` are exclusive; one of them or
///    `periodInMinutes` is required. Delays and periods under 30 seconds
///    are raised to 30 seconds, as for any packed extension.
///  - At most 500 alarms per extension.
///  - Alarms persist across restarts; one that came due while the browser
///    was closed fires when the extension next runs.
class ExtensionAlarms {
  ExtensionAlarms({
    required this._store,
    required this.onAlarm,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Fired when an alarm goes off, with the `Alarm` object Chrome passes to
  /// `alarms.onAlarm` listeners.
  final void Function(
    String profileId,
    String extensionId,
    Map<String, dynamic> alarm,
  ) onAlarm;

  final PersistenceStore _store;
  final DateTime Function() _now;

  static const double minimumMinutes = 0.5;
  static const int maxAlarms = 500;

  /// "profile/ext" → name → alarm.
  final Map<String, Map<String, Map<String, dynamic>>> _alarms =
      <String, Map<String, Map<String, dynamic>>>{};
  final Map<String, Timer> _timers = <String, Timer>{};
  final Set<String> _active = <String>{};

  static String storageKey(String extensionId, String profileId) =>
      'ext_alarms_${extensionId}_$profileId';

  String _key(String profileId, String extensionId) => '$profileId/$extensionId';

  Future<Map<String, Map<String, dynamic>>> _load(
    String profileId,
    String extensionId,
  ) async {
    final key = _key(profileId, extensionId);
    final cached = _alarms[key];
    if (cached != null) return cached;
    final saved = await _store.readJson(storageKey(extensionId, profileId));
    final out = <String, Map<String, dynamic>>{};
    final list = saved?['alarms'];
    if (list is List) {
      for (final a in list) {
        if (a is Map && a['name'] is String && a['scheduledTime'] is num) {
          out[a['name'] as String] = Map<String, dynamic>.from(a);
        }
      }
    }
    return _alarms[key] = out;
  }

  Future<void> _save(String profileId, String extensionId) async {
    final alarms = _alarms[_key(profileId, extensionId)] ?? const {};
    await _store.writeJson(storageKey(extensionId, profileId), <String, dynamic>{
      'alarms': alarms.values.toList(growable: false),
    });
  }

  /// Schedules the alarms of [extensionIds] (the extensions running in
  /// [profileId]) and stops the timers of any others in that profile.
  Future<void> syncActive(String profileId, Iterable<String> extensionIds) async {
    final wanted = extensionIds.map((id) => _key(profileId, id)).toSet();
    for (final key in _active.where((k) => k.startsWith('$profileId/')).toList()) {
      if (wanted.contains(key)) continue;
      _active.remove(key);
      _timers.keys
          .where((t) => t.startsWith('$key/'))
          .toList()
          .forEach((t) => _timers.remove(t)?.cancel());
    }
    for (final id in extensionIds) {
      final key = _key(profileId, id);
      if (!_active.add(key)) continue;
      final alarms = await _load(profileId, id);
      for (final name in alarms.keys.toList()) {
        _schedule(profileId, id, name);
      }
    }
  }

  void _schedule(String profileId, String extensionId, String name) {
    final key = _key(profileId, extensionId);
    final timerKey = '$key/$name';
    _timers.remove(timerKey)?.cancel();
    if (!_active.contains(key)) return;
    final alarm = _alarms[key]?[name];
    if (alarm == null) return;
    final due = (alarm['scheduledTime'] as num).toDouble();
    final wait = due - _now().millisecondsSinceEpoch;
    _timers[timerKey] = Timer(
      Duration(milliseconds: wait < 0 ? 0 : wait.ceil()),
      () => _fire(profileId, extensionId, name),
    );
  }

  void _fire(String profileId, String extensionId, String name) {
    final key = _key(profileId, extensionId);
    _timers.remove('$key/$name');
    final alarms = _alarms[key];
    final alarm = alarms?[name];
    if (alarms == null || alarm == null) return;
    onAlarm(profileId, extensionId, Map<String, dynamic>.from(alarm));
    final period = alarm['periodInMinutes'];
    if (period is num) {
      final periodMs = period * 60000;
      final now = _now().millisecondsSinceEpoch;
      var next = (alarm['scheduledTime'] as num).toDouble() + periodMs;
      if (next < now) next = now + periodMs.toDouble();
      alarm['scheduledTime'] = next;
      _schedule(profileId, extensionId, name);
    } else {
      alarms.remove(name);
    }
    unawaited(_save(profileId, extensionId));
  }

  static double? _minutes(Object? v, String field) {
    if (v == null) return null;
    if (v is! num || v.isNaN || v.isInfinite) {
      throw ExtensionApiException(
        "Error in invocation of alarms.create(optional string name, "
        "alarms.AlarmCreateInfo alarmInfo, optional function callback): "
        "Error at parameter 'alarmInfo': Error at property '$field': "
        'Invalid type: expected number, found ${v.runtimeType}.',
      );
    }
    final d = v.toDouble();
    return d < minimumMinutes ? minimumMinutes : d;
  }

  /// `alarms.create([name], alarmInfo)`.
  Future<void> create(
    String profileId,
    String extensionId,
    List<dynamic> args,
  ) async {
    var name = '';
    Object? info;
    if (args.isNotEmpty && args[0] is String) {
      name = args[0] as String;
      info = args.length > 1 ? args[1] : null;
    } else {
      info = args.isNotEmpty ? args[0] : null;
    }
    if (info is! Map) {
      throw const ExtensionApiException(
        'Error in invocation of alarms.create(optional string name, '
        'alarms.AlarmCreateInfo alarmInfo, optional function callback): '
        'No matching signature.',
      );
    }
    final when = info['when'];
    final delay = _minutes(info['delayInMinutes'], 'delayInMinutes');
    final period = _minutes(info['periodInMinutes'], 'periodInMinutes');
    if (when != null && delay != null) {
      throw const ExtensionApiException(
        'Cannot set both when and delayInMinutes.',
      );
    }
    if (when == null && delay == null && period == null) {
      throw const ExtensionApiException(
        'Must set at least one of when, delayInMinutes, or periodInMinutes.',
      );
    }
    final now = _now().millisecondsSinceEpoch.toDouble();
    final double scheduled;
    if (when is num) {
      scheduled = when.toDouble();
    } else if (when != null) {
      throw const ExtensionApiException(
        "Error at property 'when': Invalid type: expected number.",
      );
    } else {
      scheduled = now + (delay ?? period!) * 60000;
    }

    final alarms = await _load(profileId, extensionId);
    if (!alarms.containsKey(name) && alarms.length >= maxAlarms) {
      throw const ExtensionApiException(
        'An extension cannot have more than $maxAlarms active alarms.',
      );
    }
    alarms[name] = <String, dynamic>{
      'name': name,
      'scheduledTime': scheduled,
      'periodInMinutes': ?period,
    };
    _schedule(profileId, extensionId, name);
    await _save(profileId, extensionId);
  }

  /// `alarms.get([name])`: the alarm, or null (undefined in Chrome).
  Future<Map<String, dynamic>?> get(
    String profileId,
    String extensionId,
    String name,
  ) async {
    final alarm = (await _load(profileId, extensionId))[name];
    return alarm == null ? null : Map<String, dynamic>.from(alarm);
  }

  Future<List<Map<String, dynamic>>> getAll(
    String profileId,
    String extensionId,
  ) async =>
      (await _load(profileId, extensionId))
          .values
          .map(Map<String, dynamic>.from)
          .toList(growable: false);

  /// `alarms.clear([name])`: whether an alarm was cleared.
  Future<bool> clear(String profileId, String extensionId, String name) async {
    final alarms = await _load(profileId, extensionId);
    if (alarms.remove(name) == null) return false;
    _timers.remove('${_key(profileId, extensionId)}/$name')?.cancel();
    await _save(profileId, extensionId);
    return true;
  }

  Future<bool> clearAll(String profileId, String extensionId) async {
    final alarms = await _load(profileId, extensionId);
    for (final name in alarms.keys.toList()) {
      _timers.remove('${_key(profileId, extensionId)}/$name')?.cancel();
    }
    alarms.clear();
    await _save(profileId, extensionId);
    return true;
  }

  /// Forgets every alarm of [extensionId] (uninstall).
  Future<void> removeExtension(String extensionId) async {
    for (final key in _alarms.keys.where((k) => k.endsWith('/$extensionId')).toList()) {
      _alarms.remove(key);
      _active.remove(key);
    }
    for (final t in _timers.keys.where((t) => t.contains('/$extensionId/')).toList()) {
      _timers.remove(t)?.cancel();
    }
    for (final key in await _store.listKeys(prefix: 'ext_alarms_${extensionId}_')) {
      await _store.deleteKey(key);
    }
  }

  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
  }
}
