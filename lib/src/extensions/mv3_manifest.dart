import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import '../contracts/models.dart';

/// Exception thrown when an MV3 `manifest.json` or match pattern is invalid.
class Mv3ManifestException implements FormatException {
  const Mv3ManifestException(this.message, {this.source});

  @override
  final String message;

  @override
  final Object? source;

  @override
  int? get offset => null;

  @override
  String toString() => 'Mv3ManifestException: $message';
}

/// Chromium extension URL match pattern (`<all_urls>` or `<scheme>://<host><path>`).
@immutable
class MatchPattern {
  const MatchPattern._({
    required this.raw,
    required this.isAllUrls,
    this.scheme,
    this.host,
    this.port,
    this.pathPattern,
    this._pathRegex,
  });

  static const Set<String> _supportedExplicitSchemes = <String>{
    'http',
    'https',
    'file',
    'ftp',
  };

  static const Set<String> _allUrlsSchemes = <String>{
    'http',
    'https',
    'file',
    'ftp',
  };

  final String raw;
  final bool isAllUrls;
  final String? scheme;
  final String? host;

  /// The port the pattern requires, or null for any port (`host` or
  /// `host:*`), as in Chrome.
  final int? port;
  final String? pathPattern;
  final RegExp? _pathRegex;

  /// Returns `true` if [pattern] is a syntactically valid Chromium match pattern.
  static bool isValid(String pattern) {
    try {
      parse(pattern);
      return true;
    } on Mv3ManifestException {
      return false;
    }
  }

  /// Parses and validates a Chromium extension match pattern.
  static MatchPattern parse(String pattern) {
    if (pattern.isEmpty) {
      throw Mv3ManifestException(
        'Match pattern cannot be empty',
        source: pattern,
      );
    }

    if (pattern == '<all_urls>') {
      return const MatchPattern._(
        raw: '<all_urls>',
        isAllUrls: true,
      );
    }

    final schemeSep = pattern.indexOf('://');
    if (schemeSep <= 0) {
      throw Mv3ManifestException(
        'Match pattern missing scheme separator "://": "$pattern"',
        source: pattern,
      );
    }

    final scheme = pattern.substring(0, schemeSep).toLowerCase();
    if (scheme != '*' && !_supportedExplicitSchemes.contains(scheme)) {
      throw Mv3ManifestException(
        'Unsupported match pattern scheme "$scheme" in "$pattern"',
        source: pattern,
      );
    }

    final remainder = pattern.substring(schemeSep + 3);
    final pathStart = remainder.indexOf('/');
    if (pathStart < 0) {
      throw Mv3ManifestException(
        'Match pattern missing "/" path component: "$pattern"',
        source: pattern,
      );
    }

    final hostPort = remainder.substring(0, pathStart).toLowerCase();
    final pathPattern = remainder.substring(pathStart);
    var host = hostPort;
    int? port;

    if (scheme == 'file') {
      if (host.isNotEmpty) {
        throw Mv3ManifestException(
          'file:// match pattern must have an empty host: "$pattern"',
          source: pattern,
        );
      }
    } else {
      (host, port) = _splitPort(hostPort, pattern);
      _validateHost(host, pattern);
    }

    if (!pathPattern.startsWith('/')) {
      throw Mv3ManifestException(
        'Match pattern path must start with "/": "$pattern"',
        source: pattern,
      );
    }

    final pathRegex = _compilePathGlob(pathPattern);

    return MatchPattern._(
      raw: pattern,
      isAllUrls: false,
      scheme: scheme,
      host: host,
      port: port,
      pathPattern: pathPattern,
      pathRegex: pathRegex,
    );
  }

  /// Splits `host[:port]` as Chrome does: the port is digits (0-65535) or
  /// `*`; IPv6 hosts are bracketed.
  static (String, int?) _splitPort(String hostPort, String fullPattern) {
    final colon = hostPort.lastIndexOf(':');
    final close = hostPort.lastIndexOf(']');
    if (colon < 0 || colon < close) return (hostPort, null);
    final host = hostPort.substring(0, colon);
    final portSpec = hostPort.substring(colon + 1);
    if (portSpec == '*') return (host, null);
    final port = RegExp(r'^\d{1,5}$').hasMatch(portSpec)
        ? int.parse(portSpec)
        : null;
    if (port == null || port > 65535) {
      throw Mv3ManifestException(
        'Invalid port in match pattern: "$fullPattern"',
        source: fullPattern,
      );
    }
    return (host, port);
  }

  static const Map<String, int> _defaultPorts = <String, int>{
    'http': 80,
    'https': 443,
    'ftp': 21,
  };

  static void _validateHost(String host, String fullPattern) {
    if (host.isEmpty) {
      throw Mv3ManifestException(
        'Match pattern host cannot be empty: "$fullPattern"',
        source: fullPattern,
      );
    }

    // Any port has been split off already.
    final isBracketedIpv6 =
        host.startsWith('[') && host.endsWith(']') && host.length > 2;
    if (host == '[]' || (host.contains(':') && !isBracketedIpv6)) {
      throw Mv3ManifestException(
        'Malformed host in match pattern: "$fullPattern"',
        source: fullPattern,
      );
    }

    if (host == '*') {
      return;
    }

    if (host.startsWith('*.')) {
      final base = host.substring(2);
      if (base.isEmpty ||
          base.contains('*') ||
          base.startsWith('.') ||
          base.endsWith('.')) {
        throw Mv3ManifestException(
          'Invalid wildcard domain in match pattern: "$fullPattern"',
          source: fullPattern,
        );
      }
      return;
    }

    if (host.contains('*')) {
      throw Mv3ManifestException(
        'Wildcard "*" may only appear as "*" or "*." prefix in host: "$fullPattern"',
        source: fullPattern,
      );
    }

    if (host.startsWith('.') || host.endsWith('.')) {
      throw Mv3ManifestException(
        'Invalid leading/trailing dot in match pattern host: "$fullPattern"',
        source: fullPattern,
      );
    }
  }

  static RegExp _compilePathGlob(String pathGlob) {
    final buf = StringBuffer('^');
    for (var i = 0; i < pathGlob.length; i++) {
      final ch = pathGlob[i];
      if (ch == '*') {
        buf.write('.*');
      } else {
        buf.write(RegExp.escape(ch));
      }
    }
    buf.write(r'$');
    return RegExp(buf.toString());
  }

  /// Returns whether [url] matches this pattern.
  bool matches(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return false;
    }
    return matchesUri(uri);
  }

  /// Returns whether parsed [uri] matches this pattern.
  bool matchesUri(Uri uri) {
    final uriScheme = uri.scheme.toLowerCase();
    if (!_allUrlsSchemes.contains(uriScheme)) {
      return false;
    }

    if (isAllUrls) {
      return true;
    }

    if (scheme == '*') {
      if (uriScheme != 'http' && uriScheme != 'https') {
        return false;
      }
    } else if (scheme != uriScheme) {
      return false;
    }

    final uriHost = _normalizeHost(uri.host);
    if (scheme != 'file') {
      if (uriHost.isEmpty) {
        return false;
      }
      final patternHost = _normalizeHost(host!);
      if (patternHost != '*') {
        if (patternHost.startsWith('*.')) {
          final base = patternHost.substring(2);
          if (uriHost != base && !uriHost.endsWith('.$base')) {
            return false;
          }
        } else if (uriHost != patternHost) {
          return false;
        }
      }
      if (port != null) {
        final uriPort = uri.hasPort ? uri.port : _defaultPorts[uriScheme];
        if (uriPort != port) return false;
      }
    }

    final rawPath = uri.path.isEmpty ? '/' : uri.path;
    final pathAndQuery = uri.hasQuery ? '$rawPath?${uri.query}' : rawPath;
    return _pathRegex!.hasMatch(pathAndQuery);
  }

  Set<String> get _schemes => isAllUrls
      ? _allUrlsSchemes
      : scheme == '*'
          ? const <String>{'http', 'https'}
          : <String>{scheme!};

  /// Whether every URL [other] matches is matched by this pattern, as
  /// Chromium's `URLPattern::Contains` (used by `permissions.contains`).
  bool contains(MatchPattern other) {
    if (isAllUrls) return other._schemes.every(_allUrlsSchemes.contains);
    if (other.isAllUrls) return false;
    if (!other._schemes.every(_schemes.contains)) return false;
    if (scheme != 'file') {
      final mine = _normalizeHost(host!);
      final theirs = _normalizeHost(other.host!);
      if (mine != '*') {
        if (theirs == '*') return false;
        if (mine.startsWith('*.')) {
          final base = mine.substring(2);
          final t = theirs.startsWith('*.') ? theirs.substring(2) : theirs;
          if (t != base && !t.endsWith('.$base')) return false;
        } else if (mine != theirs) {
          return false;
        }
      }
      if (port != null && other.port != port) return false;
    }
    var path = other.pathPattern!;
    if (path.endsWith('*')) path = path.substring(0, path.length - 1);
    return _pathRegex!.hasMatch(path);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MatchPattern && other.raw == raw;
  }

  @override
  int get hashCode => raw.hashCode;

  @override
  String toString() => raw;
}

/// MV3 `action` block.
@immutable
class Mv3Action {
  const Mv3Action({
    this.defaultPopup,
    this.defaultTitle,
    this.defaultIcon = const <String, String>{},
  });

  final String? defaultPopup;
  final String? defaultTitle;
  final Map<String, String> defaultIcon;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      if (defaultPopup != null) 'default_popup': defaultPopup,
      if (defaultTitle != null) 'default_title': defaultTitle,
      if (defaultIcon.isNotEmpty) 'default_icon': defaultIcon,
    };
  }
}

/// MV3 `declarative_net_request.rule_resources[]` entry.
@immutable
class Mv3DnrRuleResource {
  const Mv3DnrRuleResource({
    required this.id,
    required this.enabled,
    required this.path,
  });

  final String id;
  final bool enabled;
  final String path;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'enabled': enabled,
      'path': path,
    };
  }
}

/// MV3 `web_accessible_resources[]` entry.
@immutable
class Mv3WebAccessibleResource {
  const Mv3WebAccessibleResource({
    required this.resources,
    this.matches = const <String>[],
    this.extensionIds = const <String>[],
    this.useDynamicUrl = false,
  });

  final List<String> resources;
  final List<String> matches;
  final List<String> extensionIds;
  final bool useDynamicUrl;

  bool allowsResource(
    String resourcePath, {
    String? initiatorUrl,
    String? initiatorExtensionId,
  }) {
    if (!_isSafeResourcePath(resourcePath)) {
      return false;
    }
    final normalizedResource = _normalizeRelativePath(resourcePath);
    if (normalizedResource.isEmpty || !_isSafeResourcePath(normalizedResource)) {
      return false;
    }

    final resourceMatched = resources.any(
      (glob) => _matchesResourceGlob(_normalizeRelativePath(glob), normalizedResource),
    );
    if (!resourceMatched) {
      return false;
    }

    if (initiatorUrl != null && matches.isNotEmpty) {
      for (final patternStr in matches) {
        if (MatchPattern.isValid(patternStr) &&
            MatchPattern.parse(patternStr).matches(initiatorUrl)) {
          return true;
        }
      }
    }

    if (initiatorExtensionId != null && extensionIds.isNotEmpty) {
      if (extensionIds.contains('*') ||
          extensionIds.contains(initiatorExtensionId)) {
        return true;
      }
    }

    return false;
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'resources': resources,
      'matches': matches,
      'extensionIds': extensionIds,
      'useDynamicUrl': useDynamicUrl,
    };
  }

  static bool _matchesResourceGlob(String glob, String target) {
    final buf = StringBuffer('^');
    for (var i = 0; i < glob.length; i++) {
      final ch = glob[i];
      if (ch == '*') {
        buf.write('.*');
      } else if (ch == '?') {
        buf.write('.');
      } else {
        buf.write(RegExp.escape(ch));
      }
    }
    buf.write(r'$');
    return RegExp(buf.toString()).hasMatch(target);
  }
}

/// Parsed Manifest V3 (`manifest.json`) model.
@immutable
class Mv3Manifest {
  const Mv3Manifest({
    required this.manifestVersion,
    required this.name,
    required this.version,
    this.description = '',
    this.icons = const <String, String>{},
    this.permissions = const <String>[],
    this.optionalPermissions = const <String>[],
    this.hostPermissions = const <String>[],
    this.contentScripts = const <ExtensionContentScript>[],
    this.action,
    this.backgroundServiceWorker,
    this.backgroundType,
    this.dnrRuleResources = const <Mv3DnrRuleResource>[],
    this.webAccessibleResources = const <Mv3WebAccessibleResource>[],
    this.rawJson = const <String, dynamic>{},
  });

  static const Set<String> _validRunAtValues = <String>{
    'document_start',
    'document_end',
    'document_idle',
  };

  final int manifestVersion;
  final String name;
  final String version;
  final String description;
  final Map<String, String> icons;
  final List<String> permissions;
  final List<String> optionalPermissions;
  final List<String> hostPermissions;
  final List<ExtensionContentScript> contentScripts;
  final Mv3Action? action;
  final String? backgroundServiceWorker;
  final String? backgroundType;
  final List<Mv3DnrRuleResource> dnrRuleResources;
  final List<Mv3WebAccessibleResource> webAccessibleResources;
  final Map<String, dynamic> rawJson;

  /// Parses an MV3 manifest from a raw JSON string.
  static Mv3Manifest parseJsonString(String jsonText) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException catch (e) {
      throw Mv3ManifestException(
        'Invalid manifest.json JSON: ${e.message}',
        source: e,
      );
    }

    if (decoded is! Map) {
      throw const Mv3ManifestException(
        'manifest.json root must be a JSON object',
      );
    }
    return parseMap(Map<String, dynamic>.from(decoded));
  }

  /// Parses and validates an MV3 manifest from a decoded JSON map.
  static Mv3Manifest parseMap(Map<String, dynamic> json) {
    final mv = json['manifest_version'];
    if (mv is! int || mv != 3) {
      throw Mv3ManifestException(
        'Unsupported manifest_version: $mv (only Manifest V3 is supported)',
        source: mv,
      );
    }

    final name = json['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const Mv3ManifestException(
        'manifest.json requires a non-empty string "name"',
      );
    }

    final version = json['version'];
    if (version is! String || version.trim().isEmpty) {
      throw const Mv3ManifestException(
        'manifest.json requires a non-empty string "version"',
      );
    }

    final descriptionRaw = json['description'];
    final description = descriptionRaw is String ? descriptionRaw : '';

    final icons = _parseIconMap(json['icons'], fieldName: 'icons');
    final permissions = _parseStringList(
      json['permissions'],
      fieldName: 'permissions',
    );
    final optionalPermissions = _parseStringList(
      json['optional_permissions'],
      fieldName: 'optional_permissions',
    );
    final hostPermissions = _parseStringList(
      json['host_permissions'],
      fieldName: 'host_permissions',
    );

    final contentScripts = _parseContentScripts(json['content_scripts']);
    final action = _parseAction(json['action']);

    String? backgroundServiceWorker;
    String? backgroundType;
    final rawBackground = json['background'];
    if (rawBackground != null) {
      if (rawBackground is! Map) {
        throw const Mv3ManifestException(
          '"background" must be an object when present',
        );
      }
      final sw = rawBackground['service_worker'];
      if (sw != null) {
        if (sw is! String || sw.trim().isEmpty) {
          throw const Mv3ManifestException(
            '"background.service_worker" must be a non-empty string',
          );
        }
        backgroundServiceWorker = _normalizeRelativePath(sw);
      }
      final bgType = rawBackground['type'];
      if (bgType is String && bgType.trim().isNotEmpty) {
        backgroundType = bgType.trim();
      }
    }

    final dnrRuleResources = _parseDnrResources(json['declarative_net_request']);
    final webAccessibleResources =
        _parseWebAccessibleResources(json['web_accessible_resources']);

    return Mv3Manifest(
      manifestVersion: 3,
      name: name,
      version: version,
      description: description,
      icons: icons,
      permissions: permissions,
      optionalPermissions: optionalPermissions,
      hostPermissions: hostPermissions,
      contentScripts: contentScripts,
      action: action,
      backgroundServiceWorker: backgroundServiceWorker,
      backgroundType: backgroundType,
      dnrRuleResources: dnrRuleResources,
      webAccessibleResources: webAccessibleResources,
      rawJson: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// Largest numeric icon path from `icons`, falling back to `action.default_icon`.
  String? get bestIconPath {
    final fromIcons = _selectLargestIcon(icons);
    if (fromIcons != null) {
      return fromIcons;
    }
    if (action != null) {
      return _selectLargestIcon(action!.defaultIcon);
    }
    return null;
  }

  /// Enabled declarativeNetRequest ruleset file paths relative to extension root.
  List<String> get enabledDnrRuleFiles {
    return dnrRuleResources
        .where((r) => r.enabled)
        .map((r) => _normalizeRelativePath(r.path))
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
  }

  /// Content scripts matching [url] (and optional [runAt] phase).
  List<ExtensionContentScript> matchingContentScripts(
    String url, {
    String? runAt,
  }) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      return const <ExtensionContentScript>[];
    }

    final result = <ExtensionContentScript>[];
    for (final script in contentScripts) {
      if (runAt != null && script.runAt != runAt) {
        continue;
      }
      var included = false;
      for (final patternStr in script.matches) {
        if (MatchPattern.parse(patternStr).matchesUri(uri)) {
          included = true;
          break;
        }
      }
      if (!included) {
        continue;
      }

      var excluded = false;
      for (final excludeStr in script.excludeMatches) {
        if (MatchPattern.parse(excludeStr).matchesUri(uri)) {
          excluded = true;
          break;
        }
      }
      if (!excluded) {
        result.add(script);
      }
    }
    return result;
  }

  /// Checks whether [resourcePath] is declared web-accessible for [initiatorUrl].
  bool isWebAccessibleResource(
    String resourcePath, {
    String? initiatorUrl,
    String? initiatorExtensionId,
  }) {
    String? resolvedExtId = initiatorExtensionId;
    if (resolvedExtId == null && initiatorUrl != null) {
      final uri = Uri.tryParse(initiatorUrl);
      if (uri != null &&
          uri.scheme.toLowerCase() == 'chrome-extension' &&
          uri.host.isNotEmpty) {
        resolvedExtId = uri.host.toLowerCase();
      }
    }
    for (final entry in webAccessibleResources) {
      if (entry.allowsResource(
        resourcePath,
        initiatorUrl: initiatorUrl,
        initiatorExtensionId: resolvedExtId,
      )) {
        return true;
      }
    }
    return false;
  }

  /// Converts this manifest into an [ExtensionRecord] contract object.
  ExtensionRecord toExtensionRecord({
    required String id,
    required String installPath,
    DateTime? installedAt,
    Map<String, bool> enabledByProfile = const <String, bool>{},
    Map<String, bool> pinnedByProfile = const <String, bool>{},
    Map<String, bool> fullAccessByProfile = const <String, bool>{},
    Map<String, List<String>> grantedHostsByProfile =
        const <String, List<String>>{},
  }) {
    final normalizedPopup = action?.defaultPopup == null
        ? null
        : _normalizeRelativePath(action!.defaultPopup!);
    final normalizedIcon = bestIconPath == null
        ? null
        : _normalizeRelativePath(bestIconPath!);

    return ExtensionRecord(
      id: id,
      name: name,
      version: version,
      description: description,
      manifestVersion: manifestVersion,
      installPath: installPath,
      popupPath: (normalizedPopup == null || normalizedPopup.isEmpty)
          ? null
          : normalizedPopup,
      iconPath: (normalizedIcon == null || normalizedIcon.isEmpty)
          ? null
          : normalizedIcon,
      backgroundServiceWorker: backgroundServiceWorker,
      permissions: permissions,
      hostPermissions: hostPermissions,
      contentScripts: contentScripts,
      declarativeNetRequestRuleFiles: enabledDnrRuleFiles,
      enabledByProfile: enabledByProfile,
      pinnedByProfile: pinnedByProfile,
      fullAccessByProfile: fullAccessByProfile,
      grantedHostsByProfile: grantedHostsByProfile,
      installedAt: installedAt ?? DateTime.now().toUtc(),
    );
  }

  static Map<String, String> _parseIconMap(
    dynamic raw, {
    required String fieldName,
  }) {
    if (raw == null) {
      return const <String, String>{};
    }
    if (raw is String) {
      final normalized = _normalizeRelativePath(raw);
      return normalized.isEmpty
          ? const <String, String>{}
          : <String, String>{'default': normalized};
    }
    if (raw is! Map) {
      throw Mv3ManifestException(
        '"$fieldName" must be an object or string',
      );
    }
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! String || value.trim().isEmpty) {
        throw Mv3ManifestException(
          '"$fieldName[${entry.key}]" must be a non-empty string',
        );
      }
      result[entry.key.toString()] = _normalizeRelativePath(value);
    }
    return Map<String, String>.unmodifiable(result);
  }

  static List<String> _parseStringList(
    dynamic raw, {
    required String fieldName,
  }) {
    if (raw == null) {
      return const <String>[];
    }
    if (raw is! List) {
      throw Mv3ManifestException('"$fieldName" must be an array');
    }
    final list = <String>[];
    for (final item in raw) {
      if (item is! String) {
        throw Mv3ManifestException(
          '"$fieldName" entries must all be strings',
        );
      }
      list.add(item);
    }
    return List<String>.unmodifiable(list);
  }

  static List<ExtensionContentScript> _parseContentScripts(dynamic raw) {
    if (raw == null) {
      return const <ExtensionContentScript>[];
    }
    if (raw is! List) {
      throw const Mv3ManifestException('"content_scripts" must be an array');
    }

    final scripts = <ExtensionContentScript>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw Mv3ManifestException(
          'content_scripts[$i] must be an object',
        );
      }
      final matches = _parseStringList(
        item['matches'],
        fieldName: 'content_scripts[$i].matches',
      );
      if (matches.isEmpty) {
        throw Mv3ManifestException(
          'content_scripts[$i].matches must be a non-empty array',
        );
      }
      for (final pattern in matches) {
        MatchPattern.parse(pattern);
      }

      final excludeMatches = _parseStringList(
        item['exclude_matches'],
        fieldName: 'content_scripts[$i].exclude_matches',
      );
      for (final pattern in excludeMatches) {
        MatchPattern.parse(pattern);
      }

      final jsFiles = _parseStringList(
        item['js'],
        fieldName: 'content_scripts[$i].js',
      ).map(_normalizeRelativePath).where((e) => e.isNotEmpty).toList();

      final cssFiles = _parseStringList(
        item['css'],
        fieldName: 'content_scripts[$i].css',
      ).map(_normalizeRelativePath).where((e) => e.isNotEmpty).toList();

      final runAt = item['run_at'] as String? ?? 'document_idle';
      if (!_validRunAtValues.contains(runAt)) {
        throw Mv3ManifestException(
          'Invalid run_at "$runAt" in content_scripts[$i]',
        );
      }

      final allFramesRaw = item['all_frames'];
      if (allFramesRaw != null && allFramesRaw is! bool) {
        throw Mv3ManifestException(
          'content_scripts[$i].all_frames must be a boolean',
        );
      }

      final world = item['world'] ?? 'ISOLATED';
      if (world != 'ISOLATED' && world != 'MAIN') {
        throw Mv3ManifestException(
          'Invalid world "$world" in content_scripts[$i]',
        );
      }

      scripts.add(
        ExtensionContentScript(
          matches: matches,
          excludeMatches: excludeMatches,
          jsFiles: List<String>.unmodifiable(jsFiles),
          cssFiles: List<String>.unmodifiable(cssFiles),
          runAt: runAt,
          allFrames: (allFramesRaw as bool?) ?? false,
          world: world as String,
        ),
      );
    }
    return List<ExtensionContentScript>.unmodifiable(scripts);
  }

  static Mv3Action? _parseAction(dynamic raw) {
    if (raw == null) {
      return null;
    }
    if (raw is! Map) {
      throw const Mv3ManifestException('"action" must be an object');
    }
    final popupRaw = raw['default_popup'];
    if (popupRaw != null && popupRaw is! String) {
      throw const Mv3ManifestException('"action.default_popup" must be a string');
    }
    final titleRaw = raw['default_title'];
    if (titleRaw != null && titleRaw is! String) {
      throw const Mv3ManifestException('"action.default_title" must be a string');
    }

    final defaultPopup = popupRaw is String && popupRaw.trim().isNotEmpty
        ? _normalizeRelativePath(popupRaw)
        : null;
    final defaultTitle = titleRaw is String ? titleRaw : null;
    final defaultIcon = _parseIconMap(
      raw['default_icon'],
      fieldName: 'action.default_icon',
    );

    return Mv3Action(
      defaultPopup: defaultPopup,
      defaultTitle: defaultTitle,
      defaultIcon: defaultIcon,
    );
  }

  static List<Mv3DnrRuleResource> _parseDnrResources(dynamic raw) {
    if (raw == null) {
      return const <Mv3DnrRuleResource>[];
    }
    if (raw is! Map) {
      throw const Mv3ManifestException(
        '"declarative_net_request" must be an object',
      );
    }
    final resourcesRaw = raw['rule_resources'];
    if (resourcesRaw == null) {
      return const <Mv3DnrRuleResource>[];
    }
    if (resourcesRaw is! List) {
      throw const Mv3ManifestException(
        '"declarative_net_request.rule_resources" must be an array',
      );
    }

    final resources = <Mv3DnrRuleResource>[];
    for (var i = 0; i < resourcesRaw.length; i++) {
      final item = resourcesRaw[i];
      if (item is! Map) {
        throw Mv3ManifestException(
          'declarative_net_request.rule_resources[$i] must be an object',
        );
      }
      final id = item['id'];
      final enabled = item['enabled'];
      final path = item['path'];
      if (id is! String || id.isEmpty) {
        throw Mv3ManifestException(
          'rule_resources[$i].id must be a non-empty string',
        );
      }
      if (enabled is! bool) {
        throw Mv3ManifestException(
          'rule_resources[$i].enabled must be a boolean',
        );
      }
      if (path is! String || path.trim().isEmpty) {
        throw Mv3ManifestException(
          'rule_resources[$i].path must be a non-empty string',
        );
      }
      resources.add(
        Mv3DnrRuleResource(
          id: id,
          enabled: enabled,
          path: _normalizeRelativePath(path),
        ),
      );
    }
    return List<Mv3DnrRuleResource>.unmodifiable(resources);
  }

  static List<Mv3WebAccessibleResource> _parseWebAccessibleResources(
    dynamic raw,
  ) {
    if (raw == null) {
      return const <Mv3WebAccessibleResource>[];
    }
    if (raw is! List) {
      throw const Mv3ManifestException(
        '"web_accessible_resources" must be an array',
      );
    }

    final list = <Mv3WebAccessibleResource>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw Mv3ManifestException(
          'web_accessible_resources[$i] must be an object',
        );
      }
      final resources = _parseStringList(
        item['resources'],
        fieldName: 'web_accessible_resources[$i].resources',
      ).map(_normalizeRelativePath).where((e) => e.isNotEmpty).toList();
      final matches = _parseStringList(
        item['matches'],
        fieldName: 'web_accessible_resources[$i].matches',
      );
      for (final pattern in matches) {
        MatchPattern.parse(pattern);
      }
      final extensionIds = _parseStringList(
        item['extension_ids'],
        fieldName: 'web_accessible_resources[$i].extension_ids',
      );
      final useDynamicUrl = item['use_dynamic_url'] == true;
      list.add(
        Mv3WebAccessibleResource(
          resources: List<String>.unmodifiable(resources),
          matches: matches,
          extensionIds: extensionIds,
          useDynamicUrl: useDynamicUrl,
        ),
      );
    }
    return List<Mv3WebAccessibleResource>.unmodifiable(list);
  }

  static String? _selectLargestIcon(Map<String, String> iconMap) {
    if (iconMap.isEmpty) return null;
    String? bestPath;
    var bestSize = -1;
    for (final entry in iconMap.entries) {
      final size = int.tryParse(entry.key) ?? 0;
      if (size >= bestSize) {
        bestSize = size;
        bestPath = entry.value;
      }
    }
    return bestPath;
  }
}

String _normalizeHost(String host) {
  final lower = host.toLowerCase();
  if (lower.startsWith('[') && lower.endsWith(']') && lower.length > 2) {
    return lower.substring(1, lower.length - 1);
  }
  return lower;
}

final RegExp _warWindowsDrivePrefix = RegExp(r'^[a-zA-Z]:');
final RegExp _warPercentHexRegex = RegExp(r'%([0-9a-fA-F]{2})');
final RegExp _warForbiddenEncodedRegex = RegExp(
  r'%(?:00|2[eEfF]|5[cC])',
  caseSensitive: false,
);

String _decodeAsciiPercentSequences(String input) {
  return input.replaceAllMapped(_warPercentHexRegex, (match) {
    final code = int.parse(match.group(1)!, radix: 16);
    if (code <= 0x7f) {
      return String.fromCharCode(code);
    }
    return match.group(0)!;
  });
}

bool _isSafeResourcePath(String rawPath) {
  if (rawPath.contains('\x00') || _warForbiddenEncodedRegex.hasMatch(rawPath)) {
    return false;
  }

  var candidate = rawPath;
  for (var pass = 0; pass < 3; pass++) {
    if (candidate.contains('\x00') ||
        _warForbiddenEncodedRegex.hasMatch(candidate)) {
      return false;
    }
    final slashNormalized = candidate.trim().replaceAll('\\', '/');
    if (slashNormalized.isEmpty ||
        _warWindowsDrivePrefix.hasMatch(slashNormalized)) {
      return false;
    }
    final postNormalized = _normalizeRelativePath(slashNormalized);
    if (postNormalized.isEmpty ||
        _warWindowsDrivePrefix.hasMatch(postNormalized)) {
      return false;
    }
    for (final segment in slashNormalized.split('/')) {
      if (segment == '..') {
        return false;
      }
    }
    for (final segment in postNormalized.split('/')) {
      if (segment == '..') {
        return false;
      }
    }
    final decoded = _decodeAsciiPercentSequences(candidate);
    if (decoded == candidate) {
      break;
    }
    candidate = decoded;
  }
  return true;
}

String _normalizeRelativePath(String path) {
  var result = path.trim().replaceAll('\\', '/');
  while (result.startsWith('/') || result.startsWith('./')) {
    if (result.startsWith('/')) {
      result = result.substring(1);
    } else {
      result = result.substring(2);
    }
  }
  return result;
}
