import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';

/// Lo que se pide desde fuera de la app: `rensi://search?q=…` (buscar) o
/// `rensi://search?p=…&t=…&id=…` (abrir un título elegido en la búsqueda del
/// sistema). Llega en un Intent que puede mandar cualquier app: se valida.
@immutable
class AssistantLink {
  const AssistantLink.query(String this.query)
      : playlistId = null,
        type = null,
        id = null;

  const AssistantLink.title(
      String this.playlistId, ContentType this.type, String this.id)
      : query = null;

  final String? query, playlistId, id;
  final ContentType? type;

  static const _types = {
    'live': ContentType.liveStream,
    'movie': ContentType.vod,
    'series': ContentType.series,
  };

  static AssistantLink? tryParse(String? raw) {
    if (raw == null || raw.length > 2048) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'rensi' || uri.host != 'search') {
      return null;
    }
    final Map<String, String> q;
    try {
      q = uri.queryParameters;
    } catch (_) {
      return null; // Escapes mal formados.
    }
    final p = q['p'] ?? '', id = q['id'] ?? '', type = _types[q['t']];
    if (p.isNotEmpty && id.isNotEmpty && type != null) {
      return AssistantLink.title(p, type, id);
    }
    final text = VoiceSearchService.cleanDictation(q['q'] ?? '');
    return text.isEmpty ? null : AssistantLink.query(text);
  }
}

/// Atiende las búsquedas del Asistente y de Google TV (ver AssistantSearch.kt).
/// En otras plataformas no hace nada.
class AssistantSearchService {
  AssistantSearchService._();
  static final AssistantSearchService instance = AssistantSearchService._();

  @visibleForTesting
  static const channel = MethodChannel('info.breisner.rensi.iptv/search');

  bool _started = false;
  AssistantLink? _pending;

  Future<void> start() async {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _receive(call.arguments as String?);
    });
    // Con la app recién abierta aún no hay Inicio: se espera a que lo haya.
    TvHomeService.instance.homeReady.addListener(_flush);
    // El motor de Flutter sobrevive a la actividad: un relanzamiento entra en
    // este mismo isolate y [start] no vuelve a correr.
    WidgetsBinding.instance.addObserver(_Resumed(_take));
    await _take();
  }

  Future<void> _take() async {
    try {
      _receive(await channel.invokeMethod<String>('take'));
    } catch (_) {
      // Sin lado nativo (otra plataforma, pruebas).
    }
  }

  void _receive(String? raw) {
    final link = AssistantLink.tryParse(raw);
    if (link == null) return;
    _pending = link;
    _flush();
  }

  void _flush() {
    final link = _pending;
    if (link == null || !TvHomeService.instance.homeReady.value) return;
    _pending = null;
    // Inicio puede avisar en mitad de su construcción.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_open(link)));
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _open(AssistantLink link) async {
    // Con la app cerrada con PIN espera a que se dé.
    if (!await AppLock.opened()) return;
    final query = link.query;
    if (query != null) {
      // Con Buscar abierto se escribe ahí; no se apila otro.
      if (voiceSearchService.searchOnTop?.call() == true) {
        voiceSearchService.inject(query);
        return;
      }
      await TvHomeService.instance.backToHome();
      await appNavigatorKey.currentState?.push(MaterialPageRoute<void>(
        builder: (context) => SearchRedesign(
          initialQuery: query,
          onOpen: (item) => navigateByContentType(context, item),
        ),
      ));
      return;
    }
    await _openTitle(link);
  }

  Future<void> _openTitle(AssistantLink link) async {
    final Playlist? origin = (await PlaylistService.getPlaylists())
        .where((p) => p.id == link.playlistId)
        .firstOrNull;
    if (origin == null) return;
    // El reproductor se cierra antes: el vídeo seguiría sonando debajo.
    await TvHomeService.instance.backToHome();
    final match =
        await SearchRepository.instance.find(origin, link.type!, link.id!);
    final context = appNavigatorKey.currentContext;
    if (match == null || context == null || !context.mounted) return;
    // Como en Buscar: abrir algo de otra lista no cambia la activa.
    final service = GlobalSearchService();
    final active = AppState.currentPlaylist;
    service.openLocalMatch(match);
    await navigateByContentType(context, match.content);
    if (active != null &&
        active.id != origin.id &&
        AppState.currentPlaylist?.id == origin.id) {
      service.repointTo(active);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _started = false;
    _pending = null;
    TvHomeService.instance.homeReady.removeListener(_flush);
  }
}

class _Resumed with WidgetsBindingObserver {
  _Resumed(this.onResumed);
  final Future<void> Function() onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(onResumed());
  }
}
