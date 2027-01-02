// Descargas para ver sin red (películas y series, Xtream y M3U).
//
// Aquí vive la cola: cuántas a la vez, cuándo esperar (Wi‑Fi, algo
// reproduciéndose, sin sitio, proveedor que se queja) y qué se borra. Mover los
// bytes es de los motores (`downloads/download_engine.dart`). La tabla
// `Downloads` es la única fuente de verdad: la interfaz lee de ella y se entera
// de los cambios por [DownloadService.revision].
//
// Una fila en cola que no puede empezar lleva en `error` por qué espera (ver
// [DownloadWait]); una fallida, el código del fallo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm, Value;
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../repositories/prefs/descargas_prefs.dart';
import '../repositories/prefs/pref_key.dart';
import '../repositories/user_preferences.dart';
import '../widgets/player/controls/player_links.dart';
import '../utils/build_media_url.dart' show kVodExtensionCandidates, swapUrlExtension;
import '../utils/connectivity_helper.dart';
import '../utils/credential_scrubber.dart';
import '../utils/download_policy.dart';
import '../utils/responsive_helper.dart';
import 'app_state.dart';
import 'downloads/direct_download_engine.dart';
import 'downloads/download_account.dart';
import 'downloads/download_catalog.dart';
import 'downloads/download_engine.dart';
import 'downloads/download_playback.dart';
import 'dvr_service.dart';
import 'downloads/download_request.dart';
import 'downloads/download_storage.dart';

export 'downloads/download_request.dart';
export 'downloads/download_storage.dart' show DownloadVolume;

/// User-Agent que se envía en cada descarga. FIX de bloqueo por UA de
/// proveedores (validado en dispositivo): muchos paneles Xtream rechazan al
/// cliente HTTP "no-player" del downloader y cortan la conexión SIN respuesta
/// HTTP (0 bytes, sin código) — el mismo contenido REPRODUCE porque el player
/// va con el UA por defecto de libmpv/ffmpeg. Enviar un UA tipo reproductor,
/// ampliamente aceptado por los paneles, evita ese corte. VLC es una elección
/// segura y muy whitelisted; cámbialo aquí si algún panel exige otro. Para
/// contenido M3U que trae su propio `user-agent` se respeta ese (ver
/// [_resolveUserAgent]), igual que hace la reproducción.
const String kDownloadUserAgent = 'VLC/3.0.20 LibVLC/3.0.20';

/// playlistId sintético de los archivos IMPORTADOS por el usuario (no hay FK a
/// `Playlists`; es solo una etiqueta para identificarlos). La reproducción usa
/// su propia playlist sintética en runtime, así que este valor no afecta al play.
const String kImportedPlaylistId = '__imported__';

/// Por qué espera una descarga en cola (columna `error` con estado `queued`).
abstract final class DownloadWait {
  /// Solo Wi‑Fi y no lo hay.
  static const wifi = 'wait_wifi';
  static const network = 'wait_network';

  /// La cuenta no admite ver y descargar a la vez.
  static const playing = 'wait_playing';

  /// El tope elegido está lleno.
  static const quota = 'wait_quota';

  /// No queda sitio en la unidad.
  static const space = 'wait_space';

  /// La unidad elegida no está conectada.
  static const storage = 'wait_storage';

  /// El proveedor rechazó la conexión: se le deja descansar.
  static const provider = 'wait_provider';

  /// Se cortó la red; se volverá a intentar.
  static const retry = 'wait_retry';
}

enum DownloadNetwork { wifi, mobile, offline }

enum _Stop {
  /// Lo pidió el usuario.
  pause,

  /// La apartó la cola; seguirá sola.
  hold,

  /// Borrada o cancelada.
  discard,
}

/// Una descarga en manos de un motor: ocupa una conexión hasta que el motor
/// dice cómo acabó.
class _Run {
  _Run(this.engine, this.account, this.playlistId, {this.remaining = 0});
  final DownloadEngine engine;
  final String? account;
  final String playlistId;

  /// Lo que le falta por escribir.
  int remaining;
  bool running = false;
  _Stop? stop;
  DateTime? stopAt;

  /// Cuándo se paró sin que la app lo pidiera (el sistema, o el usuario desde
  /// el aviso).
  DateTime? pausedAt;

  /// El servidor no dice cuánto ocupa: hay que vigilar el sitio mientras baja.
  bool unsized = false;
}

class _Cooldown {
  const _Cooldown(this.until, this.strikes);
  final DateTime until;
  final int strikes;
}

class DownloadService {
  DownloadService({
    DownloadEngine? background,
    DownloadEngine? direct,
    DownloadStorage? storage,
    List<ActivePlayback> Function() playback = readActivePlayback,
    Future<DownloadNetwork> Function()? network,
    DateTime Function() now = DateTime.now,
    bool Function()? isTv,
    bool autoTick = true,
  })  : _background = background ?? BackgroundDownloadEngine(),
        _direct = direct ?? DirectDownloadEngine(),
        _storage = storage ?? DownloadStorage(),
        _playback = playback,
        _network = network ?? _readNetwork,
        _now = now,
        _isTv = isTv ?? (() => ResponsiveHelper.isTelevisionDevice),
        _autoTick = autoTick;

  static DownloadService instance = DownloadService();

  final DownloadEngine _background;
  final DownloadEngine _direct;
  final DownloadStorage _storage;
  final List<ActivePlayback> Function() _playback;

  /// ¿Se graba por detrás un canal de esa lista? Ocupa una conexión de la
  /// cuenta que no es la de ver. (Sin saber de qué lista es, cuenta.)
  @visibleForTesting
  bool Function(String playlistId) recordingApart = _recordingApart;

  static bool _recordingApart(String playlistId) {
    final dvr = DvrService.instance;
    if (!dvr.holdsConnection) return false;
    // Cerrándose ya no se sabe de qué lista era: cuenta para todas.
    final its = dvr.saving.value ? null : dvr.recordingPlaylistId;
    return its == null || its == playlistId;
  }
  final Future<DownloadNetwork> Function() _network;
  final DateTime Function() _now;
  final bool Function() _isTv;
  final bool _autoTick;

  /// Umbral de «visto» y orden en que se sacrifica lo ya visto.
  static const _policy = DownloadPolicy();

  static const _maxAttempts = 3;
  static const _retryDelays = [
    Duration(seconds: 10),
    Duration(minutes: 1),
    Duration(minutes: 5),
  ];
  static const _cooldowns = [
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(hours: 1),
  ];

  /// Lo que se espera a que un motor confirme que ha parado.
  static const _stopGrace = Duration(seconds: 10);

  /// Una pausa del sistema dura alrededor de un segundo. Pasado esto, la pidió
  /// el usuario desde el aviso.
  static const _systemPause = Duration(seconds: 30);

  /// Avance que da por superados los cortes anteriores.
  static const _realProgress = 16 * 1024 * 1024;

  final _runs = <int, _Run>{};
  final _attempts = <int, int>{};
  final _notBefore = <int, DateTime>{};
  final _cooling = <String, _Cooldown>{};

  /// Veces que hubo que parar cada descarga porque no cabía.
  final _misfits = <int, int>{};

  /// Lo más lejos que llegó cada una.
  final _furthest = <int, int>{};

  /// Páginas de error seguidas de cada cuenta, y la extensión con que empezó
  /// cada descarga.
  final _pages = <String, int>{};
  final _firstExt = <int, String>{};
  final _undo = <int, Timer>{};

  final _subs = <StreamSubscription<void>>[];
  Future<void>? _ready;
  Future<void> _events = Future.value();
  Timer? _ticker;
  Future<void>? _pumping;
  bool _pumpAgain = false;
  String _lastPlayback = '';

  /// Cuentas que el reproductor está a punto de usar (ver [yieldTo]).
  final _reserved = <String, DateTime>{};

  /// Cuándo se cortó la última descarga de cada cuenta (ver [providerRelease]).
  final _freed = <String, DateTime>{};
  int _ticks = 0;

  /// Se acaba de cerrar un vídeo: el proveedor aún cuenta su conexión.
  DateTime? _closing;
  Set<String> _watchedBefore = const {};

  /// Cambia cada vez que lo hace alguna descarga.
  final ValueNotifier<int> revision = ValueNotifier(0);

  /// Sin red ahora mismo.
  final ValueNotifier<bool> offline = ValueNotifier(false);

  /// Borradas hace menos de [undoWindow]: siguen enteras y se pueden recuperar.
  final ValueNotifier<Set<int>> deleting = ValueNotifier(const {});
  static const undoWindow = Duration(seconds: 5);

  AppDatabase get _db => GetIt.instance<AppDatabase>();
  DownloadCatalog get _catalog => DownloadCatalog(_db);

  void _changed() => revision.value++;

  // ---------------------------------------------------------------------
  // Arranque
  // ---------------------------------------------------------------------

  /// Pone en marcha la cola y recoge lo ocurrido con la app cerrada. Pintar un
  /// botón o la lista no lo necesita: solo leen la tabla.
  void ensureListening() => unawaited(_start());

  Future<void> _start() => _ready ??= _startOnce();

  Future<void> _startOnce() async {
    // Antes de arrancar no hay ninguna descarga que apartar.
    PlayerLinks.beforeOpen = yieldTo;
    for (final engine in [_background, _direct]) {
      try {
        _subs.add(engine.events.listen((e) {
          _events = _events.then((_) => _onEvent(e)).catchError((Object error) {
            debugPrint('Descargas: ${scrubCredentials(error)}');
          });
        }, onError: (_) {}));
        if (engine is BackgroundDownloadEngine) {
          final loc = await _texts();
          engine.configureNotifications(
            running: loc.des_notif_running,
            complete: loc.des_notif_complete,
            failed: loc.des_notif_failed,
            paused: loc.des_notif_paused,
          );
        }
        await engine.restore();
      } catch (e) {
        // Sin canal nativo (pruebas) o sin soporte: la cola sigue existiendo.
        debugPrint('Descargas: ${scrubCredentials(e)}');
      }
    }
    if (Platform.isAndroid) {
      _subs.add(Connectivity().onConnectivityChanged.listen(
            (_) => unawaited(network().then((_) => _kick())),
            onError: (_) {/* el repaso periódico lo cubre */},
          ));
    }
    await _loadCooldowns();
    await _events;
    await _adopt();
    await _sweepWatched();
    _kick();
  }

  /// Empareja las filas con lo que de verdad sigue vivo. Lo que se quedó a
  /// medias vuelve a la cola y continuará donde estaba.
  Future<void> _adopt() async {
    final alive = <int, DownloadEngine>{};
    for (final engine in [_background, _direct]) {
      try {
        for (final id in await engine.alive()) {
          alive[id] = engine;
        }
      } catch (_) {/* ninguna viva */}
    }
    final rows = await (_db.select(_db.downloads)
          ..where((d) => d.status.isIn(const ['downloading', 'queued'])))
        .get();
    for (final row in rows) {
      final engine = alive.remove(row.id);
      if (engine != null) {
        _runs[row.id] = _runFor(row, engine)..running = true;
        continue;
      }
      _runs.remove(row.id);
      if (row.status == 'downloading') {
        await _write(row.id, status: 'queued', error: const Value(null));
      }
    }
    // Vivas sin fila en curso: se borraron o se pausaron con la app cerrándose.
    for (final MapEntry(key: id, value: engine) in alive.entries) {
      final row = await _rowById(id);
      row == null ? await engine.cancel(id) : await engine.pause(id);
    }
  }

  static Future<AppLocalizations> _texts() async {
    String? code;
    try {
      code = await UserPreferences.getLocale();
    } catch (_) {/* el del sistema */}
    final locale = code != null && code.isNotEmpty
        ? Locale(code)
        : PlatformDispatcher.instance.locale;
    return lookupAppLocalizations(AppLocalizations.supportedLocales.firstWhere(
      (l) => l.languageCode == locale.languageCode,
      orElse: () => const Locale('en'),
    ));
  }

  static Future<DownloadNetwork> _readNetwork() async {
    if (await ConnectivityHelper.isCellularOnly()) {
      return DownloadNetwork.mobile;
    }
    try {
      final now = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 2));
      if (now.isNotEmpty && now.every((r) => r == ConnectivityResult.none)) {
        return DownloadNetwork.offline;
      }
    } catch (_) {/* ante la duda, hay red */}
    return DownloadNetwork.wifi;
  }

  Future<DownloadNetwork> network() async {
    final now = await _network();
    offline.value = now == DownloadNetwork.offline;
    return now;
  }

  // ---------------------------------------------------------------------
  // Lectura
  // ---------------------------------------------------------------------

  /// Todas las descargas, en cualquier estado.
  Stream<List<Download>> watchAll() => _db.select(_db.downloads).watch();

  Future<List<Download>> all() => _db.select(_db.downloads).get();

  /// La descarga de [contentId] (o, en M3U, de esa dirección) en [playlistId];
  /// sin indicarla, en la lista activa. Dos proveedores numeran sus películas
  /// igual: la de otra lista no es esta.
  Future<Download?> findByContentId(
    String contentId, {
    String? playlistId,
  }) async {
    final list = playlistId ?? AppState.currentPlaylist?.id;
    final rows = await (_db.select(_db.downloads)
          ..where((d) => d.contentId.equals(contentId) | d.url.equals(contentId))
          ..orderBy([(d) => OrderingTerm.desc(d.addedAt)]))
        .get();
    // Reproduciendo una descarga la lista activa es una de mentira (`__…`).
    if (list == null || list.isEmpty || list.startsWith('__')) {
      return rows.where((d) => d.status == 'complete').firstOrNull ??
          rows.firstOrNull;
    }
    bool own(Download d) => d.playlistId == list || d.imported;
    return rows.where(own).firstOrNull;
  }

  /// Cómo van [contentIds] en conjunto (una temporada).
  Future<DownloadGroupProgress> groupProgress(
    Iterable<String> contentIds, {
    String? playlistId,
  }) async =>
      DownloadGroupProgress.of(contentIds.length,
          await _group(contentIds, playlistId: playlistId));

  Future<List<Download>> _group(Iterable<String> contentIds,
      {String? playlistId}) async {
    final out = <Download>[];
    for (final id in contentIds) {
      final row = await findByContentId(id, playlistId: playlistId);
      if (row != null) out.add(row);
    }
    return out;
  }

  /// Lista ORDENADA (temporada/episodio asc.) de los episodios DESCARGADOS y
  /// completos de la MISMA serie que [tapped], INCLUYENDO a [tapped]. La usa el
  /// casting de una descarga para auto-avanzar al siguiente episodio descargado
  /// cuando uno termina en la TV.
  ///
  /// Se resuelve por JOIN contra el catálogo (Episodes en Xtream, M3uEpisodes en
  /// M3U) SIN tocar el esquema de `Downloads` (que no guarda seriesId ni orden):
  ///   • Xtream: `Downloads.contentId` == `Episodes.episodeId` → seriesId +
  ///     (season, episodeNum).
  ///   • M3U: `Downloads.contentId` == `M3uItems.id` → url → `M3uEpisodes`
  ///     (misma url) → seriesId + (seasonNumber, episodeNumber).
  ///
  /// Devuelve `[tapped]` (sin hermanos) si no es una serie completa, si su serie
  /// no se puede resolver, o si no hay al menos DOS episodios descargados de esa
  /// serie — en esos casos el llamador castea un archivo único que se detiene al
  /// final, igual que hoy. Solo lectura; nunca lanza hacia el llamador.
  Future<List<Download>> siblingDownloadedEpisodes(Download tapped) async {
    if (tapped.contentType != 'series' ||
        tapped.status != 'complete' ||
        tapped.filePath == null) {
      return [tapped];
    }
    try {
      final tappedKey = await _catalog.keyOf(tapped);
      if (tappedKey == null) return [tapped];
      final rows = await (_db.select(_db.downloads)
            ..where((d) =>
                d.playlistId.equals(tapped.playlistId) &
                d.contentType.equals('series') &
                d.status.equals('complete')))
          .get();
      final scored = <(Download, EpisodeKey)>[];
      for (final r in rows) {
        if (r.filePath == null) continue;
        final key = r.id == tapped.id ? tappedKey : await _catalog.keyOf(r);
        if (key == null || key.seriesId != tappedKey.seriesId) continue;
        scored.add((r, key));
      }
      scored.sort((a, b) => EpisodeKey.compare(a.$2, b.$2));
      final ordered = [for (final s in scored) s.$1];
      // Solo tiene sentido una cola con ≥2 episodios y con el tocado presente;
      // en cualquier otro caso, cast de archivo único (comportamiento actual).
      if (ordered.length < 2 || !ordered.any((d) => d.id == tapped.id)) {
        return [tapped];
      }
      return ordered;
    } catch (_) {
      // Cualquier fallo de resolución degrada a cast de archivo único.
      return [tapped];
    }
  }

  Future<Download?> _rowById(int id) =>
      (_db.select(_db.downloads)..where((d) => d.id.equals(id)))
          .getSingleOrNull();

  /// Unidades donde se puede guardar ahora mismo.
  Future<List<DownloadVolume>> volumes() => _storage.volumes();

  /// La unidad elegida, o null si no está conectada.
  Future<DownloadVolume?> selectedVolume() async =>
      _storage.byId(await dlLocation.read());

  /// Falso si [path] está en una unidad que ahora no está conectada.
  Future<bool> isMounted(String path) => _storage.isMounted(path);

  /// ¿Se ofrece descargar en las fichas? En el móvil siempre; en la TV, con la
  /// vista previa encendida y al menos [kDownloadPromoteBytes] libres.
  Future<bool> isOffered() async {
    if (!_isTv()) return true;
    if (!await dlTvPreview.read()) return false;
    final free = (await selectedVolume())?.freeBytes;
    return free == null || free >= kDownloadPromoteBytes;
  }

  /// Entrar en Mi lista → Descargas enciende la vista previa en la TV.
  Future<void> enablePreview() async {
    if (!_isTv() || await dlTvPreview.read()) return;
    await dlTvPreview.write(true);
    _changed();
  }

  /// Sin red y con algo que ver sin ella: la app puede abrir en Descargas.
  Future<bool> shouldOpenOffline() async {
    if (await network() != DownloadNetwork.offline) return false;
    return (await all()).any((d) => d.status == 'complete');
  }

  // ---------------------------------------------------------------------
  // Encolar
  // ---------------------------------------------------------------------

  /// Encola una película o un episodio. No espera a la red: vuelve en cuanto
  /// está en la cola.
  Future<DownloadBatch> enqueue({
    required String contentId,
    required String contentType, // 'vod' | 'series'
    required String title,
    String imagePath = '',
    String? ext,
    required String url,
    required String playlistId,
  }) =>
      enqueueAll([
        DownloadRequest(
          contentId: contentId,
          contentType: contentType,
          title: title,
          imagePath: imagePath,
          ext: ext,
          url: url,
          playlistId: playlistId,
        ),
      ]);

  /// Encola [requests] (una temporada) de una vez, en su orden. Se salta lo que
  /// ya esté descargado o en la cola; lo que había fallado se vuelve a pedir.
  ///
  /// [anyNetwork]: el usuario aceptó gastar datos móviles en estas.
  Future<DownloadBatch> enqueueAll(
    List<DownloadRequest> requests, {
    bool anyNetwork = false,
  }) async {
    var there = 0, unsupported = 0;
    final added = <int>[];
    final now = _now().millisecondsSinceEpoch;
    await _db.transaction(() async {
      for (final r in requests) {
        assert(r.contentType == 'vod' || r.contentType == 'series',
            'solo vod|series, se recibió "${r.contentType}"');
        if (!r.downloadable) {
          unsupported++;
          continue;
        }
        final old =
            await findByContentId(r.contentId, playlistId: r.playlistId);
        if (old != null) {
          if (old.status != 'failed') {
            there++;
            continue;
          }
          await _deleteRow(old);
        }
        added.add(await _db.into(_db.downloads).insert(
              DownloadsCompanion.insert(
                contentId: await _catalog.canonicalId(r),
                contentType: r.contentType,
                title: r.title,
                imagePath: Value(r.imagePath),
                ext: Value(r.container),
                addedAt: now,
                playlistId: r.playlistId,
                url: Value(r.url),
              ),
            ));
      }
    });
    if (anyNetwork) await _addTo(dlAnyNetwork, added);
    _changed();
    _kick();
    return DownloadBatch(
      added: added.length,
      alreadyThere: there,
      unsupported: unsupported,
    );
  }

  /// Importa un archivo local del usuario (elegido FUERA de la app) como una
  /// descarga YA COMPLETA. Copia [source] EN STREAMING (sin cargar el archivo en
  /// RAM — clave para videos de 1-2 GB) a la carpeta de descargas app-privada y
  /// crea la fila `Downloads` con `imported=true`, que la excluye del
  /// auto-borrado (watched→delete y purga por espacio): un import NO es
  /// re-descargable, así que solo el usuario puede borrarlo.
  ///
  /// [onProgress] recibe (bytes copiados, total|null) para una barra de
  /// progreso. Lanza si la copia falla (tras limpiar el archivo parcial); el
  /// llamador muestra el error. NO invoca la purga por espacio: no debe borrar
  /// descargas ajenas del usuario para hacer sitio a un import.
  Future<Download> importLocalFile({
    Stream<List<int>>? source,
    String? movePath,
    required String fileName,
    int? sizeBytes,
    void Function(int copied, int? total)? onProgress,
  }) async {
    assert(source != null || movePath != null,
        'importLocalFile necesita `source` (copiar) o `movePath` (mover)');
    final contentId = 'import_${const Uuid().v4()}';
    final rawExt = p.extension(fileName); // ".mkv" o ""
    final ext = rawExt.isNotEmpty ? rawExt.substring(1).toLowerCase() : '';
    final title = p.basenameWithoutExtension(fileName).trim();

    final downloadsDir = (await _storage.internal()).directory;
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }
    // El filename en disco es cosmético (la reproducción resuelve por `filePath`);
    // usar el contentId (uuid) evita colisiones y saneado.
    final destPath =
        p.join(downloadsDir.path, '$contentId${ext.isEmpty ? '' : '.$ext'}');
    int copied;
    if (movePath != null) {
      // Caso móvil: file_picker YA copió el archivo a su cache (mismo filesystem
      // app-privado) → MOVERLO (rename) es instantáneo y evita una SEGUNDA copia
      // de varios GB (el bug de "2 min congelado"). Si el rename cruza
      // dispositivos (raro), caer a copia en streaming y borrar el origen.
      final src = File(movePath);
      try {
        final moved = await src.rename(destPath);
        copied = await moved.length();
      } on FileSystemException {
        copied =
            await _streamCopy(src.openRead(), destPath, sizeBytes, onProgress);
        try {
          if (await src.exists()) await src.delete();
        } catch (_) {}
      }
    } else {
      // Caso TV / archivo ORIGINAL del usuario: copiar en streaming (NO mover ni
      // borrar su original).
      copied = await _streamCopy(source!, destPath, sizeBytes, onProgress);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final rowId = await _db.into(_db.downloads).insert(
          DownloadsCompanion.insert(
            contentId: contentId,
            contentType: 'vod',
            title: title.isEmpty ? fileName : title,
            filePath: Value(destPath),
            ext: Value(ext),
            totalBytes: Value(copied),
            bytesDownloaded: Value(copied),
            status: const Value('complete'),
            addedAt: now,
            playlistId: kImportedPlaylistId,
            imported: const Value(true),
          ),
        );
    _changed();
    return (await _rowById(rowId))!;
  }

  /// Copia [source] a [destPath] EN STREAMING con BACKPRESSURE: `addStream`
  /// pausa la lectura cuando el sink está ocupado → memoria acotada Y el hilo de
  /// UI respira (la barra de progreso se pinta durante una copia de varios GB,
  /// en vez de congelarse). Limpia el parcial ante error. Devuelve bytes copiados.
  Future<int> _streamCopy(Stream<List<int>> source, String destPath,
      int? sizeBytes, void Function(int, int?)? onProgress) async {
    final destFile = File(destPath);
    final sink = destFile.openWrite();
    var copied = 0;
    try {
      await sink.addStream(source.map((chunk) {
        copied += chunk.length;
        onProgress?.call(copied, sizeBytes);
        return chunk;
      }));
      await sink.flush();
      await sink.close();
      return copied;
    } catch (e) {
      // Parcial: cerrar y borrar — NUNCA dejar una fila 'complete' a medio.
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await destFile.exists()) await destFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// Actualiza título/póster de un import tras un match de TMDb (best-effort).
  /// No-op silencioso si la fila ya no existe.
  Future<void> updateImportMetadata(int id,
      {required String title, required String imagePath}) async {
    await (_db.update(_db.downloads)..where((d) => d.id.equals(id))).write(
      DownloadsCompanion(title: Value(title), imagePath: Value(imagePath)),
    );
    _changed();
  }

  /// UA a enviar en la descarga de [url]. Best-effort: si [url] corresponde a
  /// un item de una lista M3U que declaró su propio `user-agent`
  /// (`M3uItems.userAgent`), se respeta ESE —el mismo con el que reproduce— para
  /// no chocar con paneles que solo aceptan un UA concreto. Para Xtream (sin
  /// fila M3U) o M3U sin UA propio, cae al [kDownloadUserAgent] tipo reproductor.
  /// Cualquier fallo de consulta cae también al default: nunca debe impedir
  /// encolar.
  Future<String> _resolveUserAgent(String url) async {
    try {
      final item = await (_db.select(_db.m3uItems)
            ..where((i) => i.url.equals(url))
            ..limit(1))
          .getSingleOrNull();
      final ua = item?.userAgent;
      if (ua != null && ua.trim().isNotEmpty) return ua.trim();
    } catch (_) {
      // Consulta best-effort: el default cubre el caso.
    }
    return kDownloadUserAgent;
  }

  // ---------------------------------------------------------------------
  // La cola
  // ---------------------------------------------------------------------

  void _kick() => unawaited(pump());

  /// Repasa la cola: aparta lo que ahora estorba y empieza lo que cabe. Se
  /// puede llamar cuantas veces se quiera; nunca hay dos repasos a la vez.
  Future<void> pump() {
    final going = _pumping;
    if (going != null) {
      _pumpAgain = true;
      return going;
    }
    return _pumping = () async {
      try {
        await _start();
        do {
          _pumpAgain = false;
          await _pumpOnce();
        } while (_pumpAgain);
      } catch (e) {
        debugPrint('Descargas: ${scrubCredentials(e)}');
      } finally {
        _pumping = null;
      }
    }();
  }

  Future<void> _pumpOnce() async {
    final queued = await (_db.select(_db.downloads)
          ..where((d) => d.status.equals('queued'))
          ..orderBy([
            (d) => OrderingTerm.asc(d.addedAt),
            (d) => OrderingTerm.asc(d.id),
          ]))
        .get();
    final waiting = [
      for (final d in queued)
        if (!_runs.containsKey(d.id)) d,
    ];
    await _expireStops();
    await _sweepLeftovers();
    if (waiting.isEmpty && _runs.isEmpty) return _tickWhile(await _hasPending());

    final wifiOnly = await dlWifiOnly.read() && !_isTv();
    final anyNetwork = (await dlAnyNetwork.read()).toSet();
    final network = await this.network();
    final watching = _playback();
    final limits = await AccountLimits.load(_db);

    String? blockedByNetwork(int id) => switch (network) {
          DownloadNetwork.offline => DownloadWait.network,
          DownloadNetwork.mobile when wifiOnly && !anyNetwork.contains('$id') =>
            DownloadWait.wifi,
          _ => null,
        };
    int slots(String? account, String playlistId) => downloadSlots(
          limit: limits.of(account: account, playlistId: playlistId),
          recording: recordingApart(playlistId),
          playing: _isWatched(watching, account, playlistId) ||
              _reserved.entries.any((r) =>
                  r.value.isAfter(_now()) && sameAccount(r.key, account)),
        );
    final open = {
      for (final w in watching)
        if (w.usesProvider) '${w.url} ${w.playlistId}',
    };
    if (_watchedBefore.any((w) => !open.contains(w))) {
      _closing = _now().add(providerRelease);
    }
    _watchedBefore = open;
    if (!(_closing?.isAfter(_now()) ?? false)) _closing = null;
    int inUse(String? account, String playlistId) => _runs.values
        .where((r) =>
            sameAccount(r.account, account) || r.playlistId == playlistId)
        .length;

    // 1. Lo que ya no puede seguir, empezando por lo último que empezó.
    for (final MapEntry(key: id, value: run) in _runs.entries.toList().reversed) {
      if (run.stop != null) continue;
      if (run.pausedAt case final at?
          when _now().difference(at) >= _systemPause) {
        // Sin red volverá sola; con ella, la pausó el usuario desde el aviso.
        final wait = blockedByNetwork(id);
        _runs.remove(id);
        await _write(id,
            status: wait == null ? 'paused' : 'queued', error: Value(wait));
        continue;
      }
      // Sin red el motor ya avisa del corte; aquí, cambiar a datos móviles.
      if (network == DownloadNetwork.mobile && blockedByNetwork(id) != null) {
        await _halt(id, run, _Stop.hold, DownloadWait.wifi);
        continue;
      }
      final live = _runs.values
          .where((r) =>
              r.stop == null &&
              (sameAccount(r.account, run.account) ||
                  r.playlistId == run.playlistId))
          .length;
      if (live > slots(run.account, run.playlistId)) {
        await _halt(id, run, _Stop.hold, DownloadWait.playing);
      }
    }

    final quota = await dlQuotaGb.read() * 1024 * 1024 * 1024;
    for (final MapEntry(key: id, value: run) in _runs.entries.toList()) {
      if (!run.unsized || run.stop != null) continue;
      final row = await _rowById(id);
      final volume = row == null ? null : await _targetOf(row);
      if (volume != null &&
          await _makeRoom(row!, volume, quota) != DownloadFit.ok) {
        // Relanzarla volvería a llenar la unidad: no se sabe cuánto pide.
        await _abandon(row, run, 'no_space');
      }
    }

    // 2. Lo que puede empezar, por orden de llegada.
    final max = await dlMaxParallel.read();
    DownloadVolume? selected;
    if (waiting.isNotEmpty) selected = await selectedVolume();
    for (var row in waiting) {
      var volume = await _targetOf(row, selected);
      final account = accountKeyOf(row.url ?? '');
      final allowed = slots(account, row.playlistId);
      final notBefore = _notBefore[row.id];
      final cooldown = _cooling[_coolKey(row)];
      final String? wait;
      if (blockedByNetwork(row.id) case final reason?) {
        wait = reason;
      } else if (volume == null) {
        wait = DownloadWait.storage;
      } else if (allowed == 0 || _closing != null) {
        wait = DownloadWait.playing;
      } else if (cooldown != null && cooldown.until.isAfter(_now())) {
        wait = DownloadWait.provider;
      } else if (notBefore != null && notBefore.isAfter(_now())) {
        wait = row.error == DownloadWait.space ? row.error : DownloadWait.retry;
      } else if (_runs.length >= max ||
          inUse(account, row.playlistId) >= allowed) {
        wait = null; // solo espera su turno
      } else {
        var fit = await _makeRoom(row, volume, quota);
        if (fit != DownloadFit.ok &&
            selected != null &&
            selected.id != volume.id) {
          // No cabe donde empezó y el usuario eligió otro sitio: de cero allí.
          final fresh = row.copyWith(
              bytesDownloaded: 0,
              filePath: const Value(null),
              taskId: const Value(null));
          if (await _makeRoom(fresh, selected, quota) == DownloadFit.ok) {
            await _resetPartial(row, keepTotal: true);
            row = fresh;
            volume = selected;
            fit = DownloadFit.ok;
          }
        }
        if (fit == DownloadFit.ok) {
          await _launch(row, account, volume, wifiOnly && !anyNetwork.contains('${row.id}'));
          continue;
        }
        wait = _waitFor(fit);
      }
      if (row.error != wait) {
        await _write(row.id, status: 'queued', error: Value(wait));
      }
    }
    _tickWhile(true);
  }

  /// Dónde se escribe [row]: la unidad en la que quedó a medias o, si no ha
  /// empezado, la elegida. Null si esa unidad no está conectada.
  Future<DownloadVolume?> _targetOf(Download row,
      [DownloadVolume? selected]) async {
    selected ??= await selectedVolume();
    final half = _directPart(row);
    if (half == null) return selected;
    if (selected != null && p.isWithin(selected.directory.path, half)) {
      return selected;
    }
    for (final v in await _storage.volumes()) {
      if (p.isWithin(v.directory.path, half)) return v;
    }
    return null;
  }

  static String _waitFor(DownloadFit fit) =>
      fit == DownloadFit.quota ? DownloadWait.quota : DownloadWait.space;

  static bool _isWatched(
          List<ActivePlayback> watching, String? account, String playlistId) =>
      watching.any((w) =>
          w.usesProvider &&
          (sameAccount(accountKeyOf(w.url ?? ''), account) ||
              (w.playlistId != null && w.playlistId == playlistId)));

  _Run _runFor(Download row, DownloadEngine engine) => _Run(
        engine,
        accountKeyOf(row.url ?? ''),
        row.playlistId,
        remaining: ((row.totalBytes ?? 0) - row.bytesDownloaded)
            .clamp(0, 1 << 62)
            .toInt(),
      );

  Future<void> _launch(Download row, String? account, DownloadVolume volume,
      bool wifiOnly) async {
    final url = row.url;
    if (url == null || url.isEmpty) {
      await _write(row.id, status: 'failed', error: const Value('start_failed'));
      return;
    }
    // Lo que quedó a medias sigue con quien lo empezó y donde estaba.
    final half = _directPart(row);
    final direct = row.taskId == null
        ? !volume.isInternal && _isTv()
        : row.taskId!.startsWith(_directPrefix);
    final engine = direct ? _direct : _background;
    final dir = half == null ? volume.directory : File(half).parent;
    final name = half == null
        ? _fileName(row)
        : p.basename(half).replaceFirst(
            RegExp('${RegExp.escape(DirectDownloadEngine.partSuffix)}\$'), '');
    final job = DownloadJob(
      rowId: row.id,
      url: url,
      headers: {'User-Agent': await _resolveUserAgent(url)},
      directory: dir,
      fileName: name,
      // Una lista M3U mal hecha puede traer la dirección como título, y este
      // sale en el aviso y en el nombre del archivo.
      title: scrubTitle(row.title),
      wifiOnly: wifiOnly,
    );
    final run = _runs[row.id] = _runFor(row, engine);
    await _write(
      row.id,
      status: 'queued',
      error: const Value(null),
      taskId: Value('${direct ? _directPrefix : 'dl_'}${row.id}'),
      filePath: direct
          ? Value('${job.path}${DirectDownloadEngine.partSuffix}')
          : const Value.absent(),
    );
    var ok = false;
    try {
      ok = await engine.start(job);
    } catch (e) {
      debugPrint('Descargas: ${scrubCredentials(e)}');
    }
    if (!ok && identical(_runs[row.id], run)) {
      _endRun(row.id);
      await _write(row.id, status: 'failed', error: const Value('start_failed'));
    }
  }

  static const _directPrefix = 'df_';

  static String? _directPart(Download row) {
    final path = row.filePath;
    return path != null && path.endsWith(DirectDownloadEngine.partSuffix)
        ? path
        : null;
  }

  /// Un nombre legible en disco («Rick and Morty S01E01 (12).mkv»). Es
  /// cosmético, pero con el número de fila siempre: dos títulos pueden coincidir.
  static String _fileName(Download row) {
    String clean(String s, String allowed) => s
        .replaceAll(RegExp('[^$allowed]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    var base = clean(scrubTitle(row.title), r'A-Za-z0-9 _.\-');
    if (base.length > 80) base = base.substring(0, 80).trim();
    if (base.isEmpty) base = clean(scrubCredentials(row.contentId), r'A-Za-z0-9_\-');
    if (base.length > 80) base = base.substring(0, 80).trim();
    final ext = row.ext;
    return '$base (${row.id})${ext == null || ext.isEmpty ? '' : '.$ext'}';
  }

  // --- Sitio ---------------------------------------------------------------

  /// Bytes que cuentan para el tope: lo descargado y lo que va a medias.
  static int usedBytesOf(Iterable<Download> rows) => rows
      .where((d) => !d.imported)
      .fold(0, (sum, d) => sum + d.bytesDownloaded);

  /// ¿Cabe [row]? Si no, y el usuario eligió borrar lo visto, borra lo visto más
  /// antiguo hasta que quepa. Lo no visto no se toca nunca.
  Future<DownloadFit> _makeRoom(
      Download row, DownloadVolume volume, int quota) async {
    final rows = await all();
    final need = ((row.totalBytes ?? 0) - row.bytesDownloaded)
        .clamp(0, 1 << 62)
        .toInt();
    final reserved = _runs.entries
        .where((e) => e.key != row.id)
        .fold(0, (sum, e) => sum + e.value.remaining);
    // El motor del sistema escribe dentro y mueve al terminar: hace falta sitio
    // en los dos lados.
    var free = volume.freeBytes;
    if (!volume.isInternal && !_isTv()) {
      final inner = (await _storage.internal()).freeBytes;
      if (inner != null && (free == null || inner < free)) free = inner;
    }
    DownloadFit fits(int freed) => downloadFits(
          needBytes: need,
          usedBytes: usedBytesOf(rows) - freed,
          quotaBytes: quota,
          freeBytes: free == null ? null : free + freed,
          reservedBytes: reserved,
        );
    final fit = fits(0);
    if (fit == DownloadFit.ok || !await dlDeleteWatched.read()) return fit;

    final watching = _playback();
    final seen = [
      for (final d in rows)
        if (d.status == 'complete' &&
            d.watched &&
            !d.imported &&
            !_inUse(d, watching) &&
            (DownloadStorage.volumeIdOf(d.filePath ?? '') ??
                    DownloadVolume.internalId) ==
                volume.id)
          d,
    ]..sort((a, b) => a.addedAt.compareTo(b.addedAt));
    var freed = 0;
    final victims = <Download>[];
    for (final d in seen) {
      if (fits(freed) == DownloadFit.ok) break;
      victims.add(d);
      freed += d.bytesDownloaded;
    }
    // Si ni así cabe, no se borra nada.
    if (fits(freed) != DownloadFit.ok) return fits(freed);
    for (final d in victims) {
      await _deleteRow(d);
    }
    _changed();
    return DownloadFit.ok;
  }

  // ---------------------------------------------------------------------
  // Lo que cuentan los motores
  // ---------------------------------------------------------------------

  Future<void> _onEvent(DownloadEvent event) async {
    final id = event.rowId;
    final row = await _rowById(id);
    final run = _runs[id];
    if (row == null) {
      // Borrada mientras bajaba.
      if (event is DownloadFinished) await _deleteFile(event.path);
      if (event is! DownloadProgressed && event is! DownloadRunning) {
        _endRun(id);
        _kick();
      }
      return;
    }
    switch (event) {
      case DownloadRunning():
        if (run == null) {
          // «Reanudar» en el aviso: la cola se entera y le aplica los límites.
          if ((row.status != 'paused' && row.status != 'queued') ||
              row.taskId?.startsWith(_directPrefix) != false) {
            return;
          }
          _runs[id] = _runFor(row, _background)..running = true;
          await _write(id, status: 'downloading', error: const Value(null));
          return _kick();
        }
        run.pausedAt = null;
        if (run.stop != null) {
          // La paró el sistema antes que la app, y ahora la ha seguido.
          if (run.stop != _Stop.discard) await run.engine.pause(id);
          return;
        }
        run.running = true;
        await _write(id, status: 'downloading', error: const Value(null));
      case DownloadProgressed(:final fraction, :final total, :final received):
        if (run == null || run.stop != null) return;
        run
          ..running = true
          ..pausedAt = null
          ..unsized = total == null && row.totalBytes == null;
        final bytes = total == null ? received : (fraction * total).round();
        if (total != null) run.remaining = total - bytes!;
        if (bytes != null) _noteProgress(id, bytes);
        final first = total != null && row.totalBytes != total;
        await _write(
          id,
          status: 'downloading',
          bytes: bytes == null ? const Value.absent() : Value(bytes),
          total: total == null ? const Value.absent() : Value(total),
        );
        // El tamaño se sabe ahora, sin gastar una conexión en preguntarlo.
        if (first) await _checkFits(id, run);
      case DownloadPaused():
        if (run == null) {
          // Desde el aviso, con la app cerrada.
          if (row.status == 'downloading') await _write(id, status: 'paused');
          return;
        }
        // Sin haberlo pedido es el sistema, que la reanuda en un segundo, o el
        // usuario desde el aviso: lo decide el repaso (ver [_systemPause]).
        if (run.stop == null) {
          run.pausedAt = _now();
          return;
        }
        _endRun(id);
        _kick();
      case DownloadCanceled():
        _endRun(id);
        if (run == null ? row.status == 'downloading' : run.stop == null) {
          // «Cancelar» en el aviso. No se reinicia, y el usuario decide aquí si
          // la quita.
          await _resetPartial(row, keepTotal: true);
          await _write(id, status: 'paused', error: const Value(null));
        }
        _kick();
      case DownloadFinished():
        _endRun(id);
        await _finish(row, event);
        _kick();
      case DownloadFailed():
        // Llegó tarde: ya se había dado por acabada o la pausó el usuario.
        if (run == null &&
            (_isFinalStatus(row.status) || row.status == 'paused')) {
          return;
        }
        _endRun(id);
        await _fail(row, event, run);
        _kick();
    }
  }

  Future<void> _checkFits(int id, _Run run) async {
    final row = await _rowById(id);
    final volume = row == null ? null : await _targetOf(row);
    if (row == null || volume == null) return;
    final quota = await dlQuotaGb.read() * 1024 * 1024 * 1024;
    final fit = await _makeRoom(row, volume, quota);
    if (fit == DownloadFit.ok) return;
    if (!_mayRetryFit(id)) return _abandon(row, run, 'no_space');
    await _halt(id, run, _Stop.hold, _waitFor(fit));
  }

  /// Cada intento que acaba en «no cabe» es una petición perdida al proveedor:
  /// el primero espera a que haya sitio; los demás, además, cada vez más, y al
  /// cuarto se deja.
  bool _mayRetryFit(int id) {
    final n = _misfits[id] = (_misfits[id] ?? 0) + 1;
    if (n > _maxAttempts) return false;
    if (n > 1) _notBefore[id] = _now().add(_cooldowns[n - 2]);
    return true;
  }

  /// Para una descarga sin remedio y borra lo que llevara.
  Future<void> _abandon(Download row, _Run run, String error) async {
    run
      ..stop = _Stop.discard
      ..stopAt = _now();
    await _resetPartial(row);
    await _giveUp(row, error);
    try {
      await run.engine.cancel(row.id);
    } catch (e) {
      debugPrint('Descargas: ${scrubCredentials(e)}');
    }
  }

  /// Un corte cada hora no es lo mismo que cuatro seguidos. Cuenta lo que nunca
  /// se había bajado: un servidor que corta siempre en el mismo sitio y empieza
  /// de cero no avanza.
  void _noteProgress(int id, int bytes) {
    final best = _furthest[id];
    if (best == null) {
      _furthest[id] = bytes;
    } else if (bytes >= best + _realProgress) {
      _furthest[id] = bytes;
      _attempts.remove(id);
    }
  }

  void _forget(int id) {
    _attempts.remove(id);
    _notBefore.remove(id);
    _misfits.remove(id);
    _furthest.remove(id);
    _firstExt.remove(id);
  }

  Future<void> _finish(Download row, DownloadFinished event) async {
    if (await _looksLikeHtmlError(event.path, event.mimeType)) {
      await _deleteFile(event.path);
      // El contenido puede reproducir pero descargar una página de error si el
      // panel sirve una extensión obsoleta: probar la siguiente candidata antes
      // de rendirse (mismo criterio que la auto-corrección del player).
      final account = _coolKey(row);
      final pages = _pages[account] = (_pages[account] ?? 0) + 1;
      final moved = await _nextExtension(row);
      if (pages < 2) return moved ? null : _giveUp(row, 'server_error_page');
      // Dos seguidas no son un título roto: es la cuenta (límite, caducada).
      if (!moved) await _firstExtension(row);
      return _refused(row, 'server_error_page');
    }
    if (await _isPlaylistText(event.path)) {
      await _deleteFile(event.path);
      return _giveUp(row, 'unsupported');
    }
    int? size;
    try {
      size = await File(event.path).length();
    } catch (_) {/* se queda con lo anunciado */}
    _forget(row.id);
    await _endCooldown(row);
    await _removeFrom(dlAnyNetwork, [row.id]);
    await _write(
      row.id,
      status: 'complete',
      error: const Value(null),
      filePath: Value(event.path),
      bytes: Value(size ?? row.bytesDownloaded),
      total: size == null ? const Value.absent() : Value(size),
    );
  }

  Future<void> _fail(Download row, DownloadFailed e, _Run? run) async {
    if (run?.stop != null) {
      // Se le pidió parar y el servidor no sabe continuar: empezará de cero.
      if (run!.stop != _Stop.discard) {
        // El tamaño ya se sabe: olvidarlo haría creer a la cola que cabe.
        await _resetPartial(row, keepTotal: true);
      }
      return;
    }
    if (e.tooBig) {
      await _resetPartial(row);
      return _giveUp(row, 'too_big');
    }
    if (e.noSpace) {
      if (row.totalBytes == null || !_mayRetryFit(row.id)) {
        await _resetPartial(row);
        return _giveUp(row, 'no_space');
      }
      return _write(row.id,
          status: 'queued', error: const Value(DownloadWait.space));
    }
    final code = e.httpCode;
    if (code == null) return _retryLater(row, e.detail);
    // Extensión obsoleta: algunos paneles contestan «no encontrado».
    if (code == 404 || code == 410) {
      if (await _nextExtension(row)) return;
      return _giveUp(row, 'http:$code');
    }
    return _refused(row, 'http:$code');
  }

  /// El proveedor no quiere (límite de conexiones, bloqueo, saturado). Insistir
  /// empeora las cosas: descansa la cuenta entera.
  Future<void> _refused(Download row, String error) async {
    final account = _coolKey(row);
    final strikes = _cooling[account]?.strikes ?? 0;
    _cooling[account] = _Cooldown(
      _now().add(_cooldowns[strikes.clamp(0, _cooldowns.length - 1)]),
      strikes + 1,
    );
    await _saveCooldowns();
    if (_countAttempt(row.id) >= _maxAttempts) return _giveUp(row, error);
    await _write(row.id,
        status: 'queued', error: const Value(DownloadWait.provider));
  }

  /// La cuenta, sin que se pueda leer: el descanso se guarda.
  static String _coolKey(Download row) => sha256
      .convert(utf8.encode(accountKeyOf(row.url ?? '') ?? row.playlistId))
      .toString()
      .substring(0, 16);

  /// Cerrar y abrir la app no levanta el descanso.
  Future<void> _loadCooldowns() async {
    for (final line in await dlCooldowns.read()) {
      final [key, until, strikes, ...] = [...line.split(' '), '', '', ''];
      final at = int.tryParse(until), n = int.tryParse(strikes);
      if (at == null || n == null) continue;
      final end = DateTime.fromMillisecondsSinceEpoch(at);
      // Un reloj cambiado no puede alargarlo.
      if (end.isAfter(_now()) && end.difference(_now()) <= _cooldowns.last) {
        _cooling.putIfAbsent(key, () => _Cooldown(end, n));
      }
    }
  }

  Future<void> _saveCooldowns() => dlCooldowns.write([
        for (final MapEntry(:key, :value) in _cooling.entries)
          if (value.until.isAfter(_now()))
            '$key ${value.until.millisecondsSinceEpoch} ${value.strikes}',
      ]);

  Future<void> _endCooldown(Download row) async {
    final key = _coolKey(row);
    _pages.remove(key);
    if (_cooling.remove(key) != null) await _saveCooldowns();
  }

  int _countAttempt(int id) => _attempts[id] = (_attempts[id] ?? 0) + 1;

  Future<void> _retryLater(Download row, String? detail) async {
    if (await _network() == DownloadNetwork.offline) {
      // Quedarse sin red no gasta intentos.
      return _write(row.id,
          status: 'queued', error: const Value(DownloadWait.network));
    }
    final n = _countAttempt(row.id);
    if (n > _maxAttempts) {
      final short = (detail ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      // El detalle queda en la tabla para diagnóstico; la interfaz enseña el
      // mensaje genérico.
      return _giveUp(
          row,
          short.isEmpty
              ? 'failed'
              : 'failed:${short.length > 120 ? '${short.substring(0, 120)}…' : short}');
    }
    _notBefore[row.id] = _now().add(_retryDelays[n - 1]);
    await _write(row.id,
        status: 'queued', error: const Value(DownloadWait.retry));
  }

  Future<void> _giveUp(Download row, String error) async {
    _forget(row.id);
    await _write(row.id, status: 'failed', error: Value(error));
  }

  /// Auto-corrección de extensión: el panel Xtream puede servir una
  /// `container_extension` obsoleta — el contenido REPRODUCE (el player ya la
  /// auto-corrige) pero la descarga baja una página HTML de error. Al detectarla,
  /// reintenta la descarga con la SIGUIENTE extensión candidata
  /// ([kVodExtensionCandidates]) antes de rendirse. Acotado: avanza por la lista
  /// (mp4→mkv→avi) y devuelve false cuando se agota. Devuelve true si relanzó.
  /// LIMITACIÓN: solo sana contenedores dentro de [kVodExtensionCandidates]
  /// (mp4/mkv/avi). Un contenedor real fuera de ese set (p. ej. .ts, .m4v, .mov,
  /// .flv) no se puede auto-corregir por aquí; ampliar el set vive en el
  /// compartido `build_media_url.dart` y no se toca desde este fix.
  Future<bool> _nextExtension(Download row) async {
    final url = row.url;
    // En M3U la dirección es la que da la lista: cambiarla no arregla nada.
    if (url == null || !_isXtreamUrl(url)) return false;
    final tried = kVodExtensionCandidates.indexOf((row.ext ?? '').toLowerCase());
    if (tried + 1 >= kVodExtensionCandidates.length) return false; // agotado
    _firstExt.putIfAbsent(row.id, () => row.ext ?? '');
    await _useExtension(row, url, kVodExtensionCandidates[tried + 1]);
    return true;
  }

  /// Agotadas las extensiones por culpa de la cuenta, se vuelve a la primera.
  Future<void> _firstExtension(Download row) async {
    final ext = _firstExt.remove(row.id);
    if (ext == null || ext.isEmpty || row.url == null) return;
    await _useExtension(row, row.url!, ext);
  }

  Future<void> _useExtension(Download row, String url, String ext) async {
    await _resetPartial(row);
    await (_db.update(_db.downloads)..where((d) => d.id.equals(row.id))).write(
      DownloadsCompanion(
        ext: Value(ext),
        url: Value(swapUrlExtension(url, ext)),
        status: const Value('queued'),
        error: const Value(null),
      ),
    );
    _changed();
  }

  static bool _isXtreamUrl(String url) {
    final s = Uri.tryParse(url)?.pathSegments ?? const [];
    return s.length == 4 && (s[0] == 'movie' || s[0] == 'series');
  }

  /// Olvida lo que hubiera a medias. [keepTotal] si es el mismo archivo.
  Future<void> _resetPartial(Download row, {bool keepTotal = false}) async {
    final part = _directPart(row);
    if (part != null) await _deleteFile(part);
    await (_db.update(_db.downloads)..where((d) => d.id.equals(row.id))).write(
      DownloadsCompanion(
        taskId: const Value(null),
        filePath: const Value(null),
        bytesDownloaded: const Value(0),
        totalBytes: keepTotal ? const Value.absent() : const Value(null),
      ),
    );
    _changed();
  }

  // ---------------------------------------------------------------------
  // Pausar, seguir, cancelar, borrar
  // ---------------------------------------------------------------------

  Future<void> pause(int id) async {
    final row = await _rowById(id);
    if (row == null || _isFinalStatus(row.status)) return;
    final run = _runs[id];
    if (run == null || run.stop != null) {
      run?.stop = _Stop.pause;
      await _write(id, status: 'paused', error: const Value(null));
      return;
    }
    await _halt(id, run, _Stop.pause, null);
    _kick();
  }

  /// Vuelve a la cola: seguirá donde estaba en cuanto le toque.
  Future<void> resume(int id) async {
    final row = await _rowById(id);
    if (row == null || row.status != 'paused') return;
    await _forgive(row);
    await _write(id, status: 'queued', error: const Value(null));
    _kick();
  }

  /// Para la descarga y borra lo que llevara.
  Future<void> cancel(int id) => delete(id);

  /// Borra una descarga y su archivo. Si se está viendo, espera a que se deje de
  /// ver; devuelve falso en ese caso.
  Future<bool> delete(int id) async {
    _clearUndo(id);
    final row = await _rowById(id);
    if (row == null) return true;
    if (_inUse(row, _playback())) {
      await _addTo(dlPendingDelete, [id]);
      ensureListening();
      _lastPlayback = _playbackSignature();
      _tickWhile(true);
      return false;
    }
    await _deleteRow(row);
    _changed();
    if (_ready != null) _kick(); // puede haber sitio para otra
    return true;
  }

  /// Borra dentro de [undoWindow], si nadie llama antes a [undoDelete].
  void deleteWithUndo(int id) {
    _undo[id]?.cancel();
    _undo[id] = Timer(undoWindow, () => unawaited(delete(id)));
    deleting.value = {...deleting.value, id};
  }

  void undoDelete(int id) => _clearUndo(id);

  void _clearUndo(int id) {
    _undo.remove(id)?.cancel();
    if (deleting.value.contains(id)) {
      deleting.value = {...deleting.value}..remove(id);
    }
  }

  Future<void> pauseAll(Iterable<String> contentIds, {String? playlistId}) =>
      _forGroup(contentIds, playlistId, (d) => pause(d.id));

  Future<void> resumeAll(Iterable<String> contentIds, {String? playlistId}) =>
      _forGroup(contentIds, playlistId,
          (d) => d.status == 'failed' ? retry(d.id) : resume(d.id));

  /// Quita de la cola lo que falte de un grupo. Lo ya descargado se queda.
  Future<void> cancelAll(Iterable<String> contentIds, {String? playlistId}) =>
      _forGroup(contentIds, playlistId,
          (d) async => d.status == 'complete' ? null : await cancel(d.id));

  Future<void> _forGroup(Iterable<String> contentIds, String? playlistId,
      Future<void> Function(Download) action) async {
    // Del final al principio: si no, al parar la que baja empezaría la
    // siguiente, que se va a parar también.
    final rows = await _group(contentIds, playlistId: playlistId);
    for (final d in rows.reversed) {
      await action(d);
    }
  }

  /// Vuelve a intentar una descarga fallida.
  Future<void> retry(int id) async {
    final row = await _rowById(id);
    if (row == null) return;
    if (row.url == null || row.url!.isEmpty) {
      // Fila de una versión que no guardaba la dirección: no se puede repetir.
      // Al desaparecer, el usuario la pide otra vez desde la ficha.
      await _deleteRow(row);
      _changed();
      return;
    }
    await _forgive(row);
    await _write(id, status: 'queued', error: const Value(null));
    _kick();
  }

  /// El usuario insiste: se olvidan los intentos y el descanso de la cuenta.
  Future<void> _forgive(Download row) async {
    _forget(row.id);
    await _endCooldown(row);
  }

  /// Permite que [id] baje también con datos móviles.
  Future<void> allowAnyNetwork(int id) async {
    await _addTo(dlAnyNetwork, [id]);
    _kick();
  }

  /// Deja libre la conexión para ver [url]: aparta las descargas de esa cuenta
  /// que sobren y espera (poco) a que suelten la suya. Llamarlo antes de abrir
  /// el vídeo evita que la cuenta tenga un instante dos conexiones.
  Future<void> yieldTo(String url) async {
    final account = accountKeyOf(url);
    if (account == null) return;
    // Hasta que el vídeo conste como abierto, la cola no debe volver a ocupar
    // el hueco que se le acaba de dejar.
    _reserved
      ..removeWhere((_, until) => !until.isAfter(_now()))
      ..[account] = _now().add(const Duration(seconds: 15));
    if (_runs.isNotEmpty) await _yieldRuns(account);
    // También si la cola se adelantó y la descarga ya estaba parando.
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (_runs.values
            .any((r) =>
                r.stop != null &&
                r.pausedAt == null &&
                sameAccount(r.account, account)) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    for (final MapEntry(key: freed, value: at) in _freed.entries.toList()) {
      if (!sameAccount(freed, account)) continue;
      final left = providerRelease - DateTime.now().difference(at);
      if (left > Duration.zero) await Future<void>.delayed(left);
    }
  }

  Future<void> _yieldRuns(String account) async {
    final AccountLimits limits;
    try {
      limits = await AccountLimits.load(_db);
    } catch (_) {
      return; // el vídeo se abre igual
    }
    for (final MapEntry(key: id, value: run) in _runs.entries.toList().reversed) {
      if (!sameAccount(run.account, account)) continue;
      final max = downloadSlots(
        limit: limits.of(account: run.account, playlistId: run.playlistId),
        playing: true,
        recording: recordingApart(run.playlistId),
      );
      final live = _runs.values
          .where((r) => r.stop == null && sameAccount(r.account, account))
          .length;
      if (live > max && run.stop == null) {
        await _halt(id, run, _Stop.hold, DownloadWait.playing);
      }
    }
  }

  /// Lo que tarda el servidor en dar por cerrada una conexión. Abrir antes se
  /// contesta con un rechazo, y el reproductor saltaría de título.
  @visibleForTesting
  static Duration providerRelease = const Duration(seconds: 2);

  void _endRun(int id) {
    final run = _runs.remove(id);
    if (run?.stop != null && run?.account != null) {
      _freed[run!.account!] = DateTime.now();
    }
  }

  /// Pide al motor que pare. La fila cambia ya; el hueco se libera cuando el
  /// motor lo confirma.
  Future<void> _halt(int id, _Run run, _Stop stop, String? wait) async {
    run
      ..stop = stop
      ..stopAt = _now();
    await _write(id,
        status: stop == _Stop.pause ? 'paused' : 'queued', error: Value(wait));
    try {
      await run.engine.pause(id);
    } catch (e) {
      debugPrint('Descargas: ${scrubCredentials(e)}');
    }
  }

  /// Un motor que no confirma (una tarea que el sistema aún no había arrancado)
  /// no puede ocupar un hueco para siempre.
  Future<void> _expireStops() async {
    for (final MapEntry(key: id, value: run) in _runs.entries.toList()) {
      final at = run.stopAt;
      if (at == null || _now().difference(at) < _stopGrace) continue;
      _endRun(id);
      // Ya estaba parada al pedírselo: conserva lo bajado.
      if (run.pausedAt != null && run.stop != _Stop.discard) continue;
      try {
        await run.engine.cancel(id);
      } catch (_) {/* ya no existe */}
      final row = await _rowById(id);
      if (row != null) await _resetPartial(row, keepTotal: true);
    }
  }

  /// Borra TODAS las descargas de una lista, archivos incluidos. Se llama antes
  /// de borrar la lista: después ya no se sabría qué archivos eran suyos.
  Future<void> deleteDownloadsForPlaylist(String playlistId) async {
    final rows = await (_db.select(_db.downloads)
          ..where((d) => d.playlistId.equals(playlistId)))
        .get();
    for (final row in rows) {
      await _deleteRow(row);
    }
    if (rows.isNotEmpty) _changed();
  }

  /// El archivo de una descarga completa ya no está (se borró fuera de la app).
  Future<void> markMissing(int id) => _write(
        id,
        status: 'failed',
        error: const Value('file_missing'),
        filePath: const Value(null),
        bytes: const Value(0),
        taskId: const Value(null),
      );

  static bool _isFinalStatus(String status) =>
      status == 'complete' || status == 'failed';

  Future<void> _deleteRow(Download row) async {
    await (_db.delete(_db.downloads)..where((d) => d.id.equals(row.id))).go();
    _forget(row.id);
    // Primero el motor: si no, volvería a escribir el archivo recién borrado.
    final run = _runs[row.id];
    if (run != null) {
      run
        ..stop = _Stop.discard
        ..stopAt = _now();
    }
    if (row.status != 'complete' && row.taskId != null) {
      final engine =
          row.taskId!.startsWith(_directPrefix) ? _direct : _background;
      try {
        await engine.cancel(row.id);
      } catch (_) {/* ya había terminado */}
    }
    final path = row.filePath;
    if (path == null) return;
    await _deleteFile(path);
    if (!await _storage.isMounted(path)) {
      await dlLeftovers.write([...await dlLeftovers.read(), path]);
    }
  }

  /// Borra lo que quedó en una unidad que no estaba conectada. Solo archivos
  /// apuntados al borrar su fila: nunca lo que la app no reconozca.
  Future<void> _sweepLeftovers() async {
    final paths = await dlLeftovers.read();
    if (paths.isEmpty) return;
    final owned = {for (final d in await all()) d.filePath};
    final left = <String>[];
    for (final path in paths) {
      if (owned.contains(path)) continue;
      if (!await _storage.isMounted(path)) {
        left.add(path);
      } else {
        await _deleteFile(path);
      }
    }
    if (left.length != paths.length) await dlLeftovers.write(left);
  }

  static Future<void> _deleteFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Unidad desconectada o sin permiso: no debe impedir quitar la fila.
    }
  }

  // ---------------------------------------------------------------------
  // Visto: borrar y traer el siguiente
  // ---------------------------------------------------------------------

  /// ¿Se está viendo (aquí o en la TV) el archivo de [row]?
  static bool _inUse(Download row, List<ActivePlayback> watching) =>
      watching.any((w) =>
          w.localPath != null &&
          (w.localPath == row.filePath || w.contentId == row.contentId));

  /// El reproductor avisa de por dónde va. Al pasar del umbral la descarga queda
  /// vista; si el usuario eligió borrar al terminar, se borrará cuando cierre el
  /// vídeo, y con descargas inteligentes entra en cola el episodio siguiente.
  Future<void> markWatchedAndMaybeDelete(
    String contentId,
    Duration position,
    Duration total,
  ) async {
    if (!_policy.isWatched(position, total)) return;
    // Dos listas pueden tener el mismo número: manda el archivo que suena.
    final path = _playback()
        .where((w) => w.contentId == contentId)
        .firstOrNull
        ?.localPath;
    final row = (await all())
            .where((d) => path != null && d.filePath == path)
            .firstOrNull ??
        await findByContentId(contentId);
    // Se repite cada pocos segundos hasta que acaba el vídeo.
    if (row == null || row.status != 'complete' || row.watched) return;
    await (_db.update(_db.downloads)..where((d) => d.id.equals(row.id)))
        .write(const DownloadsCompanion(watched: Value(true)));
    _changed();
    // Un import no se puede volver a descargar: solo lo borra el usuario.
    if (row.imported) return;
    if (await dlSmart.read() && row.contentType == 'series') {
      final loc = await _texts();
      final next = await _catalog.nextOf(row, loc.des_episode_title);
      if (next != null) await enqueueAll([next]);
    }
    if (await dlDeleteWatched.read()) {
      await _addTo(dlPendingDelete, [row.id]);
      _lastPlayback = _playbackSignature();
      await _sweepWatched();
      _tickWhile(await _hasPending());
    }
  }

  Future<bool> _hasPending() async => (await dlPendingDelete.read()).isNotEmpty;

  /// Borra lo pendiente que ya no se esté viendo.
  Future<void> _sweepWatched() async {
    final ids = await dlPendingDelete.read();
    if (ids.isEmpty) return;
    final watching = _playback();
    final done = <int>[];
    for (final raw in ids) {
      final id = int.tryParse(raw);
      final row = id == null ? null : await _rowById(id);
      if (row != null && _inUse(row, watching)) continue;
      if (row != null) await _deleteRow(row);
      if (id != null) done.add(id);
    }
    if (done.isEmpty) return;
    await _removeFrom(dlPendingDelete, done);
    _changed();
  }

  static Future<void> _addTo(PrefKey<List<String>> key, List<int> ids) async {
    if (ids.isEmpty) return;
    await key.write({...await key.read(), for (final id in ids) '$id'}.toList());
  }

  static Future<void> _removeFrom(
      PrefKey<List<String>> key, List<int> ids) async {
    final now = await key.read();
    final left = [
      for (final id in now)
        if (!ids.contains(int.tryParse(id))) id,
    ];
    if (left.length != now.length) await key.write(left);
  }

  // ---------------------------------------------------------------------
  // Vigilancia
  // ---------------------------------------------------------------------

  /// Con trabajo pendiente, mira cada segundo si empieza o acaba una
  /// reproducción (solo lee memoria) y repasa la cola cada 15.
  void _tickWhile(bool busy) {
    if (!busy) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    if (!_autoTick) return;
    _ticker ??=
        Timer.periodic(const Duration(seconds: 1), (_) => unawaited(tick()));
  }

  String _playbackSignature() => [
        for (final w in _playback()) '${w.contentId} ${w.url} ${w.localPath}',
      ].join('\n');

  @visibleForTesting
  Future<void> tick() async {
    final signature = _playbackSignature();
    if (signature != _lastPlayback) {
      _lastPlayback = signature;
      await _sweepWatched();
      await pump();
    } else if (++_ticks % 15 == 0 || !(_closing?.isAfter(_now()) ?? true)) {
      await pump();
    }
  }

  Future<void> _write(
    int id, {
    required String status,
    Value<String?> error = const Value.absent(),
    Value<String?> filePath = const Value.absent(),
    Value<String?> taskId = const Value.absent(),
    Value<int> bytes = const Value.absent(),
    Value<int?> total = const Value.absent(),
  }) async {
    await (_db.update(_db.downloads)..where((d) => d.id.equals(id))).write(
      DownloadsCompanion(
        status: Value(status),
        error: error,
        filePath: filePath,
        taskId: taskId,
        bytesDownloaded: bytes,
        totalBytes: total,
      ),
    );
    _changed();
  }

  /// Heurística anti-página-de-error: si el `Content-Type` final es
  /// text/html, o si los primeros bytes del archivo son literalmente
  /// markup ('<...'), esto no es el vídeo/archivo esperado sino una página
  /// de error del panel (sesión caducada, id inválido, etc).
  Future<bool> _looksLikeHtmlError(
    String path,
    String? mimeType,
  ) async {
    if ((mimeType ?? '').toLowerCase().contains('text/html')) return true;
    try {
      final f = File(path);
      if (!await f.exists()) return true;
      final raf = await f.open();
      List<int> head;
      try {
        head = await raf.read(32);
      } finally {
        await raf.close();
      }
      if (head.isEmpty) return true;
      final text = String.fromCharCodes(head).trimLeft().toLowerCase();
      return text.startsWith('<');
    } catch (_) {
      return false; // no penalizar una descarga buena por un fallo de IO
    }
  }

  /// Una dirección sin extensión puede devolver una lista HLS: el texto se
  /// guardaría como si fuera la película.
  Future<bool> _isPlaylistText(String path) async {
    try {
      final raf = await File(path).open();
      try {
        return String.fromCharCodes(await raf.read(16)).contains('#EXTM3U');
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Espera a que se procese todo lo que han contado los motores.
  @visibleForTesting
  Future<void> settle() async {
    Future<void> events;
    do {
      events = _events;
      await events;
      await pump();
    } while (!identical(events, _events));
  }

  @visibleForTesting
  Future<void> disposeForTesting() async {
    _ticker?.cancel();
    _ticker = null;
    for (final t in _undo.values) {
      t.cancel();
    }
    _undo.clear();
    deleting.value = const {};
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _runs.clear();
    _ready = null;
    _cooling.clear();
    if (PlayerLinks.beforeOpen == yieldTo) PlayerLinks.beforeOpen = null;
  }
}
