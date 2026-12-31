import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

class DriveFile {
  const DriveFile({
    required this.id,
    required this.name,
    this.mimeType = '',
    this.size = 0,
    this.modified,
    this.parents = const [],
    this.properties = const {},
    this.md5 = '',
    this.duration,
  });

  static const folderMime = 'application/vnd.google-apps.folder';
  static const shortcutMime = 'application/vnd.google-apps.shortcut';

  /// Extensiones que Rensi reproduce (F8.1).
  static const videoExtensions = {
    'mkv', 'mp4', 'm4v', 'avi', 'mov', 'ts', 'webm', 'm2ts', 'mpg', 'mpeg', //
  };
  static const subtitleExtensions = {'srt', 'ass', 'ssa', 'vtt'};

  /// Un atajo se lee ya como el archivo al que apunta.
  factory DriveFile.fromJson(Map<String, dynamic> j) {
    var id = '${j['id'] ?? ''}', mime = '${j['mimeType'] ?? ''}';
    final target = j['shortcutDetails'];
    if (mime == shortcutMime && target is Map) {
      id = '${target['targetId'] ?? id}';
      mime = '${target['targetMimeType'] ?? mime}';
    }
    final props = j['properties'], video = j['videoMediaMetadata'];
    final ms = video is Map ? int.tryParse('${video['durationMillis']}') : null;
    return DriveFile(
      id: id,
      name: '${j['name'] ?? ''}',
      mimeType: mime,
      size: int.tryParse('${j['size'] ?? ''}') ?? 0,
      modified: DateTime.tryParse('${j['modifiedTime'] ?? ''}')?.toLocal(),
      parents: j['parents'] is List
          ? (j['parents'] as List).whereType<String>().toList()
          : const [],
      properties: props is Map
          ? {for (final e in props.entries) '${e.key}': '${e.value}'}
          : const {},
      md5: '${j['md5Checksum'] ?? ''}',
      duration: ms == null || ms <= 0 ? null : Duration(milliseconds: ms),
    );
  }

  final String id;
  final String name;
  final String mimeType;
  final int size;
  final DateTime? modified;
  final List<String> parents;
  final Map<String, String> properties;
  final String md5;
  final Duration? duration;

  String get extension => extensionOf(name);
  bool get isFolder => mimeType == folderMime;

  // Manda la extensión; el tipo MIME solo decide si el nombre no la trae
  // (Drive guarda muchos mkv como `application/octet-stream`).
  bool get isVideo =>
      !isFolder &&
      (videoExtensions.contains(extension) ||
          (mimeType.startsWith('video/') && extension.isEmpty));
  bool get isSubtitle => !isFolder && subtitleExtensions.contains(extension);

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || name.length - dot > 6 || dot == name.length - 1) return '';
    final ext = name.substring(dot + 1).toLowerCase();
    return RegExp(r'^[a-z0-9]+$').hasMatch(ext) ? ext : '';
  }
}

class DriveAbout {
  const DriveAbout({required this.account, this.limit, this.usage});
  final String account;
  final int? limit;
  final int? usage;
}

/// Cliente mínimo de la API v3 de Drive: lo que usan la copia y la biblioteca.
/// Renueva el token ante un 401 y espera ante los límites de frecuencia.
class DriveClient {
  DriveClient({
    required this.auth,
    required DriveGrant this.grant,
    this.retryDelay = const Duration(seconds: 1),
  });

  /// Sin cuenta: solo ve lo compartido con «cualquiera que tenga el enlace».
  DriveClient.byLink({
    required this.auth,
    this.retryDelay = const Duration(seconds: 1),
  }) : grant = null;

  final DriveAuth auth;

  /// Null → clave de API en vez de cuenta.
  final DriveGrant? grant;
  final Duration retryDelay;

  static const _timeout = Duration(seconds: 30);
  static const _transferTimeout = Duration(minutes: 3);
  static const _attempts = 4;
  static const _fields = 'id,name,mimeType,size,modifiedTime,parents,'
      'properties,md5Checksum,videoMediaMetadata/durationMillis,'
      'shortcutDetails(targetId,targetMimeType)';

  Future<DriveAbout> about() async {
    final j = await _json('GET', '/drive/v3/about', {
      'fields': 'user(displayName,emailAddress),storageQuota(limit,usage)',
    });
    final user = j['user'], quota = j['storageQuota'];
    final mail = user is Map ? user['emailAddress'] ?? user['displayName'] : '';
    return DriveAbout(
      account: '${mail ?? ''}',
      limit: quota is Map ? int.tryParse('${quota['limit']}') : null,
      usage: quota is Map ? int.tryParse('${quota['usage']}') : null,
    );
  }

  /// Una página de resultados de [query] (lenguaje de búsqueda de Drive).
  Future<(List<DriveFile>, String?)> listPage(
    String query, {
    String? pageToken,
    String? orderBy,
    int pageSize = 1000,
  }) async {
    final j = await _json('GET', '/drive/v3/files', {
      'q': query,
      'fields': 'nextPageToken,files($_fields)',
      'pageSize': '$pageSize',
      'supportsAllDrives': 'true',
      'includeItemsFromAllDrives': 'true',
      if (orderBy != null) 'orderBy': orderBy,
      if (pageToken != null) 'pageToken': pageToken,
    });
    final files = j['files'];
    if (files is! List) {
      throw const DriveException(DriveError.invalidResponse, 'files');
    }
    return (
      [
        for (final f in files)
          if (f is Map<String, dynamic>) DriveFile.fromJson(f),
      ],
      j['nextPageToken'] as String?,
    );
  }

  Future<List<DriveFile>> listAll(
    String query, {
    String? orderBy,
    int limit = 20000,
  }) async {
    final out = <DriveFile>[];
    String? page;
    do {
      final (files, next) =
          await listPage(query, pageToken: page, orderBy: orderBy);
      out.addAll(files);
      page = next;
    } while (page != null && out.length < limit);
    return out;
  }

  Future<List<DriveFile>> listChildren(String folderId) => listAll(
        "${quote(folderId)} in parents and trashed = false",
        orderBy: 'folder,name_natural',
      );

  /// Lo que otras personas comparten con la cuenta.
  Future<List<DriveFile>> listSharedWithMe() => listAll(
        'sharedWithMe = true and trashed = false',
        orderBy: 'folder,name_natural',
      );

  /// Unidades compartidas (solo cuentas de trabajo o escuela), como carpetas.
  Future<List<DriveFile>> listSharedDrives() async {
    final j = await _json('GET', '/drive/v3/drives', {
      'pageSize': '100',
      'fields': 'drives(id,name)',
    });
    return [
      for (final d in (j['drives'] as List? ?? const []))
        if (d is Map)
          DriveFile(
            id: '${d['id']}',
            name: '${d['name']}',
            mimeType: DriveFile.folderMime,
          ),
    ];
  }

  Future<DriveFile> get(String id) async => DriveFile.fromJson(
        await _json('GET', '/drive/v3/files/${Uri.encodeComponent(id)}', {
          'fields': _fields,
          'supportsAllDrives': 'true',
        }),
      );

  Future<DriveFile> createFolder(
    String name, {
    Map<String, String> properties = const {},
  }) async =>
      DriveFile.fromJson(await _json(
        'POST',
        '/drive/v3/files',
        {'fields': _fields},
        body: utf8.encode(jsonEncode({
          'name': name,
          'mimeType': DriveFile.folderMime,
          'properties': properties,
        })),
        contentType: 'application/json; charset=UTF-8',
      ));

  /// Sube un archivo pequeño (metadatos + contenido) en una petición
  /// reanudable de dos pasos, que vale para cualquier tamaño.
  Future<DriveFile> upload({
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? parentId,
    Map<String, String> properties = const {},
  }) =>
      _upload('POST', '/upload/drive/v3/files', bytes, mimeType, {
        'name': name,
        'mimeType': mimeType,
        if (parentId != null) 'parents': [parentId],
        'properties': properties,
      });

  /// Sustituye el contenido de un archivo de Rensi; nombre y marcas siguen.
  Future<DriveFile> replace(String id, Uint8List bytes, String mimeType) =>
      _upload('PATCH', '/upload/drive/v3/files/${Uri.encodeComponent(id)}',
          bytes, mimeType, const {});

  Future<DriveFile> _upload(
    String method,
    String path,
    Uint8List bytes,
    String mimeType,
    Map<String, dynamic> metadata,
  ) async {
    final start = await _send(
      method,
      auth.config.api(path, {'uploadType': 'resumable', 'fields': _fields}),
      body: utf8.encode(jsonEncode(metadata)),
      headers: {
        'content-type': 'application/json; charset=UTF-8',
        'x-upload-content-type': mimeType,
        'x-upload-content-length': '${bytes.length}',
      },
    );
    final location = start.headers['location'];
    if (location == null) {
      throw const DriveException(DriveError.invalidResponse, 'upload_session');
    }
    // La sesión reanudable hace idempotente el reintento: repetir el PUT no
    // duplica el archivo.
    final done = await _send(
      'PUT',
      Uri.parse(location),
      body: bytes,
      headers: {'content-type': mimeType},
      timeout: _transferTimeout,
    );
    return DriveFile.fromJson(_decode(done));
  }

  Future<Uint8List> download(String id, {int maxBytes = 50 << 20}) async {
    final r = await _send(
      'GET',
      auth.config.api('/drive/v3/files/${Uri.encodeComponent(id)}', {
        'alt': 'media',
        'supportsAllDrives': 'true',
      }),
      timeout: _transferTimeout,
      maxBytes: maxBytes,
    );
    return r.bodyBytes;
  }

  Future<void> delete(String id) => _send(
        'DELETE',
        auth.config.api('/drive/v3/files/${Uri.encodeComponent(id)}',
            {'supportsAllDrives': 'true'}),
      );

  /// Literal seguro para el lenguaje de búsqueda de Drive.
  static String quote(String s) =>
      "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

  // ── Interno ──────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _json(
    String method,
    String path,
    Map<String, String> query, {
    List<int>? body,
    String? contentType,
  }) async =>
      _decode(await _send(
        method,
        auth.config.api(path, query),
        body: body,
        headers: {if (contentType != null) 'content-type': contentType},
      ));

  static Map<String, dynamic> _decode(http.Response r) {
    try {
      return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw const DriveException(DriveError.invalidResponse, 'json');
    }
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    List<int>? body,
    Map<String, String> headers = const {},
    Duration timeout = _timeout,
    int? maxBytes,
  }) async {
    String? rejected;
    for (var attempt = 1;; attempt++) {
      final g = grant;
      final token =
          g == null ? '' : await auth.accessToken(g, rejected: rejected);
      DriveException error;
      try {
        final request = http.Request(method, g == null ? _withKey(uri) : uri)
          ..headers.addAll({
            ...headers,
            if (g != null) 'authorization': 'Bearer $token',
          });
        if (body != null) request.bodyBytes = body;
        final r = await _fetch(request, maxBytes).timeout(timeout);
        if (r.statusCode >= 200 && r.statusCode < 300) return r;
        if (r.statusCode == 401 && g != null && rejected == null) {
          rejected = token;
          continue;
        }
        error = DriveException.fromResponse(r.statusCode, r.body);
      } on TimeoutException {
        error = const DriveException(DriveError.offline, 'timeout');
      } on SocketException {
        error = const DriveException(DriveError.offline);
      } on http.ClientException {
        error = const DriveException(DriveError.offline);
      } on HandshakeException {
        error = const DriveException(DriveError.offline, 'tls');
      }
      // Crear una carpeta no es idempotente: ante un corte no se repite a
      // ciegas (el servidor pudo haberla creado).
      final retriable = switch (error.error) {
        DriveError.rateLimited || DriveError.server => true,
        DriveError.offline => method != 'POST',
        _ => false,
      };
      if (!retriable || attempt >= _attempts) throw error;
      final jitter = Random().nextInt(250);
      await Future<void>.delayed(
        retryDelay * (1 << (attempt - 1)) + Duration(milliseconds: jitter),
      );
    }
  }

  Uri _withKey(Uri uri) => uri.replace(queryParameters: {
        ...uri.queryParameters,
        'key': auth.config.apiKey,
      });

  Future<http.Response> _fetch(http.Request request, int? maxBytes) async {
    final s = await auth.client.send(request);
    if (maxBytes == null) return http.Response.fromStream(s);
    final out = BytesBuilder(copy: false);
    await for (final chunk in s.stream) {
      out.add(chunk);
      if (out.length > maxBytes) {
        throw const DriveException(DriveError.invalidResponse, 'too_large');
      }
    }
    return http.Response.bytes(out.takeBytes(), s.statusCode,
        headers: s.headers);
  }
}
