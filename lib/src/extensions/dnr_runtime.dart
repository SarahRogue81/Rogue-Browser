import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;

import 'package:path/path.dart' as p;

import '../contracts/models.dart';
import '../contracts/persistence_port.dart';
import 'crx3_parser.dart';
import 'dnr_compiler.dart';
import 'mv3_manifest.dart';

/// An error a `chrome.declarativeNetRequest` call reports, as Chrome words
/// it.
class DnrApiException implements Exception {
  const DnrApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What a static ruleset holds: its valid rules, and how many are regex
/// rules.
typedef DnrRulesetCount = ({int rules, int regexRules});

/// Chrome's `declarativeNetRequest` limits.
abstract final class DnrLimits {
  static const int guaranteedMinimumStaticRules = 30000;
  static const int globalStaticRules = 300000;
  static const int maxDynamicRules = 30000;
  static const int maxUnsafeDynamicRules = 5000;
  static const int maxSessionRules = 5000;
  static const int maxUnsafeSessionRules = 5000;
  static const int maxRegexRules = 1000;
  static const int maxEnabledStaticRulesets = 50;
  static const int maxDisabledStaticRules = 5000;
  static const String dynamicRulesetId = '_dynamic';
  static const String sessionRulesetId = '_session';
}

/// The runtime half of `chrome.declarativeNetRequest`: which static
/// rulesets each extension has enabled, the static rules it disabled, its
/// dynamic rules (all kept across restarts, as in Chrome) and its session
/// rules (kept until Rogue closes). Native gets them as rulesets: each is
/// sent once, as compact JSON, and again only when it changes.
class DnrRuntime {
  DnrRuntime({required this._store, required this._invoke});

  static const String storageKey = 'extensions_dnr_state';

  /// Ruleset files this size or more are compiled in an isolate.
  static const int _isolateThresholdBytes = 256 * 1024;

  final PersistenceStore _store;
  final Future<dynamic> Function(String, Map<String, dynamic>) _invoke;

  /// Per `extensionId/profileId`: `version` (the extension version the
  /// static choices were made for), `enabled` (ruleset ids, or absent for
  /// the manifest's), `disabled` (ruleset id → rule ids), `dynamic` (rules)
  /// and `actionOptions`.
  final Map<String, Map<String, dynamic>> _state =
      <String, Map<String, dynamic>>{};

  /// Session rules by `extensionId/profileId`.
  final Map<String, List<Map<String, dynamic>>> _session =
      <String, List<Map<String, dynamic>>>{};

  /// Native keys of the dynamic and session rulesets, renewed on change.
  final Map<String, String> _liveKeys = <String, String>{};

  /// Rule counts of static rulesets, by `extensionId|rulesetId|install`.
  final Map<String, DnrRulesetCount> _counts = <String, DnrRulesetCount>{};

  /// Ruleset keys native is believed to hold.
  final Set<String> _sent = <String>{};

  final String _nonce = Random().nextInt(1 << 32).toRadixString(36);
  int _seq = 0;

  Future<void> load() async {
    final saved = await _store.readJson(storageKey);
    saved?.forEach((key, value) {
      if (value is Map) _state[key] = Map<String, dynamic>.from(value);
    });
  }

  Future<void> _save() => _store.writeJson(storageKey, _state);

  /// Forgets [extensionId] everywhere (it was uninstalled).
  Future<void> removeExtension(String extensionId) async {
    bool mine(String k) => k.startsWith('$extensionId/');
    final had = _state.keys.any(mine);
    _state.removeWhere((k, _) => mine(k));
    _session.removeWhere((k, _) => mine(k));
    _liveKeys.removeWhere((k, _) => mine(k));
    _counts.removeWhere((k, _) => k.startsWith('$extensionId|'));
    _sent.removeWhere((k) => k.startsWith('$extensionId|'));
    if (had) await _save();
  }

  Map<String, dynamic> _stateFor(ExtensionRecord record, String profileId) {
    final state = _state.putIfAbsent(
      '${record.id}/$profileId',
      () => <String, dynamic>{},
    );
    // As in Chrome, an update brings back the manifest's choice of static
    // rulesets and rules; dynamic rules stay.
    if (state['version'] != record.version) {
      state
        ..remove('enabled')
        ..remove('disabled')
        ..['version'] = record.version;
    }
    return state;
  }

  /// Whether [record] shows its matched action count as its badge in
  /// [profileId] (`setExtensionActionOptions`).
  bool displaysActionCount(ExtensionRecord record, String profileId) =>
      (_stateFor(record, profileId)['actionOptions']
          as Map?)?['displayActionCountAsBadgeText'] ==
      true;

  /// The enabled static rulesets of [record] in [profileId], in manifest
  /// order.
  List<Mv3DnrRuleResource> enabledRulesets(
    ExtensionRecord record,
    Mv3Manifest manifest,
    String profileId,
  ) {
    final chosen = _stateFor(record, profileId)['enabled'];
    if (chosen is! List) {
      return manifest.dnrRuleResources.where((r) => r.enabled).toList();
    }
    final ids = chosen.map((e) => '$e').toSet();
    return manifest.dnrRuleResources.where((r) => ids.contains(r.id)).toList();
  }

  Set<int> _disabledIn(
    ExtensionRecord record,
    String profileId,
    String rulesetId,
  ) {
    final disabled = _stateFor(record, profileId)['disabled'];
    final ids = disabled is Map ? disabled[rulesetId] : null;
    return ids is List ? ids.map((e) => (e as num).toInt()).toSet() : <int>{};
  }

  String _installTag(ExtensionRecord record) =>
      '${record.version}@${record.installedAt.millisecondsSinceEpoch}';

  Future<DnrRulesetCount> _count(
    ExtensionRecord record,
    Mv3DnrRuleResource resource,
  ) async {
    final key = '${record.id}|${resource.id}|${_installTag(record)}';
    final known = _counts[key];
    if (known != null) return known;
    final built = await _buildStatic(record, resource, const <int>{});
    return _counts[key] = built.count;
  }

  Future<({DnrRulesetCount count, String json})> _buildStatic(
    ExtensionRecord record,
    Mv3DnrRuleResource resource,
    Set<int> disabled,
  ) {
    String path;
    try {
      final clean = Crx3Parser.sanitizeArchiveEntryPath(resource.path);
      path = p.joinAll(<String>[record.installPath, ...clean.split('/')]);
    } on Crx3ParseException {
      path = '';
    }
    final extensionId = record.id;
    final off = disabled.toList();
    // Large lists (tens of thousands of rules) are read and compiled off
    // the UI thread; small ones aren't worth an isolate.
    final file = File(path);
    if (path.isEmpty ||
        !file.existsSync() ||
        file.lengthSync() < _isolateThresholdBytes) {
      return Future<({DnrRulesetCount count, String json})>.value(
        _compileStaticFile(path, extensionId, off),
      );
    }
    return Isolate.run(() => _compileStaticFile(path, extensionId, off));
  }

  /// How many more static rules [record] may enable in [profileId], from
  /// its guaranteed minimum and the profile's share of the global limit.
  Future<int> availableStaticRuleCount(
    ExtensionRecord record,
    String profileId,
    Iterable<(ExtensionRecord, Mv3Manifest)> enabledExtensions,
    Mv3Manifest manifest,
  ) async {
    var mine = 0;
    for (final r in enabledRulesets(record, manifest, profileId)) {
      mine += (await _count(record, r)).rules;
    }
    final othersOver = await _othersOverGuaranteed(
      record.id,
      profileId,
      enabledExtensions,
    );
    final global = DnrLimits.globalStaticRules - othersOver;
    return DnrLimits.guaranteedMinimumStaticRules + global - mine < 0
        ? 0
        : DnrLimits.guaranteedMinimumStaticRules + global - mine;
  }

  Future<int> _othersOverGuaranteed(
    String extensionId,
    String profileId,
    Iterable<(ExtensionRecord, Mv3Manifest)> enabledExtensions,
  ) async {
    var over = 0;
    for (final (other, otherManifest) in enabledExtensions) {
      if (other.id == extensionId) continue;
      var count = 0;
      for (final r in enabledRulesets(other, otherManifest, profileId)) {
        count += (await _count(other, r)).rules;
      }
      if (count > DnrLimits.guaranteedMinimumStaticRules) {
        over += count - DnrLimits.guaranteedMinimumStaticRules;
      }
    }
    return over;
  }

  /// Calls that change an extension's rules, waiting their turn: one
  /// queue for its rulesets, one for its dynamic and session rules.
  final Map<String, Future<void>> _queues = <String, Future<void>>{};

  /// The queue [method] waits in, as Chrome's `RulesMonitorService` has
  /// them; null for calls that don't wait.
  static String? _queueOf(String method) => switch (method) {
    'updateEnabledRulesets' ||
    'updateStaticRules' ||
    'getDisabledRuleIds' => 'rulesets',
    'updateDynamicRules' || 'updateSessionRules' => 'rules',
    _ => null,
  };

  /// A `chrome.declarativeNetRequest` call. Returns true in [changed]'s
  /// stead when native's rules must be resent: callers resync then.
  ///
  /// As in Chrome, an extension's calls that change the same rules run one
  /// at a time, in the order they came: each reads what the last one left.
  /// (Malwarebytes turns its three protections on or off together.)
  Future<({dynamic result, bool changed})> handle({
    required ExtensionRecord record,
    required Mv3Manifest manifest,
    required String profileId,
    required String method,
    required List<dynamic> args,
    required Iterable<(ExtensionRecord, Mv3Manifest)> enabledExtensions,
  }) {
    Future<({dynamic result, bool changed})> run() => _handle(
      record: record,
      manifest: manifest,
      profileId: profileId,
      method: method,
      args: args,
      enabledExtensions: enabledExtensions,
    );
    final queue = _queueOf(method);
    if (queue == null) return run();
    final key = '${record.id}/$profileId/$queue';
    final result = (_queues[key] ?? Future<void>.value()).then((_) => run());
    final Future<void> tail = result.then<void>((_) {}, onError: (_) {});
    _queues[key] = tail;
    tail.whenComplete(() {
      if (identical(_queues[key], tail)) _queues.remove(key);
    });
    return result;
  }

  Future<({dynamic result, bool changed})> _handle({
    required ExtensionRecord record,
    required Mv3Manifest manifest,
    required String profileId,
    required String method,
    required List<dynamic> args,
    required Iterable<(ExtensionRecord, Mv3Manifest)> enabledExtensions,
  }) async {
    final options = args.isNotEmpty && args[0] is Map
        ? Map<String, dynamic>.from(args[0] as Map)
        : <String, dynamic>{};
    final key = '${record.id}/$profileId';
    switch (method) {
      case 'getEnabledRulesets':
        return (
          result: <String>[
            for (final r in enabledRulesets(record, manifest, profileId)) r.id,
          ],
          changed: false,
        );

      case 'updateEnabledRulesets':
        final known = <String>{for (final r in manifest.dnrRuleResources) r.id};
        final enable = _strings(options['enableRulesetIds']);
        final disable = _strings(options['disableRulesetIds']);
        for (final id in <String>[...enable, ...disable]) {
          if (!known.contains(id)) {
            throw DnrApiException('Invalid ruleset id: $id.');
          }
        }
        final now = <String>{
          for (final r in enabledRulesets(record, manifest, profileId)) r.id,
        };
        // Enabling takes priority over disabling, as in Chrome.
        final next = <String>{...now.difference(disable.toSet()), ...enable};
        if (next.length == now.length && next.containsAll(now)) {
          return (result: null, changed: false);
        }
        if (next.length > DnrLimits.maxEnabledStaticRulesets) {
          throw const DnrApiException(
            'The number of enabled static rulesets exceeds the enabled '
            'ruleset count limit.',
          );
        }
        var rules = 0;
        var regexRules = 0;
        for (final r in manifest.dnrRuleResources) {
          if (!next.contains(r.id)) continue;
          final count = await _count(record, r);
          rules += count.rules;
          regexRules += count.regexRules;
        }
        if (regexRules > DnrLimits.maxRegexRules) {
          throw const DnrApiException(
            'The set of enabled rulesets exceeds the regular expression rule '
            'count limit.',
          );
        }
        final othersOver = await _othersOverGuaranteed(
          record.id,
          profileId,
          enabledExtensions,
        );
        if (rules >
            DnrLimits.guaranteedMinimumStaticRules +
                DnrLimits.globalStaticRules -
                othersOver) {
          throw const DnrApiException(
            'The set of enabled rulesets exceeds the rule count limit.',
          );
        }
        _stateFor(record, profileId)['enabled'] = <String>[
          for (final r in manifest.dnrRuleResources)
            if (next.contains(r.id)) r.id,
        ];
        await _save();
        return (result: null, changed: true);

      case 'getAvailableStaticRuleCount':
        return (
          result: await availableStaticRuleCount(
            record,
            profileId,
            enabledExtensions,
            manifest,
          ),
          changed: false,
        );

      case 'updateStaticRules':
      case 'getDisabledRuleIds':
        final rulesetId = '${options['rulesetId']}';
        if (!manifest.dnrRuleResources.any((r) => r.id == rulesetId)) {
          throw DnrApiException('Invalid ruleset id: $rulesetId.');
        }
        final disabled = _disabledIn(record, profileId, rulesetId);
        if (method == 'getDisabledRuleIds') {
          return (result: disabled.toList()..sort(), changed: false);
        }
        final off = _ints(options['disableRuleIds']).toSet();
        // Disabling takes priority over enabling, as in Chrome.
        final next = <int>{
          ...disabled.difference(_ints(options['enableRuleIds']).toSet()),
          ...off,
        };
        if (next.length == disabled.length && next.containsAll(disabled)) {
          return (result: null, changed: false);
        }
        final all = _stateFor(record, profileId)['disabled'];
        final byRuleset = all is Map
            ? Map<String, dynamic>.from(all)
            : <String, dynamic>{};
        final total = byRuleset.entries
            .where((e) => e.key != rulesetId)
            .fold<int>(0, (n, e) => n + (e.value as List).length);
        if (total + next.length > DnrLimits.maxDisabledStaticRules) {
          throw const DnrApiException(
            'The number of disabled static rules exceeds the disabled rule '
            'count limit.',
          );
        }
        if (next.isEmpty) {
          byRuleset.remove(rulesetId);
        } else {
          byRuleset[rulesetId] = next.toList()..sort();
        }
        _stateFor(record, profileId)['disabled'] = byRuleset;
        await _save();
        return (result: null, changed: true);

      case 'getDynamicRules':
      case 'getSessionRules':
        final rules = method == 'getDynamicRules'
            ? _dynamicRules(record, profileId)
            : _session[key] ?? const <Map<String, dynamic>>[];
        final only = options['ruleIds'] is List
            ? _ints(options['ruleIds']).toSet()
            : null;
        return (
          result: <Map<String, dynamic>>[
            for (final r in rules)
              if (only == null || only.contains(r['id']))
                jsonDecode(jsonEncode(r)) as Map<String, dynamic>,
          ],
          changed: false,
        );

      case 'updateDynamicRules':
      case 'updateSessionRules':
        final session = method == 'updateSessionRules';
        final current = session
            ? _session[key] ?? const <Map<String, dynamic>>[]
            : _dynamicRules(record, profileId);
        final remove = _ints(options['removeRuleIds']).toSet();
        final add = <Map<String, dynamic>>[
          for (final raw in options['addRules'] as List? ?? const <dynamic>[])
            if (raw is Map) jsonDecode(jsonEncode(raw)) as Map<String, dynamic>,
        ];
        final kept = <Map<String, dynamic>>[
          for (final r in current)
            if (!remove.contains(r['id'])) r,
        ];
        final ids = <int>{for (final r in kept) (r['id'] as num).toInt()};
        for (final rule in add) {
          validateRuntimeRule(rule, session: session, extensionId: record.id);
          final id = (rule['id'] as num).toInt();
          if (!ids.add(id)) {
            throw DnrApiException(
              'Rule with id $id does not have a unique ID.',
            );
          }
        }
        final next = <Map<String, dynamic>>[...kept, ...add];
        _checkRuntimeCounts(next, session: session);
        if (session) {
          _session[key] = next;
        } else {
          _stateFor(record, profileId)['dynamic'] = next;
          await _save();
        }
        _liveKeys.remove('$key|${session ? 'x' : 'd'}');
        return (result: null, changed: true);

      case 'setExtensionActionOptions':
        // As in Chrome: the choice is kept first, then a tab update needs
        // it on. The service shows and changes the counts themselves.
        final state = _stateFor(record, profileId);
        final wanted = options['displayActionCountAsBadgeText'];
        if (wanted is bool &&
            wanted != displaysActionCount(record, profileId)) {
          state['actionOptions'] = <String, dynamic>{
            'displayActionCountAsBadgeText': wanted,
          };
          await _save();
        }
        if (options['tabUpdate'] is Map &&
            !displaysActionCount(record, profileId)) {
          throw const DnrApiException(
            'Cannot increment action count unless displaying action count as '
            'badge text.',
          );
        }
        return (result: null, changed: false);

      case 'isRegexSupported':
        final regex = '${options['regex']}';
        try {
          DnrCompiler.compileRule(<String, dynamic>{
            'id': 1,
            'action': <String, dynamic>{'type': 'block'},
            'condition': <String, dynamic>{
              'regexFilter': regex,
              if (options['isCaseSensitive'] == false)
                'isUrlFilterCaseSensitive': false,
            },
          }, extensionId: record.id);
          return (
            result: <String, dynamic>{'isSupported': true},
            changed: false,
          );
        } on DnrCompileException {
          return (
            result: <String, dynamic>{
              'isSupported': false,
              'reason': 'syntaxError',
            },
            changed: false,
          );
        }

      default:
        throw DnrApiException(
          'chrome.declarativeNetRequest.$method is not supported yet in Rogue '
          'Browser.',
        );
    }
  }

  List<Map<String, dynamic>> _dynamicRules(
    ExtensionRecord record,
    String profileId,
  ) {
    final rules = _stateFor(record, profileId)['dynamic'];
    return rules is List
        ? <Map<String, dynamic>>[
            for (final r in rules)
              if (r is Map) Map<String, dynamic>.from(r),
          ]
        : <Map<String, dynamic>>[];
  }

  static bool _isUnsafe(Map<String, dynamic> rule) {
    final type = (rule['action'] as Map?)?['type'];
    return type == 'redirect' || type == 'modifyHeaders';
  }

  static void _checkRuntimeCounts(
    List<Map<String, dynamic>> rules, {
    required bool session,
  }) {
    final regex = rules
        .where((r) => (r['condition'] as Map?)?['regexFilter'] != null)
        .length;
    final unsafe = rules.where(_isUnsafe).length;
    if (session) {
      if (rules.length > DnrLimits.maxSessionRules) {
        throw const DnrApiException('Session rule count exceeded.');
      }
      if (unsafe > DnrLimits.maxUnsafeSessionRules) {
        throw const DnrApiException('Session unsafe rule count exceeded.');
      }
      if (regex > DnrLimits.maxRegexRules) {
        throw const DnrApiException(
          'Session rule count for regex rules exceeded.',
        );
      }
    } else {
      if (rules.length > DnrLimits.maxDynamicRules) {
        throw const DnrApiException('Dynamic rule count exceeded.');
      }
      if (unsafe > DnrLimits.maxUnsafeDynamicRules) {
        throw const DnrApiException('Dynamic unsafe rule count exceeded.');
      }
      if (regex > DnrLimits.maxRegexRules) {
        throw const DnrApiException(
          'Dynamic rule count for regex rules exceeded.',
        );
      }
    }
  }

  /// Checks a rule given to `updateDynamicRules` or `updateSessionRules`
  /// with Chrome's errors, then compiles it the way static rules are.
  static void validateRuntimeRule(
    Map<String, dynamic> rule, {
    required bool session,
    required String extensionId,
  }) {
    final id = rule['id'];
    if (id is! int || id < 1) {
      throw DnrApiException(
        'Rule with id ${id is int ? id : 0} has an invalid value for id key. '
        'This should be greater than or equal to 1.',
      );
    }
    final priority = rule['priority'];
    if (priority != null && (priority is! int || priority < 1)) {
      throw DnrApiException(
        'Rule with id $id has an invalid value for priority key. This should '
        'be greater than or equal to 1.',
      );
    }
    final condition = rule['condition'] is Map
        ? Map<String, dynamic>.from(rule['condition'] as Map)
        : const <String, dynamic>{};
    final action = rule['action'] is Map
        ? Map<String, dynamic>.from(rule['action'] as Map)
        : const <String, dynamic>{};
    if (!session &&
        (condition.containsKey('tabIds') ||
            condition.containsKey('excludedTabIds'))) {
      throw DnrApiException(
        'Rule with id $id specifies a value for "tabIds" or "excludedTabIds" '
        'key. These are only supported for session-scoped rules.',
      );
    }
    if (condition.containsKey('urlFilter') &&
        condition.containsKey('regexFilter')) {
      throw DnrApiException(
        'Rule with id $id can only specify one of "urlFilter" or '
        '"regexFilter" keys.',
      );
    }
    final urlFilter = condition['urlFilter'];
    if (urlFilter is String) {
      if (urlFilter.isEmpty) {
        throw DnrApiException(
          'Rule with id $id cannot have an empty value for urlFilter key.',
        );
      }
      if (urlFilter.codeUnits.any((c) => c > 0x7f)) {
        throw DnrApiException(
          'Rule with id $id cannot have non-ascii characters as part of '
          '"urlFilter" key.',
        );
      }
    }
    for (final listKey in const <String>[
      'domains',
      'initiatorDomains',
      'requestDomains',
      'resourceTypes',
      'requestMethods',
      'tabIds',
    ]) {
      final value = condition[listKey];
      if (value is List && value.isEmpty) {
        throw DnrApiException(
          'Rule with id $id cannot have an empty list as the value for '
          '$listKey key.',
        );
      }
    }
    for (final (include, exclude, what) in const <(String, String, String)>[
      ('resourceTypes', 'excludedResourceTypes', 'resource'),
      ('requestMethods', 'excludedRequestMethods', 'request method'),
      ('tabIds', 'excludedTabIds', 'tab ID'),
    ]) {
      final a = condition[include];
      final b = condition[exclude];
      if (a is List && b is List && a.any(b.contains)) {
        throw DnrApiException(
          'Rule with id $id includes and excludes the same $what.',
        );
      }
    }
    if (action['type'] == 'allowAllRequests') {
      final types = condition['resourceTypes'];
      if (types is! List ||
          types.any((t) => t != 'main_frame' && t != 'sub_frame')) {
        throw DnrApiException(
          'Rule with id $id is an "allowAllRequests" rule and must specify '
          'the "resourceTypes" key. It may only include the "main_frame" and '
          '"sub_frame" resource types.',
        );
      }
    }
    if (action['type'] == 'modifyHeaders' &&
        (action['requestHeaders'] as List? ?? const <dynamic>[]).isEmpty &&
        (action['responseHeaders'] as List? ?? const <dynamic>[]).isEmpty) {
      throw DnrApiException(
        'Rule with id $id does not specify a value for '
        '"action.requestHeaders" or "action.responseHeaders" key. At least '
        'one of these keys must be specified with a non-empty list.',
      );
    }
    final redirectUrl = (action['redirect'] as Map?)?['url'];
    if (redirectUrl is String &&
        redirectUrl.trimLeft().toLowerCase().startsWith('javascript:')) {
      throw DnrApiException(
        'Rule with id $id specifies an incorrect value for the '
        '"action.redirect.url" key. Redirects to javascript urls are not '
        'supported.',
      );
    }
    try {
      DnrCompiler.compileRule(
        Map<String, dynamic>.from(rule),
        extensionId: extensionId,
      );
    } on DnrCompileException catch (e) {
      throw DnrApiException('Rule with id $id: ${e.message}.');
    } on FormatException catch (e) {
      throw DnrApiException('Rule with id $id: ${e.message}.');
    }
  }

  /// Sends [profileId]'s rules to native: each enabled extension's static
  /// rulesets (less its disabled rules), dynamic and session rules.
  Future<void> syncProfile(
    String profileId,
    Iterable<(ExtensionRecord, Mv3Manifest)> enabledExtensions,
  ) async {
    final wanted = <String, Future<String> Function()>{};
    for (final (record, manifest) in enabledExtensions) {
      for (final r in enabledRulesets(record, manifest, profileId)) {
        final disabled = _disabledIn(record, profileId, r.id);
        final tag = disabled.isEmpty
            ? ''
            : '#${_fnv(((disabled.toList()..sort()).join(',')))}';
        wanted['${record.id}|s|${r.id}|${_installTag(record)}$tag'] = () async {
          final built = await _buildStatic(record, r, disabled);
          _counts['${record.id}|${r.id}|${_installTag(record)}'] = built.count;
          return built.json;
        };
      }
      final key = '${record.id}/$profileId';
      for (final (kind, rules) in <(String, List<Map<String, dynamic>>)>[
        ('d', _dynamicRules(record, profileId)),
        ('x', _session[key] ?? const <Map<String, dynamic>>[]),
      ]) {
        if (rules.isEmpty) continue;
        final live = _liveKeys.putIfAbsent(
          '$key|$kind',
          () => '${record.id}|$kind|$profileId|$_nonce.${++_seq}',
        );
        wanted[live] = () async => compileRuntimeJson(rules, record.id);
      }
    }

    Future<void> put(Iterable<String> keys) async {
      final rulesets = <Map<String, dynamic>>[];
      for (final k in keys) {
        final build = wanted[k];
        if (build == null) continue;
        rulesets.add(<String, dynamic>{
          'key': k,
          'extensionId': k.substring(0, k.indexOf('|')),
          // As bytes: Android reads them without decoding a large string
          // on its UI thread.
          'rulesJson': utf8.encode(await build()),
        });
      }
      if (rulesets.isEmpty) return;
      await _invoke('putDnrRulesets', <String, dynamic>{'rulesets': rulesets});
      _sent.addAll(keys);
    }

    await put(wanted.keys.where((k) => !_sent.contains(k)).toList());
    final missing = await _invoke('setProfileDnrRulesets', <String, dynamic>{
      'profileId': profileId,
      'keys': wanted.keys.toList(),
    });
    if (missing is List && missing.isNotEmpty) {
      // Native lost them (it restarted): send them again.
      final again = missing.map((e) => '$e').toList();
      _sent.removeAll(again);
      await put(again);
      await _invoke('setProfileDnrRulesets', <String, dynamic>{
        'profileId': profileId,
        'keys': wanted.keys.toList(),
      });
    }
  }

  /// Dynamic or session [rules], compiled, as native's compact JSON.
  static String compileRuntimeJson(
    List<Map<String, dynamic>> rules,
    String extensionId,
  ) => jsonEncode(<Map<String, dynamic>>[
    for (final r in rules)
      // Rogue can't tell rules which tab a request is from: a session rule
      // limited to tabs never matches (excludedTabIds is ignored).
      if (((r['condition'] as Map?)?['tabIds'] as List?)?.isEmpty ?? true)
        compactNativeRule(
          DnrCompiler.compileRule(
            Map<String, dynamic>.from(r),
            extensionId: extensionId,
          ),
        ),
  ]);

  static List<String> _strings(Object? raw) =>
      raw is List ? <String>[for (final e in raw) '$e'] : const <String>[];

  static List<int> _ints(Object? raw) => raw is List
      ? <int>[
          for (final e in raw)
            if (e is num) e.toInt(),
        ]
      : const <int>[];

  static String _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }
}

/// A compiled rule as native reads it, leaving out what native fills in
/// itself: the extension (it's the ruleset's), empty lists, defaults, and
/// a urlFilter's regex (native compiles the same one).
Map<String, dynamic> compactNativeRule(CompiledDnrRule rule) {
  final full = rule.toNativeJson()..remove('extensionId');
  if (full['urlFilter'] != null) full.remove('compiledUrlRegex');
  if (full['priority'] == 1) full.remove('priority');
  if (full['isUrlFilterCaseSensitive'] == false) {
    full.remove('isUrlFilterCaseSensitive');
  }
  full.removeWhere((_, v) => v == null || (v is List && v.isEmpty));
  return full;
}

/// Reads and compiles the static ruleset at [path] (in an isolate): its
/// counts, and its rules less [disabled] as native's compact JSON.
({DnrRulesetCount count, String json}) _compileStaticFile(
  String path,
  String extensionId,
  List<int> disabled,
) {
  final file = File(path);
  if (path.isEmpty || !file.existsSync()) {
    return (count: (rules: 0, regexRules: 0), json: '[]');
  }
  List<CompiledDnrRule> rules;
  try {
    rules = DnrCompiler.compileJsonStringLenient(
      file.readAsStringSync(),
      extensionId: extensionId,
    ).rules;
  } on DnrCompileException {
    rules = const <CompiledDnrRule>[];
  }
  final off = disabled.toSet();
  return (
    count: (
      rules: rules.length,
      regexRules: rules.where((r) => r.regexFilter != null).length,
    ),
    json: jsonEncode(<Map<String, dynamic>>[
      for (final r in rules)
        if (!off.contains(r.id)) compactNativeRule(r),
    ]),
  );
}
