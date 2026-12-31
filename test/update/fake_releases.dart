import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// GitHub Releases de mentira: lista, etiqueta, `version.json` y descarga con
/// reanudación y cortes a voluntad.
class FakeReleases {
  FakeReleases({List<int>? apk})
    : apk = apk ?? List.generate(300000, (i) => i * 7 % 251);

  static const downloads =
      'https://github.com/breisnerlopez/rensi-iptv/releases/download';

  /// Adonde redirige la descarga, como hace GitHub; null: directa.
  String? redirect;
  String? etag;

  final List<int> apk;
  final List<Map<String, dynamic>> releases = [];
  final List<http.BaseRequest> requests = [];

  /// Bytes tras los que se corta cada descarga; se gastan en orden.
  final List<int> cuts = [];
  int? status;
  bool offline = false, ignoreRange = false;
  Map<String, String> responseHeaders = const {};

  void add(
    String tag, {
    bool prerelease = false,
    bool draft = false,
    int? build,
    String? digest,
    List<String> abis = const ['arm64-v8a', 'armeabi-v7a', 'x86_64'],
    String notes = 'Notas',
  }) => releases.add({
    'tag_name': tag,
    'draft': draft,
    'prerelease': prerelease,
    'body': notes,
    'published_at': '2026-12-31T00:00:00Z',
    'assets': [
      for (final abi in abis)
        {
          'name': 'rensi-iptv-android-$abi-$tag.apk',
          'size': apk.length,
          'state': 'uploaded',
          'digest': digest ?? 'sha256:${sha256.convert(apk)}',
          'browser_download_url': '$downloads/$tag/$abi.apk',
        },
      if (build != null)
        {
          'name': 'version.json',
          'size': 20,
          'state': 'uploaded',
          'browser_download_url': '$downloads/$tag/$build.json',
        },
    ],
  });

  http.Client client() => MockClient.streaming((request, _) async {
    requests.add(request);
    if (offline) throw http.ClientException('sin red');
    final path = request.url.path;
    http.StreamedResponse json(Object? body) => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status ?? 200,
      headers: {...responseHeaders, if (etag != null) 'etag': etag!},
    );
    if (path.endsWith('.apk')) {
      final to = redirect;
      if (to != null && request.url.host == 'github.com') {
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': to},
        );
      }
      return _download(request);
    }
    if (path.endsWith('.json')) {
      return json({'build': int.parse(path.split('/').last.split('.').first)});
    }
    if (path.contains('/releases/tags/')) {
      final tag = path.split('/').last;
      final found = releases.where((r) => r['tag_name'] == tag).firstOrNull;
      return found == null
          ? http.StreamedResponse(const Stream.empty(), 404)
          : json(found);
    }
    if (etag != null && request.headers['If-None-Match'] == etag) {
      return http.StreamedResponse(const Stream.empty(), 304);
    }
    return json(releases);
  });

  http.StreamedResponse _download(http.BaseRequest request) {
    final range = request.headers['Range'];
    final from = range == null || ignoreRange
        ? 0
        : int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
    final rest = apk.sublist(from);
    final cut = cuts.isEmpty ? null : cuts.removeAt(0);
    Stream<List<int>> body() async* {
      final end = cut ?? rest.length;
      for (var i = 0; i < end; i += 50000) {
        yield rest.sublist(i, i + 50000 > end ? end : i + 50000);
      }
      if (cut != null) throw http.ClientException('cortado');
    }

    return http.StreamedResponse(
      body(),
      from > 0 ? 206 : 200,
      contentLength: rest.length,
    );
  }
}

/// El lado nativo. [calls] guarda los métodos llamados, en orden.
class FakeSystem {
  FakeSystem() {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'deviceReport' => device,
        'exitReasons' => exits,
        'verifyApk' => verify,
        'canInstall' => canInstall,
        'openInstallPermission' => permissionScreen,
        'installApk' =>
          installs ? 'session' : throw PlatformException(code: 'x'),
        'freeBytes' => freeBytes,
        'takeUpdateLink' => link,
        'exportTargets' => targets,
        'saveReport' => savedPath,
        'nativeLog' => '',
        _ => null,
      };
    });
  }

  static const channel = MethodChannel('info.breisner.rensi.iptv/system');
  static TestDefaultBinaryMessenger get messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final List<String> calls = [];
  Map<String, Object?> device = {
    'abis': ['armeabi-v7a', 'armeabi'],
  };
  List<Map<String, Object?>> exits = [];
  List<Map<String, Object?>> targets = [
    {'id': 'downloads', 'kind': 'downloads', 'label': null},
  ];
  Map<String, Object?>? verify = {
    'readable': true,
    'samePackage': true,
    'sameSignature': true,
  };
  bool canInstall = true, permissionScreen = true, installs = true;
  int freeBytes = 1 << 40;
  String? link, savedPath = 'Download/informe.txt';

  Future<void> installer(String status, [String? message]) =>
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onInstallStatus', {'status': status, 'message': message}),
        ),
        (_) {},
      );

  void dispose() => messenger.setMockMethodCallHandler(channel, null);
}
