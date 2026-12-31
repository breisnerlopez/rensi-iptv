import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Downloads an external XMLTV guide and stores it as the playlist's full EPG.
/// Best-effort and degradation-friendly: any failure (no URL, network, bad XML)
/// throws a typed [EpgRefreshException] the caller can surface, and never leaves
/// a half-written guide.
class EpgRefreshException implements Exception {
  /// 'no_url' | 'http' | 'parse' | 'network' | 'too_large' | 'cancelled'
  final String code;
  final String? detail;
  EpgRefreshException(this.code, [this.detail]);
  @override
  String toString() => 'EpgRefreshException($code)';
}

/// Qué está haciendo la actualización, para pintarlo.
class EpgRefreshState {
  const EpgRefreshState({this.sourceId, this.progress, this.automatic = false});
  static const idle = EpgRefreshState();

  /// Fuente en curso, o null si no hay ninguna.
  final String? sourceId;
  final EpgIngestProgress? progress;
  final bool automatic;
  bool get running => sourceId != null;
}

/// Mantiene al día la guía guardada: decide QUÉ fuente toca y CUÁNDO, y lanza la
/// ingesta en su isolate. Una sola a la vez en toda la app.
class EpgRefreshService {
  EpgRefreshService(
    this._db, {
    EpgRepository? repository,
    Future<Playlist?> Function(String id)? playlistById,
    bool Function()? isPlaying,
  })  : _repo = repository ?? EpgRepository.instance,
        _playlistById = playlistById ?? PlaylistService.getPlaylistById,
        _isPlaying = isPlaying ?? (() => PlayerState.isPlayerActive);

  static EpgRefreshService? _instance;
  static EpgRefreshService get instance =>
      _instance ??= EpgRefreshService(getIt<AppDatabase>());

  final AppDatabase _db;
  final EpgRepository _repo;

  /// Lista CON credenciales (la guía del panel las lleva en la URL).
  final Future<Playlist?> Function(String id) _playlistById;
  final bool Function() _isPlaying;

  static final ValueNotifier<EpgRefreshState> state =
      ValueNotifier(EpgRefreshState.idle);
  static EpgIngestJob? _job;
  static Future<void> _tail = Future.value();
  static int _generation = 0;

  // --- API de siempre -----------------------------------------------------------------

  /// Fetch [xmltvUrl], parse it (off the UI isolate), and replace its guide.
  /// Returns the number of programmes stored.
  ///
  /// Es la entrada del ajuste «URL de guía XMLTV»: una guía para todas las
  /// listas.
  Future<int> refreshFromXmltv(String xmltvUrl, String playlistId) async {
    final url = xmltvUrl.trim();
    if (!EpgSettings.isValidUrl(url)) throw EpgRefreshException('no_url');
    if (await UserPreferences.getXmltvUrl() != url) {
      await UserPreferences.setXmltvUrl(url);
    }
    final all = await sources();
    final main = all.firstWhere((s) => s.id == EpgSourceConfig.mainId);
    if (!main.enabled) await updateSource(main.copyWith(enabled: true));
    final r = await refreshSource(main.copyWith(enabled: true));
    return r.programmes;
  }

  // --- Fuentes --------------------------------------------------------------------------

  Future<List<EpgSourceConfig>> sources() async =>
      EpgSettings.sources(await _db.getAllPlaylists());

  Future<EpgSourceConfig?> addSource(String url,
          {String name = '', String? playlistId}) async =>
      EpgSettings.add(await _db.getAllPlaylists(), url,
          name: name, playlistId: playlistId);

  /// Cambia el desfase, el nombre o el estado de una fuente. Efecto inmediato:
  /// no hace falta volver a descargarla.
  Future<void> updateSource(EpgSourceConfig source) async {
    await EpgSettings.update(await _db.getAllPlaylists(), source);
    await relinkAll(only: source.playlistId);
  }

  Future<void> removeSource(String sourceId) async {
    await cancel();
    await EpgSettings.remove(await _db.getAllPlaylists(), sourceId);
    await _repo.removeSource(sourceId);
    await relinkAll();
  }

  // --- Correspondencia --------------------------------------------------------------------

  static final Map<String, int> _linked = {};

  /// Rehace la correspondencia de [playlist] si sus canales han cambiado desde
  /// la última vez. Barato: se llama al abrir la guía.
  Future<void> ensureLinked(Playlist playlist,
      [List<EpgChannelRef>? channels]) async {
    final list = channels ??
        await EpgChannels(_db).load(playlist.id, playlist.type);
    var h = list.length;
    for (final c in list) {
      h = 0x1FFFFFFF & (h * 31 + c.key.hashCode ^ c.guideId.hashCode);
    }
    if (_linked[playlist.id] == h) return;
    await _relink(playlist, list);
    _linked[playlist.id] = h;
  }

  Future<int> _relink(Playlist playlist, List<EpgChannelRef> channels) async =>
      _repo.relink(
        playlist.id,
        channels,
        sources: await sources(),
        manual: await EpgSettings.manual(playlist.id),
      );

  Future<void> relinkAll({String? only}) async {
    for (final p in await _db.getAllPlaylists()) {
      if (only != null && p.id != only) continue;
      await _relink(p, await EpgChannels(_db).load(p.id, p.type));
    }
  }

  /// Asigna a mano el canal [guide] de la guía ('' = sin guía; null = volver a
  /// lo automático). Si ese canal no se había guardado porque nadie lo usaba,
  /// vuelve a pedir su fuente.
  Future<void> assign(Playlist playlist, EpgChannelRef channel,
      EpgGuideChannel? guide,
      {bool none = false}) async {
    await EpgSettings.setManual(
        playlist.id, channel.key, none ? '' : guide?.guideId);
    await _relink(
        playlist, await EpgChannels(_db).load(playlist.id, playlist.type));
    if (guide == null || await _repo.hasProgrammes(guide.rowId)) return;
    final source =
        (await sources()).where((s) => s.id == guide.sourceKey).firstOrNull;
    if (source != null) await refreshSource(source);
  }

  // --- Actualizar ---------------------------------------------------------------------------

  /// Mínimo entre dos intentos automáticos de la misma fuente: tras un fallo y
  /// tras una cancelación (alguien se puso a ver algo).
  static const Duration afterFailure = Duration(hours: 1);
  static const Duration afterCancel = Duration(minutes: 10);

  /// ¿Toca pedir esta fuente sin que nadie lo haya pedido?
  @visibleForTesting
  static bool isDue(EpgSourceStatus? s, DateTime now, int everyHours) {
    if (everyHours <= 0) return false;
    if (s == null) return true;
    if (s.retryAfter?.isAfter(now) ?? false) return false;
    final tried = s.lastAttempt;
    if (tried != null) {
      final wait = s.error != null ? afterFailure : afterCancel;
      // Un reloj que retrocede no puede dejar la guía parada.
      final since = now.difference(tried);
      if (!since.isNegative && since < wait) return false;
    }
    final ok = s.lastSuccess;
    if (ok == null) return true;
    final age = now.difference(ok);
    if (age.isNegative || age >= Duration(hours: everyHours)) return true;
    // Se bajó antes de que hubiera canales con que emparejarla.
    return s.matched == 0 && s.channels > 0 && age >= afterFailure;
  }

  /// Actualiza lo que toque para [playlist]. No hace nada durante la
  /// reproducción. Nunca lanza: el resultado queda en el estado de la fuente.
  Future<void> refreshDue(Playlist playlist) async {
    if (_isPlaying() || state.value.running) return;
    final hours = await UserPreferences.getEpgAutoRefreshHours();
    if (hours <= 0) return;
    final status = {for (final s in await _repo.statuses()) s.sourceId: s};
    for (final s in await sources()) {
      if (!s.enabled || !s.servesPlaylist(playlist.id)) continue;
      if (_isPlaying()) return;
      if (!isDue(status[s.id], DateTime.now(), hours)) continue;
      try {
        await refreshSource(s, automatic: true);
      } on EpgRefreshException catch (e) {
        if (e.code == 'cancelled') return;
      }
    }
  }

  /// Actualiza ahora todas las fuentes activas de [playlist]. Devuelve los
  /// programas guardados; lanza el último fallo si TODAS fallaron.
  Future<int> refreshAll(Playlist playlist) async {
    var total = 0, ok = 0;
    EpgRefreshException? last;
    for (final s in await sources()) {
      if (!s.enabled || !s.servesPlaylist(playlist.id)) continue;
      try {
        total += (await refreshSource(s)).programmes;
        ok++;
      } on EpgRefreshException catch (e) {
        if (e.code == 'cancelled') rethrow;
        last = e;
      }
    }
    if (ok == 0) throw last ?? EpgRefreshException('no_url');
    return total;
  }

  /// Descarga una fuente. Las peticiones se encolan: nunca hay dos a la vez.
  Future<EpgIngestResult> refreshSource(EpgSourceConfig source,
      {bool automatic = false}) {
    final generation = _generation;
    final done = _tail.then((_) {
      if (generation != _generation) throw EpgRefreshException('cancelled');
      return _refresh(source, automatic);
    });
    _tail = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<EpgIngestResult> _refresh(
      EpgSourceConfig source, bool automatic) async {
    final generation = _generation;
    state.value = EpgRefreshState(sourceId: source.id, automatic: automatic);
    Timer? guard;
    try {
      final url = await _urlOf(source);
      final playlists = [
        for (final p in await _db.getAllPlaylists())
          if (source.servesPlaylist(p.id)) p,
      ];
      final channels = EpgChannels(_db);
      final request = EpgIngestRequest(
        databasePath: await _repo.databasePath(),
        source: source,
        url: url,
        sources: await sources(),
        playlists: [
          for (final p in playlists)
            EpgIngestPlaylist(p.id, await channels.load(p.id, p.type),
                await EpgSettings.manual(p.id)),
        ],
        retentionDays: await UserPreferences.getEpgRetentionDays(),
        futureDays: await UserPreferences.getEpgFutureDays(),
        language: await UserPreferences.getLocale(),
        setup: _repo.setup,
      );
      // La base se crea y se prepara en el isolate de consultas.
      await _repo.statuses();
      if (generation != _generation) throw EpgRefreshException('cancelled');

      final job = _job = EpgIngestJob.start(request);
      job.progress.listen((p) => state.value = EpgRefreshState(
          sourceId: source.id, progress: p, automatic: automatic));
      if (automatic) {
        // Nunca durante la reproducción: descargar y escribir compite con el
        // vídeo por la red y por una memoria que en la TV no sobra.
        guard = Timer.periodic(const Duration(seconds: 2), (_) {
          if (_isPlaying()) job.cancel();
        });
      }
      final result = await job.result;
      // Las filas de versiones anteriores ya no las lee nadie.
      for (final p in playlists) {
        await _db.deleteEpgByPlaylistId(p.id);
      }
      _repo.notifyChanged();
      return result;
    } on EpgIngestException catch (e) {
      throw EpgRefreshException(e.code, e.detail);
    } finally {
      guard?.cancel();
      _job = null;
      state.value = EpgRefreshState.idle;
    }
  }

  Future<String> _urlOf(EpgSourceConfig source) async {
    if (!source.isPanel) return source.url;
    final p = await _playlistById(source.playlistId ?? '');
    final base = p?.url ?? '';
    if (p == null || base.isEmpty) throw EpgRefreshException('no_url');
    return Uri.parse('$base/xmltv.php').replace(queryParameters: {
      'username': p.username ?? '',
      'password': p.password ?? '',
    }).toString();
  }

  /// Detiene la actualización en curso y las que esperan.
  Future<void> cancel() async {
    _generation++;
    _job?.cancel();
    await _tail;
  }

  /// «Limpiar guía»: borra lo descargado, no las fuentes ni las asignaciones.
  Future<void> clear() async {
    await cancel();
    await _repo.clear();
    _linked.clear();
  }

  // --- Programación -------------------------------------------------------------------------

  Timer? _ticker;
  Playlist? Function()? _active;

  /// Refresco programado: poco después de abrir la app y, con ella abierta,
  /// cada vez que toque. [active] da la lista en uso en cada momento.
  void startSchedule(Playlist? Function() active,
      {Duration initialDelay = const Duration(seconds: 20),
      Duration every = const Duration(minutes: 5)}) {
    _active = active;
    _ticker?.cancel();
    void check() {
      final p = _active?.call();
      if (p != null) {
        unawaited(refreshDue(p).catchError((Object _) {}));
      }
    }

    _ticker = Timer(initialDelay, () {
      check();
      _ticker = Timer.periodic(every, (_) => check());
    });
  }

  void stopSchedule() {
    _ticker?.cancel();
    _ticker = null;
  }
}
