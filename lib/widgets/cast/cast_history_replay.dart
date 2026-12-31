// Lo que los teléfonos enviaron a esta TV y no está en ninguna lista suya:
// particiones `__cast__…` del historial. En 2.23.0 era la portada de la TV.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../l10n/localization_extension.dart';
import '../../models/api_configuration_model.dart';
import '../../models/content_type.dart';
import '../../models/m3u_item.dart';
import '../../models/playlist_content_model.dart';
import '../../models/playlist_model.dart';
import '../../models/watch_history.dart';
import '../../repositories/iptv_repository.dart';
import '../../repositories/m3u_repository.dart';
import '../../services/app_state.dart';
import '../../services/cast/cast_player_bridge.dart';
import '../../services/cast/standalone_series_queue.dart';
import '../../services/cast/standalone_url_builder.dart';
import '../../services/cast/tv_standalone_creds_service.dart';
import '../../services/event_bus.dart';
import '../../services/watch_history_service.dart';
import '../../utils/resume_position.dart';
import '../player_widget.dart';

const _castPlaylistId = '__cast__';

/// Lo enviado, lo último primero; de cada serie, solo el último episodio.
class CastHistoryStore extends ChangeNotifier {
  CastHistoryStore() {
    for (final event in ['tv_history_changed', 'history_changed']) {
      _subs.add(EventBus().on<Object?>(event).listen((_) => load()));
    }
  }

  static const _max = 40;
  final _subs = <StreamSubscription<Object?>>[];
  List<WatchHistory> _items = const [];
  bool _disposed = false;

  List<WatchHistory> get items => _items;

  Future<void> load() async {
    try {
      final rows = await WatchHistoryService().getCastHistoryAll();
      final seen = <String>{};
      final next = [
        for (final h in rows)
          // Sin título llegó de una sincronización que no pudo resolverlo.
          if (h.title.trim().isNotEmpty &&
              seen.add('${h.playlistId} ${h.seriesId ?? h.streamId}'))
            h,
      ];
      if (_disposed) return;
      _items = next.take(_max).toList();
      notifyListeners();
    } catch (_) {
      // Se queda lo que hubiera: no es motivo para romper el Inicio.
    }
  }

  Future<void> remove(WatchHistory h) async {
    await WatchHistoryService().deleteWatchHistory(h.playlistId, h.streamId);
    await load();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}

/// Resuelve la URL de stream Xtream STANDALONE de una fila de historial
/// `__cast__`, o null cuando la fila no puede reconstruirse en la TV sola —en
/// cuyo caso el llamador ([_TvReceiverHomeState._standaloneItemFor]) cae al
/// lookup M3U y su hint "reenvía desde el móvil".
///
/// Devuelve null (→ fallback) cuando: no hay `providerId` (fila de cast normal
/// o anterior a feature H), el contentType no es VOD/series (creds+streamId no
/// reconstruye live/M3U), no hay credenciales guardadas para ese `providerId`
/// (consentimiento nunca dado o revocado), O la lectura de secure storage
/// LANZA. Ese último caso es la razón del try/catch: `TvStandaloneCredsService
/// .load` hace 3 lecturas de flutter_secure_storage y puede fallar al descifrar
/// (cambio de keystore / restore de backup); sin capturarlo, el tap quedaría
/// MUDO (sin player y sin snackbar) en vez del fallback que promete el
/// contrato. Tratamos cualquier fallo como "sin credenciales" → mismo hint.
///
/// Expuesto `@visibleForTesting` para que el test ejerza esta MISMA lógica de
/// selección de rama (no una copia). La URL lleva user/pass en el path y NUNCA
/// se loguea (disciplina de scrubbing).
@visibleForTesting
Future<String?> standaloneUrlForHistory(WatchHistory history) async {
  final providerId = history.providerId;
  if (providerId == null) return null;
  // Xtream VOD/series only — buildStandaloneUrl lanza en live, y las filas
  // live/M3U no se reconstruyen desde creds+streamId.
  final type = history.contentType;
  if (type != ContentType.vod && type != ContentType.series) return null;
  try {
    final creds = await TvStandaloneCredsService.load(providerId);
    if (creds == null) return null;
    return buildStandaloneUrl(
      serverUrl: creds.url,
      username: creds.user,
      password: creds.pass,
      streamId: history.streamId,
      ext: history.containerExtension,
      contentType: type,
    );
  } catch (_) {
    // Fallo de secure storage → tratar como "sin credenciales" (fallback),
    // nunca dejar el tap mudo. No se loguea la excepción para no arriesgar
    // filtrar nada del path con credenciales.
    return null;
  }
}

/// Vuelve a reproducir en la TV, sin el teléfono, algo que se envió.
abstract final class CastHistoryReplay {
  // `AppState.currentPlaylist` se cambia y se repone: dos a la vez dejarían
  // puesta la lista equivocada.
  static bool _replaying = false;

  /// Rebuilds a playable [ContentItem] from a history row and pushes the
  /// player, mirroring `TvReceiverHost._play`: the active playlist is
  /// temporarily swapped for an M3U-typed one scoped to the row's own
  /// playlistId, so `ContentItem`'s constructor resolves `url` from the
  /// [M3uItem] instead of trying to build an Xtream media URL, and is
  /// restored once the player is dismissed.
  ///
  /// Two ways a row becomes playable, tried in order:
  ///
  /// 1. **Standalone (feature H, phase 4):** a `__cast__` row that the phone
  ///    authorized for standalone playback carries a `providerId` +
  ///    `containerExtension`. With those, plus the Xtream credentials the TV
  ///    persisted under that `providerId` ([TvStandaloneCredsService]), the
  ///    stream URL is rebuilt on-device ([buildStandaloneUrl]) and played at
  ///    the saved resume position — no phone needed. See [_standaloneItemFor].
  ///
  /// 2. **Local catalogue (M3U):** any other row is looked up in the local
  ///    M3U catalogue. An Xtream row only stores an id, and turning that back
  ///    into a playable stream needs the movie/episode's own catalogue record
  ///    — out of reach from `WatchHistory` alone. When the lookup misses (the
  ///    common case for a plain `__cast__` row that predates the feature or
  ///    whose consent was revoked), the tile falls back to a "reenvía desde el
  ///    móvil" hint instead of crashing.
  static Future<void> play(BuildContext context, WatchHistory history,
      {void Function(bool busy)? onBusy}) async {
    if (_replaying) return;
    _replaying = true;
    final restore = AppState.currentPlaylist;
    // El reproductor del receptor no se pausa solo al pulsar INICIO: con un
    // teléfono al mando lo hace la sesión, y aquí no la hay.
    final hidden = AppLifecycleListener(
        onPause: () => CastPlayerBridge.current.value?.player.pause());
    try {
      AppState.currentPlaylist = Playlist(
        id: history.playlistId,
        name: 'Rensi TV',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026, 1, 1),
      );

      // Feature H — intento de replay STANDALONE antes del catálogo local: una
      // fila `__cast__` no tiene entrada M3U, así que sin esto el lookup
      // siempre fallaría y sólo mostraría el hint. Devuelve null cuando la fila
      // no es standalone (sin providerId / creds ausentes / no VOD-series) →
      // cae al lookup M3U y su fallback de siempre.
      final standalone = await _standaloneItemFor(history);
      if (standalone != null) {
        // Feature H (mejora) — AUTO-AVANCE STANDALONE DE SERIE: si esta fila es
        // un episodio de serie con seriesId, intentar resolver la lista COMPLETA
        // de episodios (desde las credenciales guardadas, por red) y montar una
        // cola multi-item para que media_kit encadene episodio→episodio (cruzando
        // temporadas) hasta el fin de la serie. Ante CUALQUIER fallo (sin creds,
        // red, timeout, respuesta vacía, episodio no encontrado) se cae al ITEM
        // ÚNICO — el replay standalone del episodio actual sigue funcionando.
        var queue = <ContentItem>[standalone];
        var startIndex = 0;
        onBusy?.call(true);
        ({List<ContentItem> queue, int index})? resolved;
        try {
          resolved = await _standaloneSeriesQueue(history);
        } finally {
          // Se apaga pase lo que pase (cola resuelta O caída al item único):
          // el spinner nunca debe sobrevivir a la espera que lo justifica.
          onBusy?.call(false);
        }
        if (resolved != null) {
          queue = resolved.queue;
          startIndex = resolved.index;
        }
        final current = queue[startIndex];
        if (!context.mounted) return;
        await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              backgroundColor: RensiColors.dark(amoled: true).bg,
              body: PlayerWidget(
                contentItem: current,
                queue: queue,
                // Reanudar en la posición guardada por el cast anterior (0 →
                // desde el principio). PlayerWidget trata este override como
                // AUTORITATIVO (ver su `_resumeMsFor`), y sólo aplica al episodio
                // ACTUAL: los siguientes de la cola arrancan en 0.
                castReceiver: true,
                startPositionMs: resumeStartMs(
                  history.watchDuration?.inMilliseconds ?? 0,
                  history.totalDuration?.inMilliseconds ?? 0,
                ),
                // Re-persistir providerId + containerExtension al guardar el
                // avance: el historial `__cast__` se upsertea por
                // (playlistId, streamId), así que sin esto el save de resume
                // sobrescribiría ambas columnas a null y rompería el próximo
                // replay standalone de la misma fila.
                standaloneProviderId: history.providerId,
              ),
            ),
          ),
        );
        return;
      }

      M3uItem? m3uItem;
      try {
        m3uItem = await M3uRepository().getM3uItemById(id: history.streamId);
      } catch (_) {
        m3uItem = null;
      }

      if (m3uItem == null) {
        if (context.mounted) {
          // Una fila de CASTEO no se puede reconstruir en la TV (no hay catálogo
          // local; llegó por LAN desde el móvil). En vez de un error, guiar al
          // usuario a reenviarla desde el móvil.
          // Feature H (fase 5) — las filas de casteo ahora están PARTICIONADAS
          // por dispositivo (`__cast__:<deviceId>`), no solo el `__cast__` plano;
          // `startsWith` (igual que la lectura del rail en _loadHistory) reconoce
          // ambas → el hint "reenvía desde el móvil" vuelve a mostrarse.
          final msg = history.playlistId.startsWith(_castPlaylistId)
              ? context.loc.tv_cast_replay_hint
              : context.loc.tv_replay_failed;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
        }
        return;
      }

      if (!context.mounted) return;

      final item = ContentItem(
        history.streamId,
        history.title,
        history.imagePath ?? '',
        history.contentType,
        m3uItem: m3uItem,
      );

      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: RensiColors.dark(amoled: true).bg,
            body: PlayerWidget(contentItem: item, queue: [item]),
          ),
        ),
      );
    } finally {
      hidden.dispose();
      AppState.currentPlaylist = restore;
      _replaying = false;
      EventBus().emit('tv_history_changed', null);
    }
  }

  /// Builds a playable standalone [ContentItem] for a `__cast__` row, or null
  /// when the row can't be reconstructed on the TV alone (→ caller falls back
  /// to the M3U lookup / hint).
  ///
  /// The branch-selection + URL rebuild live in the top-level
  /// [standaloneUrlForHistory] (guards, secure-storage `load` with its
  /// try/catch, `buildStandaloneUrl`) so the same real logic is unit-tested.
  /// Here we only wrap a resolved URL in an [M3uItem] so the [ContentItem]
  /// resolves its `url` to that exact string (the active playlist was already
  /// swapped to an M3U-typed one by [play]) — the same shape
  /// `TvReceiverHost._castItemFor` uses.
  static Future<ContentItem?> _standaloneItemFor(WatchHistory history) async {
    final url = await standaloneUrlForHistory(history);
    if (url == null) return null;
    final type = history.contentType;

    return ContentItem(
      history.streamId,
      history.title,
      history.imagePath ?? '',
      type,
      containerExtension: history.containerExtension,
      m3uItem: M3uItem(
        id: history.streamId,
        playlistId: _castPlaylistId,
        url: url,
        contentType: type,
        name: history.title,
      ),
    );
  }

  /// Timeout duro para la resolución de la cola de serie standalone (carga de
  /// credenciales + fetch de red de `get_series_info`). Igual disciplina que
  /// `_resolveStartPosition`/`_advanceStreamedSeriesFromDb`: una TV NUNCA debe
  /// quedarse colgada esperando una red lenta; si vence, se cae al item único.
  static const _seriesQueueTimeout = Duration(seconds: 12);

  /// Feature H (mejora) — resuelve la cola COMPLETA de episodios (ContentItems)
  /// para el auto-avance standalone de la serie de [history], o null cuando no
  /// aplica / falla (→ el llamador reproduce sólo el episodio actual).
  ///
  /// Sólo para filas de serie CON seriesId (persistido por el cast). La
  /// orquestación (creds + fetch de red + timeout + try/catch) vive en el seam
  /// inyectable [resolveStandaloneSeriesQueue] (`standalone_series_queue.dart`)
  /// — este método sólo conecta las dependencias REALES ([TvStandaloneCredsService
  /// .load] + [_fetchStandaloneEpisodes]) para que un test unitario pueda, en
  /// cambio, inyectar fakes y forzar cada camino de fallo (sin creds, timeout,
  /// episodios vacíos, excepción de red) sin montar este widget ni tocar la red.
  static Future<({List<ContentItem> queue, int index})?>
      _standaloneSeriesQueue(
    WatchHistory history,
  ) async {
    final providerId = history.providerId;
    final seriesId = history.seriesId;
    if (providerId == null ||
        seriesId == null ||
        seriesId.isEmpty ||
        history.contentType != ContentType.series) {
      return null;
    }
    return resolveStandaloneSeriesQueue(
      providerId: providerId,
      seriesId: seriesId,
      currentStreamId: history.streamId,
      playlistId: history.playlistId,
      fallbackImagePath: history.imagePath ?? '',
      timeout: _seriesQueueTimeout,
      loadCreds: TvStandaloneCredsService.load,
      fetchEpisodes: _fetchStandaloneEpisodes,
    );
  }

  /// [StandaloneEpisodesFetcher] real: arma un [IptvRepository] ad-hoc con las
  /// credenciales inyectadas (el proveedor de origen no es la playlist activa
  /// de la TV) y hace un fetch de RED (`getSeriesInfo(forceRefresh:true)` — la
  /// TV no tiene catálogo cacheado). `playlistId` es la partición `__cast__`
  /// de la fila (dónde `getSeriesInfo` lee/escribe los episodios en la BD).
  /// Null → serie no encontrada / sin episodios (el seam lo trata como
  /// "no aplica" y cae al item único).
  static Future<List<StandaloneEpisode>?> _fetchStandaloneEpisodes({
    required String url,
    required String user,
    required String pass,
    required String seriesId,
    required String playlistId,
  }) async {
    final repo = IptvRepository(
      ApiConfig(baseUrl: url, username: user, password: pass),
      playlistId,
    );
    final info = await repo.getSeriesInfo(seriesId, forceRefresh: true);
    if (info == null || info.episodes.isEmpty) return null;
    return [
      for (final e in info.episodes)
        StandaloneEpisode(
          episodeId: e.episodeId,
          containerExtension: e.containerExtension,
          title: e.title,
          imagePath: e.movieImage,
        ),
    ];
  }
}
