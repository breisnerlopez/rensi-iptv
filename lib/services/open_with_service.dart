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
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_player_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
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
    final web = uri.scheme.startsWith('http');
    if (web && uri.host.isEmpty) return null;
    if (uri.scheme == 'file' && !_isShared(uri)) return null;
    final mime = raw['mime'], name = raw['name'];
    return OpenWithRequest(uri,
        mime: mime is String ? mime.toLowerCase() : null,
        name: name is String && name.trim().isNotEmpty ? name.trim() : null);
  }

  /// Solo el almacenamiento compartido; nunca el privado de la app. La ruta
  /// real (enlaces simbólicos) la comprueba OpenWith.kt.
  static bool _isShared(Uri uri) {
    try {
      final path =
          Uri.decodeComponent(uri.path).replaceAll(RegExp('/+'), '/');
      return uri.host.isEmpty &&
          // Almacenamiento adoptado: lleva dentro datos privados de las apps.
          !path.toLowerCase().startsWith('/mnt/expand/') &&
          !path.split('/').contains('..') &&
          const ['/storage/', '/sdcard/', '/mnt/'].any(path.startsWith);
    } catch (_) {
      return false;
    }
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

  /// A quién se va a conectar: sin usuario, contraseña ni ruta.
  String get host => uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;

  static final RegExp _invisible =
      RegExp(r'[\s\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]+');

  /// [title] para el aviso: lo elige quien manda el archivo, así que ni saltos
  /// de línea ni cambios de sentido con los que imitar el texto de la app.
  String get safeTitle {
    final clean = title.replaceAll(_invisible, ' ').trim().characters;
    return clean.length > 60 ? '${clean.take(60)}…' : '$clean';
  }

  /// Por la dirección ya se sabe que es una lista: no hace falta mirarla.
  bool get isSurePlaylist => uri.path.toLowerCase().endsWith('.m3u');

  /// ¿Es un vídeo HLS y no una lista de canales?
  static bool isHls(List<int> bytes) {
    final head = utf8.decode(bytes.take(4096).toList(), allowMalformed: true);
    return head.contains('#EXT-X-');
  }
}

/// «Abrir con Rensi» (ver OpenWith.kt): una lista va al alta de fuentes con el
/// archivo ya puesto; un vídeo se reproduce. Fuera de Android no hace nada.
///
/// Cualquier app o página web puede provocarlo: sin el PIN de la app (si lo
/// tiene) y un «sí» del usuario no se lee, ni se pide a la red, ni suena nada.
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

  /// Manda la última petición: las anteriores se abandonan.
  int _turn = 0;

  /// La pregunta que está en pantalla.
  Route<Object?>? _question;

  @visibleForTesting
  Future<void> open(OpenWithRequest request) async {
    final turn = ++_turn;
    if (_question case final old?) {
      _question = null;
      if (old.isActive) old.navigator?.removeRoute(old);
    }
    await _homeReady();
    // Al terminar, la carga inicial vacía el navegador: se llevaría la pregunta.
    if (_loading) {
      while (_loading && turn == _turn) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (turn == _turn) await _homeReady();
    }
    if (turn != _turn || !await _unlocked()) return;
    if (turn != _turn || !await _confirm(request) || turn != _turn) return;

    Uint8List? bytes;
    var playlist = request.maybePlaylist;
    if (playlist && request.isRemote) {
      if (!request.isSurePlaylist) {
        // De un `.m3u8` que no contesta, lo probable es que sea un vídeo.
        final head = await _head(request.uri);
        playlist = head == null
            ? !request.uri.path.toLowerCase().endsWith('.m3u8')
            : !OpenWithRequest.isHls(head);
      }
    } else if (playlist) {
      bytes = await _read(request.uri);
      if (bytes == null) return _failed();
      playlist = !OpenWithRequest.isHls(bytes);
    }
    // Pudo bloquearse, o llegar otra petición, mientras se miraba el archivo.
    if (!await _unlocked() || turn != _turn) return;
    // Cierra antes lo que haya encima: el vídeo seguiría sonando debajo.
    if (TvHomeService.instance.homeReady.value) {
      await TvHomeService.instance.backToHome();
    }
    final navigator = appNavigatorKey.currentState;
    if (navigator == null || AppLock.locked.value) return;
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

  /// Pregunta al bloqueo directamente, sin nada que alguien deba conectar, y
  /// ante la duda no abre.
  static Future<bool> _unlocked() async {
    try {
      return await AppLock.opened();
    } catch (_) {
      return false;
    }
  }

  /// El foco empieza en Cancelar: una pulsación de más no abre nada.
  Future<bool> _confirm(OpenWithRequest request) async {
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    final loc = context.loc;
    final name = request.safeTitle;
    Route<Object?>? mine;
    final yes = await showRensiDialog<bool>(
      context,
      title: loc.mov_open_title,
      message: [
        if (request.isRemote) loc.mov_open_host(request.host),
        if (!request.maybePlaylist)
          loc.mov_open_play(name)
        else if (request.isRemote && request.isSurePlaylist)
          loc.mov_open_add(name)
        else
          loc.mov_open_either(name),
      ].join('\n'),
      content: Builder(builder: (context) {
        mine = _question = ModalRoute.of(context);
        return const SizedBox.shrink();
      }),
      actions: [
        RensiDialogAction(
            label: loc.dis_cancel, value: false, autofocus: true),
        RensiDialogAction(label: loc.mov_open_confirm, value: true),
      ],
    );
    if (identical(_question, mine)) _question = null;
    return yes ?? false;
  }

  /// ¿Está en pantalla la carga inicial de una lista?
  bool get _loading {
    var found = false;
    void visit(Element element) {
      if (found) return;
      final widget = element.widget;
      found = widget is M3uDataLoaderScreen ||
          widget is XtreamCodeDataLoaderScreen;
      if (!found) element.visitChildren(visit);
    }

    appNavigatorKey.currentContext?.visitChildElements(visit);
    return found;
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
