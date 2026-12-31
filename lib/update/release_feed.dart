import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/update/app_version.dart';

@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    this.sha256,
  });

  final String name;
  final Uri url;
  final int size;

  /// Hexadecimal en minúsculas, o null si la versión no lo publica.
  final String? sha256;
}

@immutable
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.version,
    required this.assets,
    this.notes = '',
    this.prerelease = false,
    this.build,
    this.publishedAt,
  });

  /// Null si no es una versión utilizable (borrador o etiqueta que no lo es).
  static AppRelease? fromJson(Map<String, dynamic> j) {
    final tag = j['tag_name'] as String? ?? '';
    final version = AppVersion.tryParse(tag);
    if (version == null || j['draft'] == true) return null;
    return AppRelease(
      tag: tag,
      version: version,
      notes: (j['body'] as String? ?? '').trim(),
      prerelease: j['prerelease'] == true || version.isPrerelease,
      publishedAt: DateTime.tryParse(j['published_at'] as String? ?? ''),
      assets: [
        for (final a in j['assets'] as List<dynamic>? ?? const [])
          if (a is Map<String, dynamic> &&
              (a['state'] ?? 'uploaded') == 'uploaded')
            ReleaseAsset(
              name: a['name'] as String? ?? '',
              url: Uri.parse(a['browser_download_url'] as String? ?? ''),
              size: (a['size'] as num?)?.toInt() ?? 0,
              sha256: _sha(a['digest']),
            ),
      ],
    );
  }

  static String? _sha(Object? digest) {
    final m = RegExp(
      r'^(?:sha256:)?([0-9a-fA-F]{64})$',
    ).firstMatch(digest is String ? digest : '');
    return m?[1]!.toLowerCase();
  }

  final String tag;
  final AppVersion version;
  final List<ReleaseAsset> assets;
  final String notes;
  final bool prerelease;

  /// N de `X.Y.Z+N`, del `version.json` adjunto; null si no lo hay.
  final int? build;
  final DateTime? publishedAt;

  AppRelease withBuild(int? build) => AppRelease(
    tag: tag,
    version: version,
    assets: assets,
    notes: notes,
    prerelease: prerelease,
    build: build,
    publishedAt: publishedAt,
  );

  ReleaseAsset? get manifest =>
      assets.where((a) => a.name == 'version.json').firstOrNull;

  /// Más nueva que [app]: por versión y, a igualdad, por número de compilación.
  bool isNewerThan(InstalledApp app) {
    final c = version.compareTo(app.version);
    if (c != 0) return c > 0;
    final n = build;
    return n != null && n > app.build;
  }

  static final _abi = RegExp(
    r'(?:^|[-_.])(arm64-v8a|armeabi-v7a|x86_64|x86)(?=[-_.])',
  );

  /// El APK para un aparato con [abis], en su orden de preferencia
  /// (`Build.SUPPORTED_ABIS`). Uno sin procesador en el nombre vale para todos.
  ReleaseAsset? apkFor(List<String> abis) {
    final apks = assets.where((a) => a.name.endsWith('.apk')).toList();
    for (final abi in abis) {
      for (final a in apks) {
        if (_abi.firstMatch(a.name)?[1] == abi) return a;
      }
    }
    return apks.where((a) => !_abi.hasMatch(a.name)).firstOrNull;
  }
}

enum FeedError { offline, rateLimited, server, badResponse }

class FeedException implements Exception {
  const FeedException(this.error, [this.detail]);
  final FeedError error;
  final String? detail;
  @override
  String toString() =>
      'FeedException(${error.name}${detail == null ? '' : ' $detail'})';
}

/// Versiones publicadas en GitHub. API pública, sin cuenta ni token: solo se
/// envía el nombre de la app como `User-Agent` (GitHub lo exige).
class ReleaseFeed {
  ReleaseFeed({http.Client? client, Uri? base})
    : _client = client ?? http.Client(),
      base =
          base ??
          Uri.parse('https://api.github.com/repos/breisnerlopez/rensi-iptv');

  final http.Client _client;

  /// Raíz del repositorio en la API, o una fuente simulada con el mismo formato.
  final Uri base;

  static const headers = {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'Rensi-IPTV',
  };

  Uri _uri(String path, [Map<String, String>? query]) => base.replace(
    path: '${base.path.replaceAll(RegExp(r'/$'), '')}/$path',
    queryParameters: query,
  );

  Future<Object?> _json(Uri uri) async {
    final http.Response r;
    try {
      r = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw FeedException(FeedError.offline, '${e.runtimeType}');
    }
    if (r.statusCode == 429 ||
        (r.statusCode == 403 && r.headers['x-ratelimit-remaining'] == '0')) {
      throw const FeedException(FeedError.rateLimited);
    }
    if (r.statusCode != 200) {
      throw FeedException(FeedError.server, '${r.statusCode}');
    }
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const FeedException(FeedError.badResponse);
    }
  }

  /// La versión más alta del canal, con su número de compilación si lo publica.
  /// Null si no hay ninguna.
  Future<AppRelease?> latest({required bool beta}) async {
    final list = await _json(_uri('releases', {'per_page': '20'}));
    if (list is! List) throw const FeedException(FeedError.badResponse);
    AppRelease? best;
    for (final raw in list) {
      final r = raw is Map<String, dynamic> ? AppRelease.fromJson(raw) : null;
      if (r == null || (r.prerelease && !beta)) continue;
      if (best == null || r.version > best.version) best = r;
    }
    return best == null ? null : _withBuild(best);
  }

  Future<AppRelease?> byTag(String tag) async {
    final raw = await _json(_uri('releases/tags/${Uri.encodeComponent(tag)}'));
    final r = raw is Map<String, dynamic> ? AppRelease.fromJson(raw) : null;
    return r == null ? null : _withBuild(r);
  }

  Future<AppRelease> _withBuild(AppRelease r) async {
    final manifest = r.manifest;
    if (manifest == null) return r;
    try {
      final j = await _json(manifest.url);
      return r.withBuild((j as Map<String, dynamic>)['build'] as int?);
    } catch (_) {
      return r; // Sin él se compara solo por versión.
    }
  }
}
