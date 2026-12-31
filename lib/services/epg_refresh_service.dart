import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Variable;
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
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Downloads an external XMLTV guide and stores it as the playlist's full EPG.
/// Best-effort and degradation-friendly: any failure (no URL, network, bad XML)
/// throws a typed [EpgRefreshException] the caller can surface, and never leaves
/// a half-written guide.
class EpgRefreshException implements Exception {
  /// 'no_url' | 'http' | 'parse' | 'network' | 'too_large' | 'empty' |
  /// 'storage' | 'cancelled'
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
    Future<bool> Function()? isUnmetered,
  })  : _repo = repository ?? EpgRepository.instance,
        _playlistById = playlistById ?? PlaylistService.getPlaylistById,
        _isPlaying = isPlaying ?? (() => PlayerState.isPlayerActive),
        _isUnmetered = isUnmetered ?? _onWifi;

  static EpgRefreshService? _instance;
  static EpgRefreshService get instance =>
      _instance ??= EpgRefreshService(getIt<AppDatabase>());

  final AppDatabase _db;
  final EpgRepository _repo;

  /// Lista CON credenciales (la guía del panel las lleva en la URL).
  final Future<Playlist?> Function(String id) _playlistById;
  final bool Function() _isPlaying;
  final Future<bool> Function() _isUnmetered;

  /// Wi-Fi o cable. Sin poder saberlo (o solo VPN), en la TV se da por buena y en
  /// el teléfono no: una guía pesa cientos de MB y nadie la ha pedido.
  static Future<bool> _onWifi() async {
    try {
      return unmetered(
          await Connectivity()
              .checkConnectivity()
              .timeout(const Duration(seconds: 2)),
          tv: ResponsiveHelper.isTelevisionDevice);
    } catch (_) {
      return ResponsiveHelper.isTelevisionDevice;
    }
  }

  @visibleForTesting
  static bool unmetered(List<ConnectivityResult> on, {required bool tv}) =>
      on.contains(ConnectivityResult.wifi) ||
      on.contains(ConnectivityResult.ethernet) ||
      (tv && !on.contains(ConnectivityResult.mobile));

  /// ¿Se puede bajar ahora sin que lo pidan?
  Future<bool> _networkAllows() async =>
      await UserPreferences.getEpgMobileData() || await _isUnmetered();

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

  final Map<String, int> _linked = {};

  /// Rehace la correspondencia de [playlist] si sus canales han cambiado desde
  /// la última vez. Barato: se llama al abrir la guía.
  Future<void> ensureLinked(Playlist playlist,
      [List<EpgChannelRef>? channels]) async {
    await migrateLegacy();
    final list = channels ??
        await EpgChannels(_db).load(playlist.id, playlist.type);
    // Fuentes y asignaciones cambian también al restaurar una copia.
    var h = Object.hash(
        list.length,
        jsonEncode([for (final s in await sources()) s.toJson()]),
        jsonEncode(await EpgSettings.manual(playlist.id)));
    for (final c in list) {
      h = 0x1FFFFFFF & (h * 31 + c.key.hashCode ^ c.guideId.hashCode);
    }
    if (_linked[playlist.id] == h) return;
    await _relink(playlist, list);
    _linked[playlist.id] = h;
  }

  Future<void>? _legacy;

  /// La primera vez tras actualizar la app, pasa a `epg.db` la guía que ya
  /// estaba bajada: se sigue viendo mientras llega la nueva, que queda pendiente
  /// de descargar. Las filas antiguas se borran tras el primer refresco bueno.
  Future<void> migrateLegacy() => _legacy ??= _migrateLegacy().catchError(
      (Object _) => _legacy = null); // se reintenta en la próxima ocasión

  Future<void> _migrateLegacy() async {
    // Solo la URL única de antes escribía en esa tabla.
    if ((await UserPreferences.getXmltvUrl()).trim().isEmpty) return;
    final since = DateTime.now().subtract(const Duration(days: 1));
    var last = 0;
    final done = await _repo.importLegacy(EpgSourceConfig.mainId, () async {
      final rows = await _db.customSelect(
        'SELECT rowid AS r, channel_id, start, stop, title, description '
        'FROM epg_programs WHERE rowid > ? AND stop > ? '
        'ORDER BY rowid LIMIT 4000',
        variables: [Variable<int>(last), Variable<DateTime>(since)],
      ).get();
      if (rows.isNotEmpty) last = rows.last.read<int>('r');
      return [
        for (final r in rows)
          (
            r.read<String>('channel_id'),
            epgSeconds(r.read<DateTime>('start')),
            epgSeconds(r.read<DateTime>('stop')),
            r.read<String>('title'),
            r.readNullable<String>('description'),
          ),
      ];
    }, signature: '${epgAddress(await UserPreferences.getXmltvUrl())}.');
    if (done) await relinkAll();
  }

  /// Deja la guía de [playlist] lista para consultarse y, si toca, pide la
  /// nueva sin esperar. Barato: cualquier pantalla de guía lo llama al abrirse.
  Future<void> prepare(Playlist playlist) async {
    await ensureLinked(playlist);
    unawaited(refreshDue(playlist).catchError((Object _) => null));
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
  /// tras una cancelación (alguien se puso a ver algo). Con fallos seguidos la
  /// espera se dobla hasta [maxWait]: insistir cada hora en bajar cientos de MB
  /// que no sirven es lo que hace que un proveedor bloquee la cuenta.
  static const Duration afterFailure = Duration(hours: 1);
  static const Duration afterCancel = Duration(minutes: 10);
  static const Duration maxWait = Duration(hours: 16);

  /// Tras tantas descargas cortadas seguidas, solo se vuelve a intentar con el
  /// aparato en reposo: cada corte tira lo bajado, y quien va saltando de canal
  /// no la dejaría acabar nunca.
  static const int maxRestarts = 3;
  static const Duration idle = Duration(minutes: 30);

  /// Última vez que se vio un vídeo en marcha.
  DateTime? _playedAt;

  /// ¿Toca pedir esta fuente sin que nadie lo haya pedido?
  @visibleForTesting
  static bool isDue(EpgSourceStatus? s, DateTime now, int everyHours,
      {DateTime? playedAt}) {
    if (everyHours <= 0) return false;
    if (s == null) return true;
    if (s.retryAfter?.isAfter(now) ?? false) return false;
    final tried = s.lastAttempt;
    if (tried != null) {
      if (s.cancels >= maxRestarts &&
          playedAt != null &&
          now.difference(playedAt).abs() < idle) {
        return false;
      }
      final wait = s.error == null || s.cancels > 0
          ? afterCancel * (1 << (s.cancels - 1).clamp(0, 4))
          : afterFailure * (1 << (s.failures - 1).clamp(0, 4));
      assert(wait <= maxWait);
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
  /// reproducción. Devuelve el código del último fallo, o null.
  Future<String?> refreshDue(Playlist playlist) async {
    if (_isPlaying()) {
      _playedAt = DateTime.now();
      return null;
    }
    if (state.value.running) return null;
    final hours = await UserPreferences.getEpgAutoRefreshHours();
    if (hours <= 0 || !await _networkAllows()) return null;
    String? failure;
    final status = {for (final s in await _repo.statuses()) s.sourceId: s};
    for (final s in await sources()) {
      if (!s.enabled || !s.servesPlaylist(playlist.id)) continue;
      if (_isPlaying()) return failure;
      if (!isDue(status[s.id], DateTime.now(), hours, playedAt: _playedAt)) {
        continue;
      }
      try {
        await refreshSource(s, automatic: true);
      } on EpgRefreshException catch (e) {
        if (e.code == 'cancelled') return failure;
        if (e.code != 'no_url') failure ??= e.code;
      }
    }
    return failure;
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
      await migrateLegacy();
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
        guard = Timer.periodic(const Duration(seconds: 2), (t) {
          if (_isPlaying()) {
            _playedAt = DateTime.now();
            job.cancel();
          } else if (t.tick % 5 == 0) {
            // Se salió del Wi-Fi a mitad.
            unawaited(_networkAllows().then((ok) {
              if (!ok) job.cancel();
            }));
          }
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
    if (!source.isPanel) {
      if (!EpgSettings.isValidUrl(source.url)) {
        throw EpgRefreshException('no_url');
      }
      return source.url;
    }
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
    for (final p in await _db.getAllPlaylists()) {
      await _db.deleteEpgByPlaylistId(p.id); // si no, se volvería a importar
    }
    await _repo.clear();
    _linked.clear();
  }

  // --- Programación -------------------------------------------------------------------------

  Timer? _ticker;

  /// Refresco programado. En cuanto hay lista activa prepara su guía (migra la
  /// antigua, empareja canales); [initialDelay] después pide lo que toque y, con
  /// la app abierta, lo comprueba cada [every]. [active] da la lista en uso.
  void startSchedule(Playlist? Function() active,
      {Duration initialDelay = const Duration(seconds: 20),
      Duration every = const Duration(minutes: 5),
      Duration settle = const Duration(seconds: 5)}) {
    _ticker?.cancel();
    final generation = ++_schedule;
    var first = true;
    void again(Duration d, void Function() f) {
      if (generation == _schedule) _ticker = Timer(d, f);
    }

    Future<void> check() async {
      final p = active();
      // Aún se está eligiendo o cargando la lista.
      if (p == null) return again(const Duration(seconds: 5), check);
      try {
        if (!_isPlaying() && await _catalogueChanged(p)) await ensureLinked(p);
      } catch (_) {
        // La base estará ocupada: en la próxima vuelta.
      }
      final wait = first ? initialDelay : Duration.zero;
      first = false;
      again(wait, () {
        final now = active() ?? p;
        unawaited(refreshDue(now).catchError((Object _) => null));
        again(every, check);
      });
    }

    // Un respiro: al arrancar, Inicio está leyendo la misma base.
    again(settle, check);
  }

  String? _seenCatalogue;

  /// ¿Han cambiado los canales desde la última vuelta? Lo cuenta SQLite: leer
  /// 2.900 canales cada cinco minutos para nada se nota en la TV.
  Future<bool> _catalogueChanged(Playlist p) async {
    final row = await _db.customSelect(
      p.type == PlaylistType.xtream
          ? 'SELECT count(*) AS n, max(rowid) AS r, '
              'total(length(name) + length(epg_channel_id)) AS t '
              'FROM live_streams WHERE playlist_id = ?'
          : 'SELECT count(*) AS n, max(rowid) AS r, '
              "total(length(coalesce(name, '')) + length(coalesce(tvg_id, ''))) "
              'AS t FROM m3u_items WHERE playlist_id = ?',
      variables: [Variable<String>(p.id)],
    ).getSingle();
    final now = '${p.id} ${row.data}';
    if (now == _seenCatalogue) return false;
    _seenCatalogue = now;
    return true;
  }

  int _schedule = 0;

  void stopSchedule() {
    _schedule++;
    _ticker?.cancel();
    _ticker = null;
  }
}
