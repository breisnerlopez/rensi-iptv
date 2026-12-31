import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/prefs/descubrir_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tmdb_lookup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'discovery_library.dart';
import 'discovery_models.dart';
import 'discovery_storage.dart';
import 'discovery_tmdb.dart';
import 'episode_notifier.dart';
import 'new_episodes.dart';
import 'up_next.dart';

export 'discovery_models.dart';

/// Una fila «Porque viste ‹título›».
@immutable
class BecauseRow {
  const BecauseRow({
    required this.seed,
    required this.id,
    required this.items,
    this.tmdb = const {},
    this.seedCategory,
  });
  final String seed;

  /// Estable: `m:603` o `s:1399`.
  final String id;
  final List<CatalogEntry> items;

  /// [CatalogEntry.key] → id de TMDb con el que se encontró: su sinopsis y su
  /// fondo salen de ahí sin buscar por título.
  final Map<String, int> tmdb;
  final String? seedCategory;
}

/// Empareja un título limpio con TMDb. Null: sin coincidencia fiable.
typedef TitleMatcher = Future<int?> Function(
  String title, {
  int? year,
  required bool series,
  required Locale locale,
});

/// Lo que la ficha enseña de un título: solo lo que el usuario tiene.
@immutable
class RelatedTitles {
  const RelatedTitles({
    this.similar = const [],
    this.saga = const [],
    this.sagaName,
    this.sagaTotal = 0,
  });
  static const none = RelatedTitles();

  final List<CatalogEntry> similar;

  /// Las demás películas de la saga, por orden de estreno.
  final List<CatalogEntry> saga;
  final String? sagaName;

  /// Cuántas tiene la saga en total, contando la de la ficha.
  final int sagaTotal;
  bool get isEmpty => similar.isEmpty && saga.isEmpty;
}

/// Descubrimiento: «Siguiente por ver», «Nuevos episodios», «Porque viste…»,
/// similares y saga. Todo sale de la base local; al proveedor no se le pide nada
/// y a TMDb, una petición por título guardada una semana.
///
/// Uso: `DiscoveryService.instance.start()` al montar el Inicio; escuchar y leer
/// [upNext] y [newEpisodes]. Se rehace solo al cambiar el historial, el catálogo,
/// Mi lista o Trakt. [because] se pide aparte ([loadBecause]) cuando se llega a
/// esa fila.
class DiscoveryService extends ChangeNotifier {
  DiscoveryService({
    AppDatabase? database,
    DiscoveryStorage? storage,
    DiscoveryTmdb? tmdb,
    EpisodeNotifier? notifier,
    Future<List<Playlist>> Function()? playlists,
    Future<TraktKnowledge> Function()? trakt,
    TitleMatcher? matchTitle,
    DateTime Function()? now,
    bool Function()? isTelevision,
  })  : _db = database ?? getIt<AppDatabase>(),
        _storage = storage ?? FileDiscoveryStorage(),
        _notifier = notifier ?? SystemEpisodeNotifier(),
        _playlists = playlists ?? PlaylistService.getPlaylists,
        _traktOverride = trakt,
        _matchTitle = matchTitle ?? _matchLikeDetail,
        _now = now ?? DateTime.now,
        _isTelevision =
            isTelevision ?? (() => ResponsiveHelper.isTelevisionDevice) {
    this.tmdb = tmdb ?? DiscoveryTmdb(storage: _storage);
  }

  static DiscoveryService? _instance;
  static DiscoveryService get instance => _instance ??= DiscoveryService();
  @visibleForTesting
  static set instance(DiscoveryService? v) {
    if (!identical(v, _instance)) _instance?.dispose();
    _instance = v;
  }

  final AppDatabase _db;
  final DiscoveryStorage _storage;
  final EpisodeNotifier _notifier;
  final Future<List<Playlist>> Function() _playlists;
  final Future<TraktKnowledge> Function()? _traktOverride;
  final TitleMatcher _matchTitle;
  final DateTime Function() _now;
  final bool Function() _isTelevision;
  late final DiscoveryTmdb tmdb;
  late final DiscoveryLibrary library = DiscoveryLibrary(_db);
  final NewEpisodesTracker tracker = NewEpisodesTracker();

  /// Tarjetas por fila.
  static const limit = 20;

  /// Series con actividad que se miran como mucho para llenar la fila: quien
  /// lleva años viendo series tiene cientos terminadas por delante.
  static const _maxScan = 200;
  static const _batch = 25;
  static const _maxFollowed = 600;

  /// Una serie sin episodios descargados de la que no se puede saber si está
  /// terminada solo se propone si se vio hace poco.
  static const _openFor = Duration(days: 45);

  List<UpNextItem> _upNext = const [];
  List<UpNextItem> get upNext => [
        for (final i in _upNext) if (_mayShow(i.version.categoryId)) i,
      ];
  List<NewEpisodesItem> _newEpisodes = const [];
  List<NewEpisodesItem> get newEpisodes => [
        for (final i in _newEpisodes) if (_mayShow(i.version.categoryId)) i,
      ];
  List<BecauseRow> _because = const [];
  List<BecauseRow> get because => [
        for (final r in _because)
          if (_mayShow(r.seedCategory))
            if ([
              for (final e in r.items) if (_mayShow(e.categoryId)) e,
            ]
                case final items when items.length >= _becauseMin)
              BecauseRow(
                  seed: r.seed,
                  id: r.id,
                  items: items,
                  tmdb: r.tmdb,
                  seedCategory: r.seedCategory),
      ];

  /// Lo calculado se vuelve a filtrar al enseñarlo: bloquear u ocultar una
  /// categoría vale desde ese instante, sin esperar al siguiente cálculo.
  bool _mayShow(String? category) {
    final prefs = _prefs;
    if (category == null || prefs == null) return true;
    List<String> list(String k) => prefs.getStringList(k) ?? const [];
    if (list('hidden_categories').contains(category)) {
      return false;
    }
    if (ParentalService.instance.isUnlocked) return true;
    final locked = list('locked_categories');
    // Si la lista cambió desde el cálculo, no se sabe si ya hay PIN: se tapa.
    return !locked.contains(category) ||
        !_hasPin && setEquals(locked.toSet(), _locked);
  }

  SharedPreferences? _prefs;
  bool _hasPin = true;
  Set<String> _locked = const {};

  /// Ya hubo un primer cálculo: una lista vacía es que no hay nada.
  bool _ready = false;
  bool get ready => _ready;

  /// Preferencia de avisos. Null: aún no se le ha preguntado.
  bool? _notify;
  bool? get notificationsEnabled => _notify;

  /// Hay que ofrecer «Avisarme»: móvil, con novedades y sin respuesta todavía.
  bool get canOfferNotifications =>
      _ready &&
      _notify == null &&
      !_denied &&
      !_isTelevision() &&
      newEpisodes.isNotEmpty;

  /// Permiso negado en esta sesión: no insistir hasta la próxima.
  bool _denied = false;

  /// La fila del Inicio. Con «Seguir viendo» a la vista, lo que quedó a medias
  /// en la lista activa ya está ahí: no se repite.
  List<UpNextItem> upNextRow({bool besideContinueWatching = true}) => [
        for (final i in upNext)
          if (!besideContinueWatching ||
              i.kind != UpNextAction.resume ||
              i.state?.origin == EvidenceOrigin.trakt ||
              !i.isFrom(AppState.currentPlaylist))
            i,
      ];

  // ── Ciclo de vida ─────────────────────────────────────────────────────────

  final List<StreamSubscription<dynamic>> _subs = [];
  bool _started = false, _disposed = false;
  Timer? _debounce;
  bool _detectDue = true;
  DateTime? _traktSync;
  TraktService? _traktService;

  /// Engancha los avisos de cambio y hace el primer cálculo. Se puede llamar las
  /// veces que haga falta.
  Future<void> start() async {
    if (_started) return refreshIfStale();
    _started = true;
    void on(String event, {bool detect = false}) =>
        _subs.add(EventBus().on<dynamic>(event).listen((_) {
          if (detect) _detectDue = true;
          _soon();
        }));
    on('history_changed');
    on('favorites_changed', detect: true);
    on('catalogue_changed', detect: true);
    on('backup_restored', detect: true);
    _subs.add(_db
        .tableUpdates(TableUpdateQuery.onAllTables(
            [_db.episodes, _db.m3uEpisodes, _db.playlists]))
        .listen((_) {
      _detectDue = true;
      _soon(const Duration(seconds: 3));
    }));
    try {
      _traktService = TraktService.instance..addListener(_onTrakt);
      _traktSync = _traktService!.lastSyncAt;
    } catch (_) {
      // Sin Trakt se sigue con lo local.
    }
    await refresh();
  }

  void _onTrakt() {
    final at = _traktService?.lastSyncAt;
    if (at == _traktSync) return;
    _traktSync = at;
    _soon();
  }

  bool _stale = false;

  void _soon([Duration after = const Duration(seconds: 1)]) {
    if (_disposed) return;
    _stale = true;
    _debounce?.cancel();
    // Sin nadie mirando, [start] o [refreshIfStale] lo harán al volver.
    if (!hasListeners) return;
    _debounce = Timer(after, () {
      // El reproductor guarda su avance cada pocos segundos. Nadie mira el
      // Inicio mientras tanto, y la TV necesita la CPU para el vídeo.
      if (PlayerState.isPlayerActive) return _soon(const Duration(seconds: 5));
      unawaited(refresh());
    });
  }

  /// Al volver a la vista: el PIN pudo abrirse o cerrarse y las categorías
  /// ocultarse sin que nadie avise.
  Future<void> refreshIfStale() async {
    if (_stale || !_ready || _scopeKey != await _currentScopeKey()) {
      await refresh();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!_disposed && !hasListeners) _debounce?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _traktService?.removeListener(_onTrakt);
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ── Ámbito ────────────────────────────────────────────────────────────────

  String? _scopeKey;

  /// Como el catálogo: sin PIN puesto, «bloqueada» no significa nada. Si no se
  /// puede saber, se supone que lo hay.
  Future<Set<String>> _excluded() async {
    _prefs = await SharedPreferences.getInstance();
    _locked = (await UserPreferences.getLockedCategories()).toSet();
    try {
      _hasPin = await ParentalService.instance.hasPin();
    } catch (_) {
      _hasPin = true;
    }
    return {
      ...await UserPreferences.getHiddenCategories(),
      if (!ParentalService.instance.isUnlocked && _hasPin) ..._locked,
    };
  }

  Future<String> _currentScopeKey() async =>
      '${AppState.currentPlaylist?.id}|'
      '${((await _excluded()).toList()..sort()).join(',')}|'
      '${(_locked.toList()..sort()).join(',')}';

  Future<DiscoveryScope> scope() async {
    final active = AppState.currentPlaylist;
    final all = await _playlists();
    return DiscoveryScope(
      playlists: [
        for (final p in all) if (p.id == active?.id) p,
        for (final p in all) if (p.id != active?.id) p,
      ],
      activeId: active?.id,
      excluded: await _excluded(),
      locked: _locked,
      adult: await library.adultCategories(),
      matches: await _manualMatches(),
    );
  }

  /// Coincidencias corregidas a mano en las fichas.
  static Future<Map<String, int>> _manualMatches() async {
    try {
      final raw = (await SharedPreferences.getInstance()).get('tmdb.matches');
      final json = raw is String ? jsonDecode(raw) : null;
      return {
        if (json is Map)
          for (final e in json.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<TraktKnowledge> _trakt(DiscoveryScope s) async {
    if (_traktOverride case final f?) return f();
    try {
      final t = TraktService.instance;
      await t.load();
      // Con la sesión caducada, lo último que se supo sigue siendo cierto.
      final on = t.settings.enabled &&
          (t.status == TraktStatus.connected ||
              t.status == TraktStatus.needsReconnect);
      return TraktKnowledge.of(
        t.store,
        history: on && t.settings.history,
        progress: on && t.settings.progress,
        playlists: {for (final p in s.playlists) p.id},
      );
    } catch (e) {
      debugPrint('[descubrir] Trakt: ${scrubCredentials(e)}');
      return TraktKnowledge.none;
    }
  }

  // ── Cálculo ───────────────────────────────────────────────────────────────

  Future<void>? _running;
  bool _again = false;
  bool _loaded = false;

  /// Rehace «Siguiente por ver» y «Nuevos episodios». Las llamadas que lleguen
  /// mientras calcula se juntan en una sola pasada más.
  Future<void> refresh() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _compute();
        } while (_again && !_disposed);
      } finally {
        _running = null;
      }
    }();
  }

  Future<void> _compute() async {
    _stale = false;
    try {
      if (!_loaded) {
        tracker.load(await _storage.read('episodes'));
        _dismissed = _decodeDismissed(await discoveryDismissed.read());
        _loaded = true;
      }
      _notify = await discoveryNotify.readOrNull();
      // Llegó en una copia, o se activó en Ajustes, y este teléfono no ha dado
      // permiso: se vuelve a ofrecer.
      if (_notify == true && !_isTelevision() && !await _notifier.hasPermission()) {
        _notify = null;
      }
      final key = await _currentScopeKey();
      final s = await scope();
      // Con otro ámbito, lo de antes no vale ni aunque el recálculo falle.
      if (_becauseKey != null && _becauseScope != key) _dropBecause();
      final trakt = await _trakt(s);
      final detect = _detectDue;
      _detectDue = false;
      if (detect) await _detect(s, trakt);
      final next = await computeUpNext(s, trakt);
      final fresh = await _buildNewEpisodes(s, trakt);
      if (_disposed) return;
      _scopeKey = key;
      _upNext = next;
      _newEpisodes = fresh;
      _ready = true;
      _changed();
      if (detect) await _announce(s);
      if (await _verifyOpen(next, s) && !_disposed) {
        _upNext = await computeUpNext(s, trakt);
        _changed();
      }
    } catch (e) {
      // El Inicio sigue siendo el Inicio sin estas filas.
      debugPrint('[descubrir] ${scrubCredentials(e)}');
      if (!_ready && !_disposed) {
        _ready = true;
        _changed();
      }
    }
  }

  /// La fila completa: lo último que se vio, primero.
  @visibleForTesting
  Future<List<UpNextItem>> computeUpNext(
    DiscoveryScope s,
    TraktKnowledge trakt, {
    int max = limit,
  }) async {
    final byKey = <String, SeriesAnchor>{};
    for (final a in [
      ...await library.startedSeries(s),
      ...await library.traktSeries(s, trakt),
    ]) {
      final old = byKey[a.key];
      if (old == null || a.at.isAfter(old.at)) byKey[a.key] = a;
    }
    final anchors = byKey.values.toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final now = _now();
    final claimed = <String>{};
    final out = <UpNextItem>[];
    final end = anchors.length < _maxScan ? anchors.length : _maxScan;
    for (var i = 0; i < end && out.length < max; i += _batch) {
      final part = anchors.sublist(i, i + _batch < end ? i + _batch : end);
      for (final w in await library.works(part, s, trakt, claimed: claimed)) {
        final item = UpNextRule.decide(w, now: now);
        if (item == null || _isDismissed(item)) continue;
        if (item.kind == UpNextAction.open && !await _worthOpening(item, now)) {
          continue;
        }
        out.add(item);
      }
    }
    // Una obra puede tener actividad más reciente en otra copia.
    out.sort((a, b) => b.lastActivity.compareTo(a.lastActivity));
    return out.length > max ? out.sublist(0, max) : out;
  }

  // ── Series sin episodios descargados ──────────────────────────────────────

  final Set<int> _verified = {};

  /// ¿Queda algo por ver? Se sabe por TMDb (lo ya consultado, sin red) y, si no,
  /// se supone que sí cuando es reciente.
  Future<bool> _worthOpening(UpNextItem i, DateTime now) async {
    if (i.state != null) return true; // a medias
    final id = i.version.tmdb, last = i.last;
    if (id != null && last != null) {
      final r = await tmdb.related(id,
          series: true, locale: _locale, cachedOnly: true);
      final aired = r?.lastAired;
      if (aired != null) return compareEpisodes(last, aired) < 0;
    }
    return now.difference(i.lastActivity) < _openFor;
  }

  /// Pregunta a TMDb por las dudosas, pocas por vuelta. True si se aprendió algo.
  Future<bool> _verifyOpen(List<UpNextItem> items, DiscoveryScope s) async {
    final ids = [
      for (final i in items)
        if (i.kind == UpNextAction.open && i.version.tmdb != null)
          if (i.work.versions.every((v) =>
              s.isPublic(v.playlist.id, v.categoryId, series: true)))
            if (!_verified.contains(i.version.tmdb)) i.version.tmdb!,
    ];
    if (ids.isEmpty || !await tmdb.isAvailable) return false;
    var learned = false;
    for (final id in ids.take(8)) {
      _verified.add(id);
      final r = await tmdb.related(id, series: true, locale: _locale);
      learned |= r?.lastAired != null;
    }
    return learned;
  }

  /// Lo que hace el aviso `catalogue_changed`, sin esperar al temporizador.
  @visibleForTesting
  void debugCatalogueChanged() => _detectDue = true;

  // ── Quitar de la fila ─────────────────────────────────────────────────────

  Map<String, int> _dismissed = {};

  static Map<String, int> _decodeDismissed(String raw) {
    try {
      final j = jsonDecode(raw);
      return {
        if (j is Map)
          for (final e in j.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  bool _isDismissed(UpNextItem i) => i.work.keys.any((k) {
        final at = _dismissed[k];
        // Volver a verla la devuelve a la fila.
        return at != null && at >= i.lastActivity.millisecondsSinceEpoch;
      });

  /// «Quitar de Siguiente por ver». No toca el historial ni Trakt.
  Future<void> dismiss(UpNextItem item) async {
    final now = _now().millisecondsSinceEpoch;
    for (final k in item.work.keys) {
      _dismissed[k] = now;
    }
    if (_dismissed.length > 600) {
      final old = _dismissed.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final e in old.take(_dismissed.length - 500)) {
        _dismissed.remove(e.key);
      }
    }
    _upNext = [for (final i in _upNext) if (!identical(i, item)) i];
    _changed();
    await discoveryDismissed.write(jsonEncode(_dismissed));
  }

  Future<void> undoDismiss(UpNextItem item) async {
    item.work.keys.forEach(_dismissed.remove);
    await discoveryDismissed.write(jsonEncode(_dismissed));
    await refresh();
  }

  /// Antes de reproducir algo que quedó a medias en otra fuente o en otro
  /// aparato: deja la posición donde el reproductor la busca. Es lo mismo que
  /// hace la sincronización de Trakt con los episodios que ya conoce.
  Future<void> preparePlayback(UpNextItem item) async {
    final h = item.toWatchHistory();
    final s = item.state;
    if (h == null || s == null || item.kind != UpNextAction.resume) return;
    if (s.versionKey == item.version.key) return; // ya está en su sitio
    final position = item.resumePosition, total = h.totalDuration;
    if (position == null || total == null || total <= Duration.zero) return;
    final service = WatchHistoryService();
    final own = await service.getWatchHistory(h.playlistId, h.streamId);
    if (own != null && own.lastWatched.isAfter(s.at)) return;
    await service.saveWatchHistory(WatchHistory(
      playlistId: h.playlistId,
      contentType: h.contentType,
      streamId: h.streamId,
      seriesId: h.seriesId,
      watchDuration: position,
      totalDuration: total,
      lastWatched: s.at,
      imagePath: own?.imagePath ?? h.imagePath,
      title: own == null || own.title.isEmpty ? h.title : own.title,
      containerExtension: own?.containerExtension,
      providerId: own?.providerId,
    ));
  }

  // ── Episodios nuevos ──────────────────────────────────────────────────────

  Future<void> _detect(DiscoveryScope s, TraktKnowledge trakt) async {
    final anchors = <String, SeriesAnchor>{};
    for (final a in [
      ...await library.startedSeries(s),
      ...await library.favoriteSeries(s),
    ]) {
      if (anchors.length >= _maxFollowed) break;
      anchors.putIfAbsent(a.key, () => a);
    }
    if (anchors.isEmpty) return;
    final groups =
        await library.followed(anchors.values.toList(), s, trakt);
    final all = [for (final g in groups) ...g];
    final marks = await library.episodeMarks(all);
    final dates = await library.detailDates(all);
    final followed = [
      for (final g in groups)
        FollowedSeries(versions: g, marks: marks, detailDates: dates),
    ];
    // Solo se leen los episodios de lo que cambió. En la primera vuelta son
    // todas: por bloques, para no juntarlos en memoria.
    final episodes = <String, Set<EpisodeKey>>{};
    for (var i = 0; i < followed.length; i += 50) {
      final part = followed.sublist(
          i, i + 50 < followed.length ? i + 50 : followed.length);
      final read = await library.episodesOf(tracker.needEpisodes(part));
      for (final e in read.entries) {
        episodes[e.key] = {for (final x in e.value) x.key};
      }
    }
    if (tracker.update(followed, episodes,
        now: _now(),
        panels: await library.panelChanges(s, tracker.panelSeen))) {
      await _storage.save('episodes', tracker.toJson());
    }
  }

  Future<List<NewEpisodesItem>> _buildNewEpisodes(
    DiscoveryScope s,
    TraktKnowledge trakt,
  ) async {
    if (tracker.found.isEmpty) return const [];
    final found = [...tracker.found]..sort((a, b) => b.at.compareTo(a.at));
    final byTrack = {for (final f in found) f.track: f};
    final works = await library.works(
      [for (final f in found.take(60)) SeriesAnchor(f.playlistId, f.seriesId, f.at)],
      s,
      trakt,
      claimed: {},
    );
    final out = <NewEpisodesItem>[];
    for (final w in works) {
      final mine = [
        for (final v in w.versions)
          if (byTrack[NewEpisodesTracker.trackKey(v)] case final f?) (v, f),
      ];
      if (mine.isEmpty) continue;
      final keys = {for (final (_, f) in mine) ...f.keys};
      final unseen = [
        for (final k in keys)
          if (w.states[k]?.status != EpisodeStatus.watched) k,
      ]..sort(compareEpisodes);
      if (keys.isNotEmpty && unseen.isEmpty) continue; // ya los vio
      final (version, _) = mine.firstWhere((m) => m.$2.keys.isNotEmpty,
          orElse: () => mine.first);
      out.add(NewEpisodesItem(
        work: w,
        version: version,
        episodes: unseen,
        known: unseen.isEmpty
            ? null
            : w.episodes[version.key]
                ?.where((e) => e.key == unseen.first)
                .firstOrNull,
        detectedAt:
            mine.map((m) => m.$2.at).reduce((a, b) => a.isAfter(b) ? a : b),
      ));
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Quita la tarjeta: ya se miró, o el usuario no la quiere ver.
  Future<void> dismissNew(NewEpisodesItem item) async {
    if (!tracker.dismiss(item.work.versions)) return;
    _newEpisodes = [
      for (final i in _newEpisodes) if (!identical(i, item)) i,
    ];
    _changed();
    await _storage.save('episodes', tracker.toJson());
  }

  /// Respuesta a «Avisarme». Devuelve si los avisos quedaron activos: el sistema
  /// puede negar el permiso.
  Future<bool> setNotifications(bool on) async {
    final ok = on && await _notifier.requestPermission();
    // Una negativa del sistema no es un «no quiero» del usuario.
    _denied = on && !ok;
    _notify = _denied ? null : ok;
    if (!_denied) await discoveryNotify.write(ok);
    _changed();
    return ok;
  }

  Future<void> _announce(DiscoveryScope s) async {
    final wanted = _notify == true && !_isTelevision();
    final fresh = [
      for (final f in tracker.found) if (!f.notified) f,
    ];
    if (fresh.isEmpty) return;
    if (wanted) {
      final l10n = await _l10n();
      var shown = 0;
      // Solo de lo que está en la fila, y nunca de lo protegido, aunque ahora
      // esté abierto el PIN: el aviso se queda en la pantalla de bloqueo.
      for (final i in _newEpisodes) {
        if (!i.work.versions.every((v) =>
            s.isPublic(v.playlist.id, v.categoryId, series: true))) {
          continue;
        }
        final mine = fresh.any((f) => i.work.versions
            .any((v) => NewEpisodesTracker.trackKey(v) == f.track));
        // En Xtream los episodios se conocen al abrir la ficha: avisar entonces
        // sería contarle lo que está mirando.
        if (!mine || i.episodes.isNotEmpty && !i.version.isM3u) continue;
        if (++shown > 5) break;
        await _notifier.show(
          id: 0x5e000000 | (i.id.codeUnits.fold(7, (h, c) => h * 31 + c) & 0xffffff),
          title: l10n.dsc_notify_title(i.title),
          body: i.episodes.isEmpty
              ? l10n.dsc_notify_updated
              : l10n.dsc_notify_episodes(i.episodes.length,
                  l10n.dsc_episode_code(i.episodes.first.$1, i.episodes.first.$2)),
          channelName: l10n.dsc_new_episodes,
        );
      }
    }
    for (final f in fresh) {
      f.notified = true;
    }
    await _storage.save('episodes', tracker.toJson());
  }

  static Future<AppLocalizations> _l10n() async {
    final saved = await UserPreferences.getLocale();
    final code = saved ?? PlatformDispatcher.instance.locale.languageCode;
    try {
      return lookupAppLocalizations(Locale(code));
    } catch (_) {
      return lookupAppLocalizations(const Locale('en'));
    }
  }

  // ── Similares, saga y «Porque viste…» ─────────────────────────────────────

  /// Idioma de los títulos de TMDb; lo fija la pantalla que pide los datos.
  Locale _locale = PlatformDispatcher.instance.locale;

  /// Similares y saga de [item], solo lo que hay en las fuentes. Vacío sin clave
  /// de TMDb, sin red o sin coincidencia fiable: la ficha se queda con lo suyo.
  ///
  /// De una categoría de adultos, oculta o bloqueada no se pregunta nada, ni con
  /// el PIN abierto.
  ///
  /// [tmdbId]: el que la ficha ya haya resuelto.
  Future<RelatedTitles> relatedTo({
    required String playlistId,
    required String id,
    required bool series,
    required Locale locale,
    int? tmdbId,
    int max = 20,
  }) async {
    _locale = locale;
    try {
      if (!await tmdb.isAvailable) return RelatedTitles.none;
      final s = await scope();
      // El usuario dijo que ninguna coincidencia es correcta.
      if (s.matches['$playlistId|${series ? 'tv' : 'movie'}|$id'] == 0) {
        return RelatedTitles.none;
      }
      final trakt = await _trakt(s);
      final self = await library.titleOf(s, trakt,
          playlistId: playlistId, id: id, series: series);
      if (self == null) return RelatedTitles.none;
      final known = tmdbId ??
          self.tmdb ??
          await _identify(self.title,
              year: self.year, series: series, locale: locale);
      if (known == null || known <= 0) return RelatedTitles.none;
      final r = await tmdb.related(known, series: series, locale: locale);
      if (r == null) return RelatedTitles.none;

      TmdbSaga? saga;
      if (r.collectionId != null) {
        saga = await tmdb.saga(r.collectionId!, locale: locale);
      }
      final parts = [
        for (final p in saga?.parts ?? const <WantedTitle>[])
          if (p.tmdb != known) p,
      ];
      final inSaga = {for (final p in parts) p.tmdb};
      final wanted = [
        ...parts,
        for (final w in r.recommended)
          if (!inSaga.contains(w.tmdb) && w.tmdb != known) w,
      ];
      final have = await library.find(wanted, s, trakt, series: series);
      // Una copia de la propia ficha con otro id no es «similar».
      have.removeWhere((_, e) => e.playlist.id == playlistId && e.id == id);
      return RelatedTitles(
        similar: [
          for (final w in r.recommended)
            if (!inSaga.contains(w.tmdb))
              if (have[w.tmdb] case final CatalogEntry e) e,
        ].take(max).toList(),
        saga: [
          for (final p in parts)
            if (have[p.tmdb] case final CatalogEntry e) e,
        ],
        sagaName: saga?.name,
        sagaTotal: saga?.parts.length ?? 0,
      );
    } catch (e) {
      debugPrint('[descubrir] similares: ${scrubCredentials(e)}');
      return RelatedTitles.none;
    }
  }

  static const _becauseRows = 2, _becauseMin = 4, _becauseMax = 15;
  static const _becauseEvery = Duration(minutes: 15);
  DateTime? _becauseAt;
  String? _becauseKey, _becauseScope;
  Future<void>? _becauseRun;

  /// Título limpio → id de TMDb, o fecha (negativa) hasta la que no se busca. Por
  /// título y no por ficha: en M3U los ids cambian en cada actualización.
  Map<String, int> _learned = {};
  bool _learnedLoaded = false;

  Future<void> _loadLearned() async {
    if (_learnedLoaded) return;
    _learnedLoaded = true;
    final j = await _storage.read('ids');
    _learned = {
      for (final e in (j ?? const {}).entries)
        if (e.value is int) e.key: e.value as int,
      ..._learned,
    };
  }

  /// Id de TMDb de un título YA LIMPIO, por la vía de las fichas. Lo encontrado
  /// se guarda; lo que no, tampoco se vuelve a buscar en [_missFor]. [budget]:
  /// búsquedas nuevas que quedan en una tanda; espaciadas, y sin tope si lo pide
  /// el usuario al abrir una ficha.
  Future<int?> _identify(
    String title, {
    int? year,
    required bool series,
    required Locale locale,
    List<int>? budget,
  }) async {
    if (title.isEmpty) return null;
    await _loadLearned();
    final key = '${series ? 's' : 'm'}|${title.toLowerCase()}|${year ?? ''}';
    final now = _now().millisecondsSinceEpoch;
    final hit = _learned[key];
    if (hit != null && (hit > 0 || -hit > now)) return hit > 0 ? hit : null;
    if (budget != null) {
      if (budget.first <= 0) return null;
      budget.first--;
      await Future<void>.delayed(_searchGap);
    }
    final id = await _matchTitle(title,
        year: year, series: series, locale: locale);
    // Sin red también llega null: por eso no se da por perdido mucho tiempo.
    await _learn(key, id ?? -(now + _missFor.inMilliseconds));
    return id;
  }

  static const _missFor = Duration(hours: 12);
  static const _searchGap = Duration(milliseconds: 250);
  static const _searchesPerRound = 6;

  Future<void> _learn(String key, int value) async {
    if (_learned[key] == value) return;
    _learned
      ..remove(key)
      ..[key] = value;
    while (_learned.length > 500) {
      _learned.remove(_learned.keys.first);
    }
    await _storage.save('ids', _learned);
  }

  /// La misma función, y la misma caché, con la que las fichas buscan su reparto.
  static Future<int?> _matchLikeDetail(
    String title, {
    int? year,
    required bool series,
    required Locale locale,
  }) async =>
      (await resolveTmdbDetail(
        title: title,
        mediaType: series ? TmdbMediaType.tv : TmdbMediaType.movie,
        locale: locale,
        year: year,
      ))
          ?.id;

  void _dropBecause() {
    _becauseAt = null;
    _becauseKey = null;
    if (_because.isEmpty) return;
    _because = const [];
    _changed();
  }

  /// Prepara «Porque viste…». Llamar al llegar a esa zona del Inicio: es lo único
  /// que puede necesitar red. No repite el trabajo antes de 15 minutos salvo que
  /// cambie lo que se puede enseñar.
  Future<void> loadBecause(Locale locale) =>
      _becauseRun ??= _loadBecause(locale).whenComplete(() => _becauseRun = null);

  Future<void> _loadBecause(Locale locale) async {
    _locale = locale;
    final scopeKey = await _currentScopeKey();
    if (_becauseKey != null && _becauseScope != scopeKey) _dropBecause();
    final key = '$scopeKey|$locale';
    final at = _becauseAt;
    if (at != null &&
        _becauseKey == key &&
        _now().difference(at).abs() < _becauseEvery) {
      return;
    }
    try {
      if (!await tmdb.isAvailable) {
        if (_because.isNotEmpty) {
          _because = const [];
          _changed();
        }
        return;
      }
      _becauseAt = _now();
      _becauseKey = key;
      _becauseScope = scopeKey;
      final searches = [_searchesPerRound];
      final s = await scope();
      final trakt = await _trakt(s);
      final seeds = <(WatchedMovie, bool)>[
        for (final m in await library.watchedMovies(s, trakt)) (m, false),
      ];
      final started = await library.startedSeries(s);
      for (final a in started.take(12)) {
        final g = (await library.followed([a], s, trakt)).firstOrNull;
        if (g == null ||
            !g.every((v) =>
                s.isPublic(v.playlist.id, v.categoryId, series: true))) {
          continue; // oculta, protegida o ya no está
        }
        final v = g.first;
        seeds.add((
          WatchedMovie(
              title: v.title,
              year: v.year,
              tmdb: v.tmdb,
              at: a.at,
              key: a.key,
              category: v.categoryId),
          true,
        ));
      }
      seeds.sort((a, b) => b.$1.at.compareTo(a.$1.at));

      final rows = <BecauseRow>[];
      final shown = <String>{};
      final used = <int>{};
      for (final (seed, series) in seeds.take(10)) {
        if (rows.length >= _becauseRows || _disposed) break;
        final [pid, own] = _splitKey(seed.key);
        if (s.matches['$pid|${series ? 'tv' : 'movie'}|$own'] == 0) continue;
        final id = seed.tmdb ??
            await _identify(seed.title,
                year: seed.year,
                series: series,
                locale: locale,
                budget: searches);
        if (id == null || !used.add(series ? -id : id)) continue;
        final r = await tmdb.related(id, series: series, locale: locale);
        if (r == null || r.recommended.isEmpty) continue;
        final have = await library.find(r.recommended, s, trakt, series: series);
        final items = [
          for (final w in r.recommended)
            if (have[w.tmdb] case final CatalogEntry e)
              // Lo que ya vio o tiene empezado no es una propuesta.
              if (!e.watched && e.progress == null && !shown.contains(e.key)) e,
        ].take(_becauseMax).toList();
        if (items.length < _becauseMin) continue;
        shown.addAll(items.map((e) => e.key));
        rows.add(BecauseRow(
            seed: seed.title,
            id: '${series ? 's' : 'm'}:$id',
            items: items,
            tmdb: {for (final e in have.entries) e.value.key: e.key},
            seedCategory: seed.category));
      }
      if (_disposed) return;
      // Con la red caída se conserva lo que hubiera.
      if (rows.isNotEmpty || _because.isEmpty || seeds.isEmpty) {
        _because = rows;
        _changed();
      }
      unawaited(tmdb.prune());
    } catch (e) {
      debugPrint('[descubrir] porque viste: ${scrubCredentials(e)}');
    }
  }

  static List<String> _splitKey(String key) {
    final i = key.indexOf('|');
    return [key.substring(0, i), key.substring(i + 1)];
  }

  // ── Abrir ─────────────────────────────────────────────────────────────────

  /// Fila completa para abrir la ficha de [e]. Null si ya no está.
  Future<ContentItem?> resolve(CatalogEntry e, {required bool series}) =>
      library.repository(e.playlist, series: series).resolve(e);

  Future<ContentItem?> resolveSeries(SeriesVersion v) => resolve(
        CatalogEntry(
          playlist: v.playlist,
          id: v.id,
          rawName: v.name,
          title: v.title,
          image: v.cover ?? '',
        ),
        series: true,
      );
}
