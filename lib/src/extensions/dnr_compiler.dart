import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

/// Exception thrown when a `declarativeNetRequest` ruleset is invalid.
class DnrCompileException implements FormatException {
  const DnrCompileException(this.message, {this.ruleId, this.source});

  @override
  final String message;
  final int? ruleId;

  @override
  final Object? source;

  @override
  int? get offset => null;

  @override
  String toString() {
    if (ruleId == null) {
      return 'DnrCompileException: $message';
    }
    return 'DnrCompileException (rule $ruleId): $message';
  }
}

enum DnrActionType {
  block('block'),
  redirect('redirect'),
  modifyHeaders('modifyHeaders'),
  allow('allow'),
  allowAllRequests('allowAllRequests'),
  upgradeScheme('upgradeScheme');

  const DnrActionType(this.wireValue);
  final String wireValue;

  static DnrActionType parse(String value) {
    for (final v in DnrActionType.values) {
      if (v.wireValue == value) return v;
    }
    throw DnrCompileException('Unsupported DNR action.type "$value"');
  }
}

enum DnrHeaderOperation {
  set('set'),
  append('append'),
  remove('remove');

  const DnrHeaderOperation(this.wireValue);
  final String wireValue;

  static DnrHeaderOperation parse(String value) {
    for (final v in DnrHeaderOperation.values) {
      if (v.wireValue == value) return v;
    }
    throw DnrCompileException('Unsupported DNR header operation "$value"');
  }
}

@immutable
class DnrModifyHeaderInfo {
  const DnrModifyHeaderInfo({
    required this.header,
    required this.operation,
    this.value,
  });

  final String header;
  final DnrHeaderOperation operation;
  final String? value;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'header': header,
      'operation': operation.wireValue,
      if (value != null) 'value': value,
    };
  }

  factory DnrModifyHeaderInfo.fromJson(Map<String, dynamic> json) {
    final header = json['header'];
    final operationRaw = json['operation'];
    final value = json['value'];
    if (header is! String || header.trim().isEmpty) {
      throw const DnrCompileException(
        'Header modification requires a header name',
      );
    }
    if (operationRaw is! String) {
      throw const DnrCompileException(
        'Header modification requires an operation',
      );
    }
    final operation = DnrHeaderOperation.parse(operationRaw);
    if (operation == DnrHeaderOperation.remove) {
      if (value != null) {
        throw const DnrCompileException(
          'DNR header operation "remove" must not specify a value',
        );
      }
    } else {
      if (value is! String) {
        throw DnrCompileException(
          'DNR header operation "${operation.wireValue}" requires a string value',
        );
      }
    }
    return DnrModifyHeaderInfo(
      header: header.trim(),
      operation: operation,
      value: value as String?,
    );
  }
}

@immutable
class DnrRequestContext {
  const DnrRequestContext({
    required this.url,
    this.resourceType = 'other',
    this.method = 'GET',
    this.initiatorUrl,
  });

  final String url;
  final String resourceType;
  final String method;
  final String? initiatorUrl;
}

enum DnrDecision { noMatch, allow, block, redirect, upgradeScheme }

@immutable
class DnrEvaluationResult {
  const DnrEvaluationResult({
    this.decision = DnrDecision.noMatch,
    this.matchedRule,
    this.redirectUrl,
    this.requestHeaderOps = const <DnrModifyHeaderInfo>[],
    this.responseHeaderOps = const <DnrModifyHeaderInfo>[],
  });

  final DnrDecision decision;
  final CompiledDnrRule? matchedRule;
  final String? redirectUrl;
  final List<DnrModifyHeaderInfo> requestHeaderOps;
  final List<DnrModifyHeaderInfo> responseHeaderOps;

  bool get isBlocked => decision == DnrDecision.block;
  bool get isRedirected =>
      decision == DnrDecision.redirect || decision == DnrDecision.upgradeScheme;
}

/// Normalized, JSON-serializable declarativeNetRequest rule aligned 1:1 with
/// Kotlin `DnrRequestInterceptor`.
@immutable
class CompiledDnrRule {
  const CompiledDnrRule({
    required this.id,
    required this.priority,
    required this.extensionId,
    required this.actionType,
    this.redirectUrl,
    this.extensionPath,
    this.regexSubstitution,
    this.requestHeaders = const <DnrModifyHeaderInfo>[],
    this.responseHeaders = const <DnrModifyHeaderInfo>[],
    this.urlFilter,
    this.regexFilter,
    this.compiledUrlRegex,
    this.isUrlFilterCaseSensitive = false,
    this.domainType,
    this.initiatorDomains = const <String>[],
    this.excludedInitiatorDomains = const <String>[],
    this.requestDomains = const <String>[],
    this.excludedRequestDomains = const <String>[],
    this.resourceTypes = const <String>[],
    this.excludedResourceTypes = const <String>[],
    this.requestMethods = const <String>[],
    this.excludedRequestMethods = const <String>[],
  });

  final int id;
  final int priority;
  final String extensionId;
  final DnrActionType actionType;
  final String? redirectUrl;
  final String? extensionPath;
  final String? regexSubstitution;
  final List<DnrModifyHeaderInfo> requestHeaders;
  final List<DnrModifyHeaderInfo> responseHeaders;
  final String? urlFilter;
  final String? regexFilter;
  final String? compiledUrlRegex;
  final bool isUrlFilterCaseSensitive;
  final String? domainType; // 'firstParty' | 'thirdParty' | null
  final List<String> initiatorDomains;
  final List<String> excludedInitiatorDomains;
  final List<String> requestDomains;
  final List<String> excludedRequestDomains;
  final List<String> resourceTypes;
  final List<String> excludedResourceTypes;
  final List<String> requestMethods;
  final List<String> excludedRequestMethods;

  RegExp? _cachedPattern() {
    final source = regexFilter ?? compiledUrlRegex;
    if (source == null) return null;
    return RegExp(source, caseSensitive: isUrlFilterCaseSensitive);
  }

  /// Evaluates whether this rule's condition matches [request].
  bool matchesRequest(DnrRequestContext request) {
    final type = request.resourceType.toLowerCase();
    if (excludedResourceTypes.contains(type)) {
      return false;
    }
    if (resourceTypes.isNotEmpty && !resourceTypes.contains(type)) {
      return false;
    }

    final method = request.method.toLowerCase();
    if (excludedRequestMethods.contains(method)) {
      return false;
    }
    if (requestMethods.isNotEmpty && !requestMethods.contains(method)) {
      return false;
    }

    final requestUri = Uri.tryParse(request.url);
    final rawRequestHost = requestUri?.host;
    final requestHost = (rawRequestHost == null || rawRequestHost.isEmpty)
        ? null
        : _normalizeHost(rawRequestHost);
    final initiatorUri = Uri.tryParse(request.initiatorUrl ?? '');
    final rawInitiatorHost = initiatorUri?.host;
    final initiatorHost = (rawInitiatorHost == null || rawInitiatorHost.isEmpty)
        ? null
        : _normalizeHost(rawInitiatorHost);

    if (domainType != null) {
      if (requestHost == null || requestHost.isEmpty) {
        return false;
      }
      final isFirstParty =
          initiatorHost == null ||
          initiatorHost.isEmpty ||
          _sameSiteOrSubdomain(requestHost, initiatorHost);
      if (domainType == 'firstParty' && !isFirstParty) {
        return false;
      }
      if (domainType == 'thirdParty' && isFirstParty) {
        return false;
      }
    }

    if (excludedInitiatorDomains.isNotEmpty &&
        initiatorHost != null &&
        initiatorHost.isNotEmpty &&
        _matchesAnyDomain(initiatorHost, excludedInitiatorDomains)) {
      return false;
    }
    if (initiatorDomains.isNotEmpty) {
      if (initiatorHost == null ||
          initiatorHost.isEmpty ||
          !_matchesAnyDomain(initiatorHost, initiatorDomains)) {
        return false;
      }
    }

    if (excludedRequestDomains.isNotEmpty &&
        requestHost != null &&
        requestHost.isNotEmpty &&
        _matchesAnyDomain(requestHost, excludedRequestDomains)) {
      return false;
    }
    if (requestDomains.isNotEmpty) {
      if (requestHost == null ||
          requestHost.isEmpty ||
          !_matchesAnyDomain(requestHost, requestDomains)) {
        return false;
      }
    }

    final pattern = _cachedPattern();
    if (pattern != null && !pattern.hasMatch(request.url)) {
      return false;
    }

    return true;
  }

  /// Resolves the target URL for `redirect` or `upgradeScheme` rules.
  String? resolveRedirectUrl(String requestUrl) {
    if (actionType == DnrActionType.upgradeScheme) {
      if (requestUrl.startsWith('http://')) {
        return 'https://${requestUrl.substring('http://'.length)}';
      }
      if (requestUrl.startsWith('ws://')) {
        return 'wss://${requestUrl.substring('ws://'.length)}';
      }
      return null;
    }
    if (actionType != DnrActionType.redirect) {
      return null;
    }
    if (redirectUrl != null && redirectUrl!.isNotEmpty) {
      return redirectUrl;
    }
    if (extensionPath != null && extensionPath!.isNotEmpty) {
      final clean = extensionPath!.startsWith('/')
          ? extensionPath!.substring(1)
          : extensionPath!;
      return 'chrome-extension://$extensionId/$clean';
    }
    if (regexSubstitution != null) {
      final pattern = _cachedPattern();
      final match = pattern?.firstMatch(requestUrl);
      if (match != null) {
        return _applyRegexSubstitution(regexSubstitution!, match);
      }
    }
    return null;
  }

  /// Serializes into the shared Dart <-> Kotlin DNR rule map schema.
  Map<String, dynamic> toNativeJson() {
    return <String, dynamic>{
      'id': id,
      'priority': priority,
      'extensionId': extensionId,
      'actionType': actionType.wireValue,
      'redirectUrl': redirectUrl,
      'extensionPath': extensionPath,
      'regexSubstitution': regexSubstitution,
      'requestHeaders': requestHeaders.map((h) => h.toJson()).toList(),
      'responseHeaders': responseHeaders.map((h) => h.toJson()).toList(),
      'urlFilter': urlFilter,
      'regexFilter': regexFilter,
      'compiledUrlRegex': compiledUrlRegex,
      'isUrlFilterCaseSensitive': isUrlFilterCaseSensitive,
      'domainType': domainType,
      'initiatorDomains': initiatorDomains,
      'excludedInitiatorDomains': excludedInitiatorDomains,
      'requestDomains': requestDomains,
      'excludedRequestDomains': excludedRequestDomains,
      'resourceTypes': resourceTypes,
      'excludedResourceTypes': excludedResourceTypes,
      'requestMethods': requestMethods,
      'excludedRequestMethods': excludedRequestMethods,
    };
  }

  factory CompiledDnrRule.fromNativeJson(Map<String, dynamic> json) {
    final reqHeadersRaw = json['requestHeaders'] as List<dynamic>? ?? const [];
    final respHeadersRaw =
        json['responseHeaders'] as List<dynamic>? ?? const [];
    return CompiledDnrRule(
      id: (json['id'] as num).toInt(),
      priority: (json['priority'] as num?)?.toInt() ?? 1,
      extensionId: json['extensionId'] as String,
      actionType: DnrActionType.parse(json['actionType'] as String),
      redirectUrl: json['redirectUrl'] as String?,
      extensionPath: json['extensionPath'] as String?,
      regexSubstitution: json['regexSubstitution'] as String?,
      requestHeaders: reqHeadersRaw
          .whereType<Map>()
          .map(
            (m) => DnrModifyHeaderInfo.fromJson(Map<String, dynamic>.from(m)),
          )
          .toList(),
      responseHeaders: respHeadersRaw
          .whereType<Map>()
          .map(
            (m) => DnrModifyHeaderInfo.fromJson(Map<String, dynamic>.from(m)),
          )
          .toList(),
      urlFilter: json['urlFilter'] as String?,
      regexFilter: json['regexFilter'] as String?,
      compiledUrlRegex: json['compiledUrlRegex'] as String?,
      isUrlFilterCaseSensitive:
          json['isUrlFilterCaseSensitive'] as bool? ?? false,
      domainType: json['domainType'] as String?,
      initiatorDomains: _toNormalizedDomainList(json['initiatorDomains']),
      excludedInitiatorDomains: _toNormalizedDomainList(
        json['excludedInitiatorDomains'],
      ),
      requestDomains: _toNormalizedDomainList(json['requestDomains']),
      excludedRequestDomains: _toNormalizedDomainList(
        json['excludedRequestDomains'],
      ),
      resourceTypes: _toLowerStringList(json['resourceTypes']),
      excludedResourceTypes: _toLowerStringList(json['excludedResourceTypes']),
      requestMethods: _toLowerStringList(json['requestMethods']),
      excludedRequestMethods: _toLowerStringList(
        json['excludedRequestMethods'],
      ),
    );
  }
}

/// Compiler for Chrome MV3 `declarativeNetRequest` rulesets.
class DnrCompiler {
  DnrCompiler._();

  /// Compiles a DNR ruleset JSON string.
  static List<CompiledDnrRule> compileJsonString(
    String rulesJson, {
    required String extensionId,
  }) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rulesJson);
    } on FormatException catch (e) {
      throw DnrCompileException(
        'Invalid DNR ruleset JSON: ${e.message}',
        source: e,
      );
    }

    if (decoded is! List) {
      throw const DnrCompileException('DNR ruleset root must be a JSON array');
    }
    return compileRules(decoded, extensionId: extensionId);
  }

  /// Compiles a static ruleset the way Chrome loads one: malformed JSON or a
  /// non-array root is fatal ([DnrCompileException]), but individual invalid
  /// rules (bad shape, unknown action, duplicate id) are skipped and reported
  /// in `skipped` instead of rejecting the whole ruleset.
  static ({List<CompiledDnrRule> rules, List<DnrCompileException> skipped})
  compileJsonStringLenient(String rulesJson, {required String extensionId}) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rulesJson);
    } on FormatException catch (e) {
      throw DnrCompileException(
        'Invalid DNR ruleset JSON: ${e.message}',
        source: e,
      );
    }
    if (decoded is! List) {
      throw const DnrCompileException('DNR ruleset root must be a JSON array');
    }

    final seenIds = <int>{};
    final compiled = <CompiledDnrRule>[];
    final skipped = <DnrCompileException>[];
    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      if (item is! Map) {
        skipped.add(
          DnrCompileException('DNR rule at index $i must be an object'),
        );
        continue;
      }
      try {
        final rule = compileRule(
          Map<String, dynamic>.from(item),
          extensionId: extensionId,
        );
        if (!seenIds.add(rule.id)) {
          skipped.add(
            DnrCompileException(
              'Duplicate DNR rule id ${rule.id}',
              ruleId: rule.id,
            ),
          );
          continue;
        }
        compiled.add(rule);
      } on DnrCompileException catch (e) {
        skipped.add(e);
      } on FormatException catch (e) {
        skipped.add(DnrCompileException(e.message, source: e));
      } on TypeError catch (e) {
        skipped.add(DnrCompileException('DNR rule at index $i: $e', source: e));
      }
    }
    return (
      rules: List<CompiledDnrRule>.unmodifiable(compiled),
      skipped: List<DnrCompileException>.unmodifiable(skipped),
    );
  }

  /// Compiles a decoded list of raw DNR rule JSON objects.
  static List<CompiledDnrRule> compileRules(
    List<dynamic> rawRules, {
    required String extensionId,
  }) {
    final seenIds = <int>{};
    final compiled = <CompiledDnrRule>[];

    for (var i = 0; i < rawRules.length; i++) {
      final item = rawRules[i];
      if (item is! Map) {
        throw DnrCompileException('DNR rule at index $i must be an object');
      }
      final rule = compileRule(
        Map<String, dynamic>.from(item),
        extensionId: extensionId,
      );
      if (!seenIds.add(rule.id)) {
        throw DnrCompileException(
          'Duplicate DNR rule id ${rule.id}',
          ruleId: rule.id,
        );
      }
      compiled.add(rule);
    }

    return List<CompiledDnrRule>.unmodifiable(compiled);
  }

  /// Compiles and validates a single MV3 DNR rule.
  static CompiledDnrRule compileRule(
    Map<String, dynamic> rawRule, {
    required String extensionId,
  }) {
    final idRaw = rawRule['id'];
    if (idRaw is! int || idRaw < 1) {
      throw DnrCompileException(
        'DNR rule requires integer id >= 1, got $idRaw',
        ruleId: idRaw is int ? idRaw : null,
      );
    }
    final ruleId = idRaw;

    final priorityRaw = rawRule['priority'] ?? 1;
    if (priorityRaw is! int || priorityRaw < 1) {
      throw DnrCompileException(
        'DNR rule priority must be integer >= 1, got $priorityRaw',
        ruleId: ruleId,
      );
    }

    final actionRaw = rawRule['action'];
    if (actionRaw is! Map) {
      throw DnrCompileException(
        'DNR rule missing "action" object',
        ruleId: ruleId,
      );
    }
    final actionMap = Map<String, dynamic>.from(actionRaw);
    final actionTypeRaw = actionMap['type'];
    if (actionTypeRaw is! String) {
      throw DnrCompileException('DNR action missing "type"', ruleId: ruleId);
    }
    final actionType = DnrActionType.parse(actionTypeRaw);

    String? redirectUrl;
    String? extensionPath;
    String? regexSubstitution;
    var requestHeaders = const <DnrModifyHeaderInfo>[];
    var responseHeaders = const <DnrModifyHeaderInfo>[];

    if (actionType == DnrActionType.redirect) {
      final redirectRaw = actionMap['redirect'];
      if (redirectRaw is! Map) {
        throw DnrCompileException(
          'DNR redirect action requires a "redirect" object',
          ruleId: ruleId,
        );
      }
      final redirectMap = Map<String, dynamic>.from(redirectRaw);
      final url = redirectMap['url'] as String?;
      final extPath = redirectMap['extensionPath'] as String?;
      final regexSub = redirectMap['regexSubstitution'] as String?;

      if ((url == null || url.isEmpty) &&
          (extPath == null || extPath.isEmpty) &&
          (regexSub == null || regexSub.isEmpty)) {
        throw DnrCompileException(
          'DNR redirect must specify "url", "extensionPath", or "regexSubstitution"',
          ruleId: ruleId,
        );
      }

      if (extPath != null && extPath.isNotEmpty) {
        final normalized = extPath.startsWith('/') ? extPath : '/$extPath';
        extensionPath = normalized;
        redirectUrl = 'chrome-extension://$extensionId$normalized';
      } else {
        redirectUrl = url;
      }
      regexSubstitution = regexSub;
    } else if (actionType == DnrActionType.modifyHeaders) {
      requestHeaders = _parseHeaderModifications(
        actionMap['requestHeaders'],
        ruleId: ruleId,
      );
      responseHeaders = _parseHeaderModifications(
        actionMap['responseHeaders'],
        ruleId: ruleId,
      );
      if (requestHeaders.isEmpty && responseHeaders.isEmpty) {
        throw DnrCompileException(
          'DNR modifyHeaders requires non-empty requestHeaders or responseHeaders',
          ruleId: ruleId,
        );
      }
    }

    final conditionRaw = rawRule['condition'];
    if (conditionRaw is! Map) {
      throw DnrCompileException(
        'DNR rule missing "condition" object',
        ruleId: ruleId,
      );
    }
    final condition = Map<String, dynamic>.from(conditionRaw);

    final urlFilter = condition['urlFilter'] as String?;
    final regexFilter = condition['regexFilter'] as String?;
    if (urlFilter != null && regexFilter != null) {
      throw DnrCompileException(
        'DNR condition cannot specify both "urlFilter" and "regexFilter"',
        ruleId: ruleId,
      );
    }

    final caseSensitive =
        condition['isUrlFilterCaseSensitive'] as bool? ?? false;

    String? compiledUrlRegex;
    if (regexFilter != null) {
      _validatePortableRegexFilter(regexFilter, ruleId: ruleId);
      try {
        RegExp(regexFilter, caseSensitive: caseSensitive);
      } on FormatException catch (e) {
        throw DnrCompileException(
          'Invalid DNR regexFilter "$regexFilter": ${e.message}',
          ruleId: ruleId,
          source: e,
        );
      }
      compiledUrlRegex = regexFilter;
    } else if (urlFilter != null) {
      compiledUrlRegex = compileUrlFilterToRegex(urlFilter);
      try {
        RegExp(compiledUrlRegex, caseSensitive: caseSensitive);
      } on FormatException catch (e) {
        throw DnrCompileException(
          'Failed to compile urlFilter "$urlFilter": ${e.message}',
          ruleId: ruleId,
          source: e,
        );
      }
    }

    final domainType = condition['domainType'] as String?;
    if (domainType != null &&
        domainType != 'firstParty' &&
        domainType != 'thirdParty') {
      throw DnrCompileException(
        'Invalid DNR domainType "$domainType"',
        ruleId: ruleId,
      );
    }

    final initiatorDomains = _toNormalizedDomainList(
      condition['initiatorDomains'] ?? condition['domains'],
    );
    final excludedInitiatorDomains = _toNormalizedDomainList(
      condition['excludedInitiatorDomains'] ?? condition['excludedDomains'],
    );

    return CompiledDnrRule(
      id: ruleId,
      priority: priorityRaw,
      extensionId: extensionId,
      actionType: actionType,
      redirectUrl: redirectUrl,
      extensionPath: extensionPath,
      regexSubstitution: regexSubstitution,
      requestHeaders: requestHeaders,
      responseHeaders: responseHeaders,
      urlFilter: urlFilter,
      regexFilter: regexFilter,
      compiledUrlRegex: compiledUrlRegex,
      isUrlFilterCaseSensitive: caseSensitive,
      domainType: domainType,
      initiatorDomains: initiatorDomains,
      excludedInitiatorDomains: excludedInitiatorDomains,
      requestDomains: _toNormalizedDomainList(condition['requestDomains']),
      excludedRequestDomains: _toNormalizedDomainList(
        condition['excludedRequestDomains'],
      ),
      resourceTypes: _toLowerStringList(condition['resourceTypes']),
      excludedResourceTypes: _toLowerStringList(
        condition['excludedResourceTypes'],
      ),
      requestMethods: _toLowerStringList(condition['requestMethods']),
      excludedRequestMethods: _toLowerStringList(
        condition['excludedRequestMethods'],
      ),
    );
  }

  /// Translates Chrome DNR `urlFilter` DSL (`||`, `|`, `*`, `^`) into a
  /// portable regex pattern compatible with both Dart `RegExp` and Java `Pattern`.
  static String compileUrlFilterToRegex(String urlFilter) {
    if (urlFilter.isEmpty) {
      return '.*';
    }

    var start = 0;
    var end = urlFilter.length;
    final out = StringBuffer();

    if (urlFilter.startsWith('||')) {
      out.write(r'^[a-zA-Z][a-zA-Z0-9+.-]*://(?:[^/?#@]*@)?(?:[^/?#]*\.)?');
      start = 2;
    } else if (urlFilter.startsWith('|')) {
      out.write('^');
      start = 1;
    }

    var anchorEnd = false;
    if (end > start && urlFilter[end - 1] == '|') {
      anchorEnd = true;
      end -= 1;
    }

    for (var i = start; i < end; i++) {
      final ch = urlFilter[i];
      if (ch == '*') {
        out.write('.*');
      } else if (ch == '^') {
        out.write(r'(?:[^a-zA-Z0-9_.\-%]|$)');
      } else {
        out.write(RegExp.escape(ch));
      }
    }

    if (anchorEnd) {
      out.write(r'$');
    }

    return out.toString();
  }

  static List<Map<String, dynamic>> toNativeRulesPayload(
    List<CompiledDnrRule> rules,
  ) {
    return rules.map((r) => r.toNativeJson()).toList(growable: false);
  }

  static List<DnrModifyHeaderInfo> _parseHeaderModifications(
    dynamic raw, {
    required int ruleId,
  }) {
    if (raw == null) return const <DnrModifyHeaderInfo>[];
    if (raw is! List) {
      throw DnrCompileException(
        'Header modifications must be an array',
        ruleId: ruleId,
      );
    }
    final list = <DnrModifyHeaderInfo>[];
    for (final entry in raw) {
      if (entry is! Map) {
        throw DnrCompileException(
          'Header modification entry must be an object',
          ruleId: ruleId,
        );
      }
      try {
        list.add(
          DnrModifyHeaderInfo.fromJson(Map<String, dynamic>.from(entry)),
        );
      } on DnrCompileException catch (e) {
        throw DnrCompileException(e.message, ruleId: ruleId, source: e);
      }
    }
    return List<DnrModifyHeaderInfo>.unmodifiable(list);
  }

  /// Validates that [pattern] avoids ECMA-only constructs rejected by
  /// RE2 / `java.util.regex.Pattern`:
  /// - unescaped `{` outside `[...]` that does not form a valid `{n}`,
  ///   `{n,}`, or `{n,m}` quantifier with `m >= n` and bounds <= 2147483647
  /// - unescaped `[` inside `[...]` character classes
  /// - named groups with non-alphanumeric names (Java requires `[a-zA-Z][a-zA-Z0-9]*`)
  /// - `\u{...}` code-point escapes
  static void _validatePortableRegexFilter(
    String pattern, {
    required int ruleId,
  }) {
    const maxJavaQuantifier = 2147483647;
    final quantifierRegex = RegExp(r'^\{(\d+)(?:,(\d*))?\}');
    final namedGroupRegex = RegExp(r'^\(\?<[a-zA-Z][a-zA-Z0-9]*>');
    var escaped = false;
    var inCharClass = false;
    var charClassContentStart = -1;

    for (var i = 0; i < pattern.length; i++) {
      final ch = pattern[i];
      if (escaped) {
        if (ch == 'u' && i + 1 < pattern.length && pattern[i + 1] == '{') {
          throw DnrCompileException(
            'Invalid DNR regexFilter "$pattern": \\u{...} code-point escapes are not portable',
            ruleId: ruleId,
          );
        }
        escaped = false;
        continue;
      }
      if (ch == r'\') {
        escaped = true;
        continue;
      }
      if (inCharClass) {
        if (ch == '^' && i == charClassContentStart) {
          charClassContentStart = i + 1;
        } else if (ch == '[') {
          throw DnrCompileException(
            'Invalid DNR regexFilter "$pattern": unescaped "[" inside character class is not portable',
            ruleId: ruleId,
          );
        } else if (ch == ']' && i > charClassContentStart) {
          inCharClass = false;
        }
        continue;
      }
      if (ch == '[') {
        inCharClass = true;
        charClassContentStart = i + 1;
        continue;
      }
      if (ch == '(' && pattern.startsWith('(?<', i)) {
        final afterIdx = i + 3;
        final isLookbehind =
            afterIdx < pattern.length &&
            (pattern[afterIdx] == '=' || pattern[afterIdx] == '!');
        if (!isLookbehind) {
          final namedGroupMatch = namedGroupRegex.firstMatch(
            pattern.substring(i),
          );
          if (namedGroupMatch == null) {
            throw DnrCompileException(
              'Invalid DNR regexFilter "$pattern": named group must use [a-zA-Z][a-zA-Z0-9]*',
              ruleId: ruleId,
            );
          }
        }
      }
      if (ch == '{') {
        final match = quantifierRegex.firstMatch(pattern.substring(i));
        if (match == null) {
          throw DnrCompileException(
            'Invalid DNR regexFilter "$pattern": unescaped "{" must form a valid '
            '{n}, {n,}, or {n,m} quantifier',
            ruleId: ruleId,
          );
        }
        final min = int.tryParse(match.group(1)!);
        final maxRaw = match.group(2);
        if (min == null || min > maxJavaQuantifier) {
          throw DnrCompileException(
            'Invalid DNR regexFilter "$pattern": invalid quantifier bounds',
            ruleId: ruleId,
          );
        }
        if (maxRaw != null && maxRaw.isNotEmpty) {
          final max = int.tryParse(maxRaw);
          if (max == null || max > maxJavaQuantifier || max < min) {
            throw DnrCompileException(
              'Invalid DNR regexFilter "$pattern": invalid quantifier bounds',
              ruleId: ruleId,
            );
          }
        }
        i += match.group(0)!.length - 1;
      }
    }
  }
}

/// Pure-Dart DNR evaluator mirroring Kotlin `DnrRequestInterceptor`.
class DnrEvaluator {
  DnrEvaluator._();

  static int _actionPrecedenceWeight(DnrActionType action) {
    switch (action) {
      case DnrActionType.allowAllRequests:
        return 5;
      case DnrActionType.allow:
        return 4;
      case DnrActionType.block:
        return 3;
      case DnrActionType.upgradeScheme:
        return 2;
      case DnrActionType.redirect:
        return 1;
      case DnrActionType.modifyHeaders:
        return 0;
    }
  }

  /// Evaluates [rules] against [request] using Chrome MV3 priority and action
  /// precedence (`allow` > `block` > `upgradeScheme` > `redirect`).
  static DnrEvaluationResult evaluate(
    List<CompiledDnrRule> rules,
    DnrRequestContext request,
  ) {
    final matching = rules.where((r) => r.matchesRequest(request)).toList();
    if (matching.isEmpty) {
      return const DnrEvaluationResult();
    }

    final primaryCandidates =
        matching
            .where((r) => r.actionType != DnrActionType.modifyHeaders)
            .toList()
          ..sort((a, b) {
            final byPriority = b.priority.compareTo(a.priority);
            if (byPriority != 0) return byPriority;
            final byAction = _actionPrecedenceWeight(b.actionType)
                .compareTo(_actionPrecedenceWeight(a.actionType));
            if (byAction != 0) return byAction;
            return a.id.compareTo(b.id);
          });

    DnrDecision decision = DnrDecision.noMatch;
    CompiledDnrRule? winningRule;
    String? redirectUrl;
    int? allowPriorityThreshold;

    for (final candidate in primaryCandidates) {
      if (candidate.actionType == DnrActionType.allow ||
          candidate.actionType == DnrActionType.allowAllRequests) {
        decision = DnrDecision.allow;
        winningRule = candidate;
        allowPriorityThreshold = candidate.priority;
        break;
      }
      if (candidate.actionType == DnrActionType.block) {
        decision = DnrDecision.block;
        winningRule = candidate;
        break;
      }
      if (candidate.actionType == DnrActionType.upgradeScheme) {
        final upgraded = candidate.resolveRedirectUrl(request.url);
        if (upgraded != null) {
          decision = DnrDecision.upgradeScheme;
          winningRule = candidate;
          redirectUrl = upgraded;
          break;
        }
        continue;
      }
      if (candidate.actionType == DnrActionType.redirect) {
        final resolved = candidate.resolveRedirectUrl(request.url);
        if (resolved != null) {
          decision = DnrDecision.redirect;
          winningRule = candidate;
          redirectUrl = resolved;
          break;
        }
      }
    }

    // Sort modifyHeaders ascending by (priority ASC, id DESC) so sequential
    // application in applyHeaderModifications applies lower-priority rules
    // first and lets higher-priority rules (and smaller rule IDs on tie) win
    // for `set`/`remove`, while `append` values accumulate in ascending
    // priority order (lowest-priority first, highest-priority last).
    final headerRules =
        matching
            .where(
              (r) =>
                  r.actionType == DnrActionType.modifyHeaders &&
                  (allowPriorityThreshold == null ||
                      r.priority > allowPriorityThreshold),
            )
            .toList()
          ..sort((a, b) {
            final byPriority = a.priority.compareTo(b.priority);
            if (byPriority != 0) return byPriority;
            return b.id.compareTo(a.id);
          });

    final reqOps = <DnrModifyHeaderInfo>[];
    final respOps = <DnrModifyHeaderInfo>[];
    for (final hr in headerRules) {
      reqOps.addAll(hr.requestHeaders);
      respOps.addAll(hr.responseHeaders);
    }

    return DnrEvaluationResult(
      decision: decision,
      matchedRule: winningRule,
      redirectUrl: redirectUrl,
      requestHeaderOps: List<DnrModifyHeaderInfo>.unmodifiable(reqOps),
      responseHeaderOps: List<DnrModifyHeaderInfo>.unmodifiable(respOps),
    );
  }

  /// Applies [operations] (`set`, `append`, `remove`) case-insensitively and
  /// sequentially to [originalHeaders], returning a new map.
  ///
  /// When paired with [evaluate], [operations] are ordered lowest-priority
  /// first and highest-priority last (`(priority ASC, id DESC)`), so
  /// higher-priority `set`/`remove` rules override lower-priority rules and
  /// `append` values accumulate in ascending priority order.
  static Map<String, String> applyHeaderModifications(
    Map<String, String> originalHeaders,
    List<DnrModifyHeaderInfo> operations,
  ) {
    final result = Map<String, String>.from(originalHeaders);
    for (final op in operations) {
      final targetLower = op.header.toLowerCase();
      String? existingKey;
      for (final key in result.keys) {
        if (key.toLowerCase() == targetLower) {
          existingKey = key;
          break;
        }
      }

      switch (op.operation) {
        case DnrHeaderOperation.set:
          if (existingKey != null && existingKey != op.header) {
            result.remove(existingKey);
          }
          result[op.header] = op.value ?? '';
          break;
        case DnrHeaderOperation.append:
          if (existingKey != null) {
            final prev = result[existingKey] ?? '';
            result[existingKey] = prev.isEmpty
                ? (op.value ?? '')
                : '$prev, ${op.value ?? ''}';
          } else {
            result[op.header] = op.value ?? '';
          }
          break;
        case DnrHeaderOperation.remove:
          if (existingKey != null) {
            result.remove(existingKey);
          }
          break;
      }
    }
    return result;
  }
}

String _normalizeHost(String host) {
  final lower = host.trim().toLowerCase();
  if (lower.startsWith('[') && lower.endsWith(']') && lower.length > 2) {
    return lower.substring(1, lower.length - 1);
  }
  return lower;
}

List<String> _toLowerStringList(dynamic raw) {
  if (raw is! List) return const <String>[];
  return List<String>.unmodifiable(
    raw
        .map((e) => e.toString().trim().toLowerCase())
        .where((e) => e.isNotEmpty),
  );
}

List<String> _toNormalizedDomainList(dynamic raw) {
  if (raw is! List) return const <String>[];
  return List<String>.unmodifiable(
    raw.map((e) => _normalizeHost(e.toString())).where((e) => e.isNotEmpty),
  );
}

bool _matchesAnyDomain(String host, List<String> domains) {
  final normalizedHost = _normalizeHost(host);
  for (final raw in domains) {
    final d = _normalizeHost(raw);
    if (d.isEmpty) continue;
    if (normalizedHost == d || normalizedHost.endsWith('.$d')) {
      return true;
    }
  }
  return false;
}

bool _sameSiteOrSubdomain(String a, String b) {
  if (a == b) return true;
  return a.endsWith('.$b') || b.endsWith('.$a');
}

String _applyRegexSubstitution(String template, RegExpMatch match) {
  final buffer = StringBuffer();
  for (var i = 0; i < template.length; i++) {
    final ch = template[i];
    if (ch == '\\' && i + 1 < template.length) {
      final next = template[i + 1];
      if (next == '\\') {
        buffer.write('\\');
        i += 1;
        continue;
      }
      final groupIndex = int.tryParse(next);
      if (groupIndex != null) {
        if (groupIndex <= match.groupCount) {
          buffer.write(match.group(groupIndex) ?? '');
        }
        i += 1;
        continue;
      }
    }
    buffer.write(ch);
  }
  return buffer.toString();
}
