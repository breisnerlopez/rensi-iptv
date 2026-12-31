import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/m3u/m3u_player_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';

/// Algo que otra app pide abrir. Llega en un Intent: puede traer cualquier cosa.
@immutable
class OpenWithRequest {
  const OpenWithRequest(this.uri, {this.mime, this.name});

  final Uri uri;
  final String? mime, name;

  static OpenWithRequest? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['uri'];
    if (text is! String || text.length > 8192) return null;
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !const {'content', 'file', 'http', 'https'}.contains(uri.scheme)) {
      return null;
    }
    final mime = raw['mime'], name = raw['name'];
    return OpenWithRequest(uri,
        mime: mime is String ? mime.toLowerCase() : null,
        name: name is String && name.trim().isNotEmpty ? name.trim() : null);
  }

  bool get isRemote => uri.scheme == 'http' || uri.scheme == 'https';

  static final RegExp _playlist = RegExp(r'\.m3u8?$', caseSensitive: false);

  /// Puede ser una lista de canales. Un `.m3u8` también puede ser UN vídeo en
  /// HLS: eso solo lo dice su contenido ([isHls]).
  bool get maybePlaylist =>
      (mime?.contains('mpegurl') ?? false) ||
      _playlist.hasMatch(uri.path) ||
      _playlist.hasMatch(name ?? '');

  /// Nombre a la vista, sin extensión.
  String get title {
    final last = name ?? uri.pathSegments.lastOrNull ?? '';
    if (last.isEmpty) return uri.host;
    final dot = last.lastIndexOf('.');
    return dot > 0 ? last.substring(0, dot) : last;
  }

  /// ¿Es un vídeo HLS y no una lista de canales?
  static bool isHls(List<int> bytes) {
    final head = utf8.decode(bytes.take(4096).toList(), allowMalformed: true);
    return head.contains('#EXT-X-');
  }
}

/// «Abrir con Rensi» (ver OpenWith.kt): una lista va al alta de fuentes con el
/// archivo ya puesto; un vídeo se reproduce. Fuera de Android no hace nada.
class OpenWithService {
  OpenWithService._();
  static final OpenWithService instance = OpenWithService._();

  @visibleForTesting
  static const channel = MethodChannel('info.breisner.rensi.iptv/openwith');

  /// Lo que se espera al Inicio. Pasado esto se abre igual: quien aún no tiene
  /// ninguna lista no va a tener Inicio, y su `.m3u` es justo la primera.
  static const Duration homeWait = Duration(seconds: 4);

  static const String _playlistId = '__open_with__';

  /// Los tests ponen aquí su propio reproductor.
  @visibleForTesting
  static Widget Function(ContentItem item) playerBuilder =
      (item) => M3uPlayerScreen(contentItem: item);

  bool _started = false;

  Future<void> start() async {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _receive(call.arguments);
    });
    // El motor sobrevive a la actividad: un relanzamiento entra en este mismo
    // isolate y [start] no vuelve a correr.
    AppLifecycleListener(onResume: () => unawaited(_take()));
    await _take();
  }

  Future<void> _take() async {
    try {
      _receive(await channel.invokeMethod<Object?>('take'));
    } catch (_) {
      // Sin lado nativo (otra plataforma, pruebas).
    }
  }

  void _receive(Object? raw) {
    final request = OpenWithRequest.tryParse(raw);
    if (request != null) unawaited(open(request));
  }

  @visibleForTesting
  Future<void> open(OpenWithRequest request) async {
    await _homeReady();
    Uint8List? bytes;
    var playlist = request.maybePlaylist;
    if (playlist && request.isRemote) {
      // Un `.m3u` remoto es una lista salvo que diga lo contrario; de un
      // `.m3u8` que no contesta, lo probable es que sea un vídeo.
      final head = await _head(request.uri);
      playlist = head == null
          ? !request.uri.path.toLowerCase().endsWith('.m3u8')
          : !OpenWithRequest.isHls(head);
    } else if (playlist) {
      bytes = await _read(request.uri);
      if (bytes == null) return _failed();
      playlist = !OpenWithRequest.isHls(bytes);
    }
    // Cierra antes lo que haya encima: el vídeo seguiría sonando debajo.
    if (TvHomeService.instance.homeReady.value) {
      await TvHomeService.instance.backToHome();
    }
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    if (playlist) {
      await navigator.push(MaterialPageRoute<void>(
        builder: (_) => NewM3uPlaylistScreen(
          initialUrl: bytes == null ? request.uri.toString() : null,
          initialFileName: bytes == null ? null : request.name ?? request.title,
          initialFileBytes: bytes,
        ),
      ));
      return;
    }
    await _play(navigator, request);
  }

  /// Igual que una descarga: hace falta una lista «M3U» activa para que la
  /// dirección se use tal cual, y al volver se repone la de verdad.
  Future<void> _play(NavigatorState navigator, OpenWithRequest request) async {
    final saved = AppState.currentPlaylist;
    final own = Playlist(
      id: _playlistId,
      name: request.title,
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    AppState.currentPlaylist = own;
    final url = request.uri.toString();
    final item = ContentItem(
      url,
      request.title,
      '',
      ContentType.vod,
      // No se guarda en «Seguir viendo»: el permiso para leer el archivo caduca
      // al cerrar la app.
      isCatchup: true,
      m3uItem: M3uItem(
        id: url,
        playlistId: _playlistId,
        url: url,
        contentType: ContentType.vod,
        name: request.title,
      ),
    );
    try {
      await navigator.push(
          MaterialPageRoute<void>(builder: (_) => playerBuilder(item)));
    } finally {
      if (identical(AppState.currentPlaylist, own)) {
        AppState.currentPlaylist = saved;
      }
    }
  }

  Future<void> _homeReady() async {
    final ready = TvHomeService.instance.homeReady;
    if (ready.value) return;
    final done = Completer<void>();
    void check() {
      if (ready.value && !done.isCompleted) done.complete();
    }

    ready.addListener(check);
    await done.future.timeout(homeWait, onTimeout: () {});
    ready.removeListener(check);
  }

  Future<Uint8List?> _read(Uri uri) async {
    try {
      return await channel.invokeMethod<Uint8List>('read', uri.toString());
    } catch (_) {
      return null;
    }
  }

  /// El principio del archivo, sin bajarlo entero.
  Future<List<int>?> _head(Uri uri) async {
    final client = http.Client();
    try {
      return await () async {
        final response = await client.send(http.Request('GET', uri));
        if (response.statusCode >= 400) return null;
        final head = <int>[];
        await for (final chunk in response.stream) {
          head.addAll(chunk);
          if (head.length >= 4096) break;
        }
        return head;
      }()
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  Future<void> _failed() async {
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    await showRensiDialog<void>(context,
        title: context.loc.mov_open_failed,
        actions: [RensiDialogAction(label: context.loc.dis_close, value: null)]);
  }
}
