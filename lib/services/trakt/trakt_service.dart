import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import 'playback_events.dart';
import 'trakt_auth.dart';
import 'trakt_client.dart';
import 'trakt_endpoints.dart';
import 'trakt_library.dart';
import 'trakt_match.dart';
import 'trakt_models.dart';
import 'trakt_outbox.dart';
import 'trakt_scrobbler.dart';
import 'trakt_store.dart';
import 'trakt_sync.dart';

enum TraktStatus {
  loading,

  /// Compilación sin identificador y sin uno propio.
  notConfigured,
  disconnected,
  connected,

  /// Trakt ya no acepta la sesión: hay que volver a conectar.
  needsReconnect,
}

/// Ajustes de Trakt; todos viajan en la copia de seguridad.
class TraktSettings {
  const TraktSettings({
    this.enabled = true,
    this.scrobble = true,
    this.history = true,
    this.progress = true,
    this.watchlist = true,
  });
  final bool enabled;
  final bool scrobble;
  final bool history;
  final bool progress;
  final bool watchlist;

  static Future<TraktSettings> load() async => TraktSettings(
        enabled: await UserPreferences.getTraktEnabled(),
        scrobble: await UserPreferences.getTraktSyncScrobble(),
        history: await UserPreferences.getTraktSyncHistory(),
        progress: await UserPreferences.getTraktSyncProgress(),
        watchlist: await UserPreferences.getTraktSyncWatchlist(),
      );

  TraktSyncOptions get sync => TraktSyncOptions(
        history: history,
        progress: progress,
        watchlist: watchlist,
      );
}

/// Fachada de Trakt: lo único que usan las pantallas y el resto de la app.
class TraktService extends ChangeNotifier
    with WidgetsBindingObserver
    implements TraktScrobbleSink {
  TraktService({
    http.Client? httpClient,
    TraktTokenStore? tokens,
    TraktStorage? storage,
    AppDatabase? database,
    TraktPosterLookup? posterOf,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  })  : _http = httpClient ?? http.Client(),
        _tokens = tokens ?? const SecureTraktTokenStore(),
        store = TraktStore(storage ?? FileTraktStorage()),
        _database = database,
        _posterOf = posterOf ?? _tmdbPoster,
        _delay = delay,
        _now = now ?? DateTime.now;

  static TraktService? _instance;
  static TraktService get instance => _instance ??= TraktService();
  @visibleForTesting
  static set instance(TraktService? value) => _instance = value;

  static const syncEvery = Duration(hours: 6);

  final http.Client _http;
  final TraktTokenStore _tokens;
  final TraktStore store;
  final AppDatabase? _database;
  final TraktPosterLookup _posterOf;
  final Future<void> Function(Duration)? _delay;
  final DateTime Function() _now;

  late final TraktAuth auth = TraktAuth(
    config: const TraktConfig(clientId: ''),
    httpClient: _http,
    store: _tokens,
    now: _now,
  );
  late final TraktClient client = TraktClient(
    auth: auth,
    httpClient: _http,
    delay: _delay,
    now: _now,
  );
  late final TraktOutbox outbox =
      TraktOutbox(store: store, client: client, now: _now);
  late final TraktLibrary library =
      TraktLibrary(_database ?? getIt<AppDatabase>(), store);
  late final TraktSync _sync = TraktSync(
    store: store,
    client: client,
    outbox: outbox,
    library: library,
    posterOf: _posterOf,
    now: _now,
  );

  TraktStatus _status = TraktStatus.loading;
  TraktStatus get status => _status;
  bool get isConnected => _status == TraktStatus.connected;

  TraktSettings _settings = const TraktSettings();
  TraktSettings get settings => _settings;

  /// Fallo de la última sincronización, o null si fue bien.
  TraktErrorKind? lastError;

  /// Vista previa pendiente de respuesta en la primera sincronización.
  TraktUploadPlan plan = TraktUploadPlan.empty;

  bool _syncing = false;
  bool get syncing => _syncing;
  Future<void>? _loading;
  Future<void>? _run;
  bool _started = false;
  bool _disposed = false;
  PlaybackEvents? _events;
  TraktScrobbler? _scrobbler;
  Timer? _syncTimer, _retryTimer, _episodesTimer;
  final List<StreamSubscription<dynamic>> _subs = [];
  DateTime? _positionsAt;

  String get username => store.username;
  DateTime? get lastSyncAt => store.lastSyncAt;
  int get pendingCount => store.outbox.length;
  List<TraktUnmatched> get unmatched => List.unmodifiable(store.unmatched);

  /// Vistos que «Deshacer» quitaría: los del último envío masivo.
  int get undoable => store.session == 0
      ? 0
      : store.sent.where((s) => s.session == store.session).length;

  static Future<String?> _tmdbPoster(TraktTitle t) async {
    final d = await TmdbService().detail(
      t.tmdb,
      t.isShow ? TmdbMediaType.tv : TmdbMediaType.movie,
      allowOriginalLanguageFallback: false,
    );
    return d.posterPath;
  }

  // ── Arranque ──────────────────────────────────────────────────────────────

  /// Lee configuración, cuenta y estado guardado. Sin red. Idempotente.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    auth.config = await TraktConfig.load();
    _settings = await TraktSettings.load();
    await store.load();
    try {
      auth.userAgent =
          'RensiIPTV/${(await PackageInfo.fromPlatform()).version}';
    } catch (_) {
      // Sin complemento (tests): se queda el nombre a secas.
    }
    await _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final tokens = await auth.tokens();
    _status = store.needsReconnect
        ? TraktStatus.needsReconnect
        : tokens != null
            ? TraktStatus.connected
            : auth.config.isConfigured
                ? TraktStatus.disconnected
                : TraktStatus.notConfigured;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Llamar UNA vez al arrancar la app: engancha la reproducción y programa las
  /// sincronizaciones (al abrir, cada 6 h y al volver a primer plano).
  Future<void> start({PlaybackEvents? events}) async {
    if (_started) return;
    _started = true;
    final playback = _events = events ?? LegacyPlaybackEvents();
    _scrobbler = TraktScrobbler(events: playback, sink: this);
    WidgetsBinding.instance.addObserver(this);
    _subs.add(library.episodesChanged.listen((_) => _onEpisodes()));
    // Un deseo nuevo o quitado debe llegar sin esperar seis horas.
    _subs.add(EventBus()
        .on<dynamic>('tmdb_wishlist_changed')
        .listen((_) => _syncSoon()));
    // Catálogo nuevo: los títulos sin identificar se vuelven a buscar en él.
    _subs.add(EventBus()
        .on<dynamic>('catalogue_changed')
        .listen((_) => store.scannedTitles.clear()));
    _syncTimer = Timer.periodic(syncEvery, (_) => syncNow());
    await load();
    await syncNow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final last = store.lastSyncAt;
    if (last == null || _now().difference(last) >= syncEvery) {
      syncNow();
    } else {
      flushOutbox();
    }
  }

  Timer? _soon;
  void _syncSoon() {
    if (_syncing || !isConnected) return; // lo causó la propia sincronización
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 20), syncNow);
  }

  void _onEpisodes() {
    if (!isConnected || !_settings.enabled) return;
    _episodesTimer?.cancel();
    _episodesTimer = Timer(const Duration(seconds: 2), () async {
      if (_syncing) return _onEpisodes(); // probar de nuevo al acabar
      try {
        final n = await _sync.applyKnown(
          _settings.sync,
          preferred: AppState.currentPlaylist?.id,
        );
        if (n > 0) EventBus().emit('history_changed', null);
      } catch (_) {
        // Se aplicará en la próxima sincronización.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    _scrobbler?.dispose();
    _events?.dispose();
    for (final t in [_syncTimer, _retryTimer, _episodesTimer, _soon]) {
      t?.cancel();
    }
    super.dispose();
  }

  // ── Cuenta ────────────────────────────────────────────────────────────────

  /// La pantalla de conexión ya guardó los tokens en [auth].
  Future<void> onConnected() async {
    await _run; // una sincronización a medias escribiría sobre la nueva cuenta
    store.needsReconnect = false;
    store.unverifiedAccount = true;
    try {
      await _verifyAccount();
    } on TraktException {
      // Se comprobará al sincronizar.
    }
    plan = TraktUploadPlan.empty;
    await store.save();
    await _refreshStatus();
    await syncNow();
  }

  /// ¿Es la misma cuenta de antes? Si es otra, nada de lo guardado vale (cola,
  /// marcas, copia de Trakt).
  Future<void> _verifyAccount() async {
    final name = await client.username();
    if (name != store.username || store.connectedAt == null) {
      await store.clearAccount();
      store.username = name;
      store.connectedAt = _now();
    }
    store.unverifiedAccount = false;
  }

  /// Desvincula. El historial y los deseos de este aparato no se tocan.
  Future<void> disconnect() async {
    _retryTimer?.cancel();
    await _run;
    plan = TraktUploadPlan.empty;
    lastError = null;
    await auth.revoke();
    await store.clearAccount();
    await _refreshStatus();
  }

  Future<void> setCustomClientId(String value) async {
    await UserPreferences.setTraktClientIdCustom(value);
    auth.config = await TraktConfig.load();
    await _refreshStatus();
  }

  Future<void> updateSettings(Future<void> Function() save) async {
    await save();
    _settings = await TraktSettings.load();
    _notify();
  }

  // ── Sincronización ────────────────────────────────────────────────────────

  Future<void> syncNow() => _run ??= _syncOnce().whenComplete(() {
        _run = null;
        _scheduleRetry();
      });

  Future<void> _syncOnce() async {
    await load();
    if (!isConnected || !_settings.enabled) return;
    _syncing = true;
    _notify();
    try {
      if (store.unverifiedAccount || store.username.isEmpty) {
        await _verifyAccount();
      }
      final r = await _sync.run(
        _settings.sync,
        preferred: AppState.currentPlaylist?.id,
      );
      plan = r.plan;
      lastError = null;
      if (r.localWrites > 0) EventBus().emit('history_changed', null);
    } on TraktException catch (e) {
      await _fail(e);
    } catch (_) {
      lastError = TraktErrorKind.server;
    } finally {
      _syncing = false;
      _notify();
    }
  }

  Future<void> _fail(TraktException e) async {
    lastError = e.kind;
    if (e.kind == TraktErrorKind.sessionExpired ||
        e.kind == TraktErrorKind.unauthorized) {
      store.needsReconnect = true;
      await store.save();
      await _refreshStatus();
    }
  }

  /// Envía lo pendiente sin sincronizar.
  Future<void> flushOutbox() async {
    if (!isConnected || store.outbox.isEmpty || store.unverifiedAccount) {
      return;
    }
    try {
      await outbox.flush();
    } on TraktException catch (e) {
      await _fail(e);
    }
    _scheduleRetry();
    _notify();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (!_started || _disposed || !isConnected) return;
    final next = outbox.nextAttempt;
    if (next == null) return;
    final wait = next.difference(_now());
    _retryTimer = Timer(
      wait < const Duration(seconds: 30) ? const Duration(seconds: 30) : wait,
      flushOutbox,
    );
  }

  /// Al abrir una ficha: trae las posiciones de otros aparatos. Como mucho una
  /// petición por minuto; sin conexión no hace nada.
  Future<void> refreshPositions() async {
    if (!isConnected || !_settings.enabled || _syncing) return;
    final last = _positionsAt;
    if (last != null && _now().difference(last).inSeconds < 60) return;
    _positionsAt = _now();
    try {
      final n = await _sync.pullPositions(
        _settings.sync,
        preferred: AppState.currentPlaylist?.id,
      );
      if (n > 0) EventBus().emit('history_changed', null);
    } on TraktException {
      // La ficha enseña lo que hay aquí.
    }
  }

  /// Respuesta a la vista previa. [skip]: claves que el usuario desmarcó.
  Future<void> decideUpload({
    required bool send,
    Set<String> skip = const {},
  }) async {
    final ops = plan.ops;
    plan = TraktUploadPlan.empty;
    if (send) {
      store.decision = TraktUploadDecision.send;
      store.excluded.addAll(skip);
      _sync.enqueue([for (final o in ops) if (!skip.contains(o.target)) o]);
    } else {
      store.decision = TraktUploadDecision.downloadOnly;
      store.excluded.addAll([
        for (final o in ops)
          if (o.type == TraktOpType.wishAdd) o.target,
      ]);
    }
    await store.save();
    _notify();
    await flushOutbox();
  }

  /// Quita de Trakt lo añadido en el último envío, reproducción a reproducción,
  /// sin tocar las que el usuario ya tuviera del mismo título.
  Future<bool> undoLastUpload() async {
    final items =
        store.sent.where((s) => s.session == store.session).toList();
    if (items.isEmpty) return false;
    try {
      final ids = {
        for (final s in items)
          if (s.historyId case final int id) id,
      };
      final unknown = items.where((s) => s.historyId == null).toList()
        ..sort((a, b) => a.watchedAt.compareTo(b.watchedAt));
      const minute = Duration(minutes: 1);
      for (var i = 0; i < unknown.length;) {
        var j = i;
        while (j + 1 < unknown.length &&
            unknown[j + 1].watchedAt.difference(unknown[j].watchedAt).inDays <
                3) {
          j++;
        }
        final found = await client.history(
          unknown[i].watchedAt.subtract(minute),
          unknown[j].watchedAt.add(minute),
        );
        for (final s in unknown.sublist(i, j + 1)) {
          for (final h in found) {
            if (h.ref.key == s.key &&
                h.watchedAt.difference(s.watchedAt).abs() <= minute) {
              ids.add(h.id);
              break;
            }
          }
        }
        i = j + 1;
      }
      if (ids.isNotEmpty) await client.removeHistoryIds(ids.toList());
    } on TraktException catch (e) {
      await _fail(e);
      _notify();
      return false;
    }
    // Si no, la siguiente sincronización los volvería a subir.
    for (final s in items) {
      store.excluded.add(s.key);
      store.remote.watched.remove(s.key);
    }
    store.sent.removeWhere(items.contains);
    store.outbox.removeWhere((o) => o.bulk);
    await store.save();
    await store.saveCache();
    _notify();
    return true;
  }

  // ── Emparejado a mano ─────────────────────────────────────────────────────

  Future<List<TraktTitle>> searchMatches(
    TraktUnmatched item, {
    String? query,
  }) async {
    final list = await client.search(query ?? item.title, show: item.isShow);
    final norm = TraktMatch.normalize(item.title);
    double score(TraktTitle t) =>
        TraktMatch.similarity(norm, TraktMatch.normalize(t.title)) +
        (item.year != null && t.year == item.year ? 1 : 0);
    final order = {for (var i = 0; i < list.length; i++) list[i]: i};
    return list
      ..sort((a, b) {
        final s = score(b).compareTo(score(a));
        return s != 0 ? s : order[a]!.compareTo(order[b]!);
      });
  }

  Future<void> link(TraktUnmatched item, TraktTitle title) async {
    store.links[item.link] = TraktLink(title.tmdb, title.title, title.year);
    store.unmatched.removeWhere((u) => u.link == item.link);
    await store.save();
    _notify();
    _syncSoon();
  }

  Future<void> ignore(TraktUnmatched item) async {
    store.ignored.add(item.link);
    store.unmatched.removeWhere((u) => u.link == item.link);
    await store.save();
    _notify();
  }

  // ── Marcar a mano (fichas) ────────────────────────────────────────────────

  /// «Marcar como visto» / «no visto» desde una ficha: la única vía por la que
  /// Rensi quita un visto de Trakt.
  Future<void> setWatched(TraktRef ref, bool watched) async {
    await load();
    if (!isConnected || !_settings.enabled || !_settings.history) return;
    final now = _now();
    if (watched) {
      if (store.remote.watched.containsKey(ref.key)) return;
      store.excluded.remove(ref.key);
    } else {
      store.remote.watched.remove(ref.key);
      store.sent.removeWhere((s) => s.key == ref.key);
    }
    outbox.add(TraktOp(
      type: watched ? TraktOpType.history : TraktOpType.historyRemove,
      target: ref.key,
      title: ref.title,
      year: ref.year,
      at: now,
    ));
    if (watched) store.remote.watched[ref.key] = now;
    await store.save();
    await flushOutbox();
  }

  /// Lo que Trakt sabe de un título, sin red (para fichas y «Siguiente por
  /// ver»): fecha del último visto y posición 0–1.
  ({DateTime? watchedAt, double? progress, DateTime? pausedAt}) stateOf(
    TraktRef ref,
  ) {
    final p = store.remote.playback[ref.key];
    return (
      watchedAt: store.remote.watched[ref.key],
      progress: p == null ? null : p.progress / 100,
      pausedAt: p?.pausedAt,
    );
  }

  /// Episodios vistos de una serie según Trakt: `(temporada, número)` → fecha.
  Map<(int, int), DateTime> watchedEpisodes(int showTmdb) => {
        for (final e in store.remote.watched.entries)
          if (e.key.startsWith('e:$showTmdb:'))
            if (TraktRef.fromKey(e.key) case final TraktRef r)
              (r.season, r.number): e.value,
      };

  // ── Registro de la reproducción (TraktScrobbleSink) ───────────────────────

  bool get _scrobbling =>
      isConnected && _settings.enabled && _settings.scrobble;

  @override
  Future<TraktRef?> identify(PlaybackItem item) async {
    if (!_scrobbling || item.type == ContentType.liveStream) return null;
    final id = await library.identify(
      playlistId: item.playlistId,
      streamId: item.streamId,
      type: item.type,
    );
    return id != null && id.confident ? id.ref : null;
  }

  @override
  Future<void> scrobbleStart(TraktRef ref, double progress) async {
    if (!_scrobbling) return;
    try {
      await client.scrobble('start', ref, progress);
    } on TraktException catch (e) {
      // «Viendo ahora» no tiene sentido más tarde: no se encola.
      if (_blocksAccount(e.kind)) await _fail(e);
    }
  }

  @override
  Future<void> scrobblePause(
    TraktRef ref,
    double progress,
    DateTime at,
  ) async {
    if (!_scrobbling || !_settings.progress) return;
    await _deliver(
      () async {
        await client.scrobble('pause', ref, progress);
        store.remote.playback[ref.key] =
            TraktPlayback(ref: ref, progress: progress, pausedAt: _now());
      },
      TraktOp(
        type: TraktOpType.pause,
        target: ref.key,
        title: ref.title,
        year: ref.year,
        at: at,
        progress: progress,
      ),
    );
  }

  @override
  Future<void> scrobbleWatched(
    TraktRef ref,
    double progress,
    DateTime at,
  ) async {
    if (!_scrobbling) return;
    await _deliver(
      () async {
        final id = await client.scrobble('stop', ref, progress);
        store.sent.add(TraktSent(
          key: ref.key,
          title: ref.label,
          watchedAt: at,
          // Lo recién visto no forma parte de ningún envío masivo.
          session: 0,
          historyId: id,
        ));
        store.remote.watched[ref.key] = at;
        store.remote.playback.remove(ref.key);
      },
      TraktOp(
        type: TraktOpType.history,
        target: ref.key,
        title: ref.title,
        year: ref.year,
        at: at,
      ),
    );
  }

  static bool _blocksAccount(TraktErrorKind k) =>
      k == TraktErrorKind.sessionExpired ||
      k == TraktErrorKind.unauthorized ||
      k == TraktErrorKind.client ||
      k == TraktErrorKind.locked;

  /// Envía ahora y, si no hay red, deja [fallback] en la cola.
  Future<void> _deliver(Future<void> Function() send, TraktOp fallback) async {
    try {
      await send();
    } on TraktException catch (e) {
      if (e.isTransient) {
        // El aviso pudo llegar: la cola lo comprobará antes de repetirlo.
        fallback.ambiguous = e.isAmbiguous;
        outbox.add(fallback);
        _scheduleRetry();
      } else if (_blocksAccount(e.kind)) {
        outbox.add(fallback); // se enviará al volver a conectar
        await _fail(e);
      }
      // Lo demás (ya registrado, título que Trakt no tiene) no es un fallo de
      // la cuenta y repetirlo no cambiaría nada.
    }
    await store.save();
    _notify();
  }

  // ── Copia de seguridad ────────────────────────────────────────────────────

  /// Cuenta y correspondencias para la copia (D-12: los tokens viajan). Null si
  /// no hay nada que guardar.
  Future<Map<String, dynamic>?> exportForBackup() async {
    await load();
    final tokens = await auth.tokens();
    final links = {
      for (final e in store.links.entries)
        if (!e.value.auto) e.key: e.value.toJson(),
    };
    if (tokens == null && links.isEmpty && store.ignored.isEmpty) return null;
    return {
      if (tokens != null) 'tokens': tokens.toJson(),
      if (tokens != null) 'username': store.username,
      if (tokens != null) 'decision': store.decision.name,
      if (links.isNotEmpty) 'links': links,
      if (store.ignored.isNotEmpty) 'ignored': store.ignored.toList(),
    };
  }

  /// Restaura lo de [exportForBackup]. Con [keepLocal] no pisa una cuenta ya
  /// conectada. Tolera cualquier basura: la copia es un archivo del usuario.
  Future<void> importFromBackup(Object? raw, {bool keepLocal = false}) async {
    if (raw is! Map) return;
    await load();
    final links = raw['links'];
    if (links is Map) {
      for (final e in links.entries) {
        final l = TraktLink.fromJson(e.value);
        if (l == null || (keepLocal && store.links.containsKey(e.key))) {
          continue;
        }
        store.links['${e.key}'] = TraktLink(l.tmdb, l.title, l.year);
      }
    }
    if (raw['ignored'] is List) {
      store.ignored.addAll((raw['ignored'] as List).whereType<String>());
    }
    final tokens = TraktTokens.fromJson(raw['tokens']);
    final current = await auth.tokens();
    if (tokens != null && (current == null || !keepLocal)) {
      if (current == null || current.refresh != tokens.refresh) {
        await store.clearAccount();
        await _tokens.write(tokens);
        store.username =
            raw['username'] is String ? raw['username'] as String : '';
        store.connectedAt = _now();
        store.unverifiedAccount = true;
        store.decision =
            TraktUploadDecision.values.asNameMap()[raw['decision']] ??
                TraktUploadDecision.pending;
      }
    }
    await store.save();
    // Los ajustes llegaron con las preferencias de la misma copia.
    auth.config = await TraktConfig.load();
    _settings = await TraktSettings.load();
    await _refreshStatus();
    if (_started) unawaited(syncNow());
  }
}
