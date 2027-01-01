import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import 'playback_events.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

import 'trakt_auth.dart';
import 'trakt_cast.dart';
import 'trakt_client.dart';
import 'trakt_clock.dart';
import 'trakt_endpoints.dart';
import 'trakt_library.dart';
import 'trakt_match.dart';
import 'trakt_models.dart';
import 'trakt_outbox.dart';
import 'trakt_scrobbler.dart';
import 'trakt_store.dart';
import 'trakt_sync.dart';
import 'watched_mark.dart';

enum TraktStatus {
  loading,

  /// Compilación sin identificador y sin uno propio.
  notConfigured,
  disconnected,
  connected,

  /// Trakt ya no acepta la sesión: hay que volver a conectar.
  needsReconnect,
}

enum TraktListMode {
  /// «Mi lista» no tiene nada que ver con Trakt.
  none,

  /// Se recibe la lista de Trakt; lo de aquí no sale.
  receive,

  /// Lo que se añade o se quita en un sitio cambia en el otro.
  both,
}

/// Ajustes de Trakt; todos viajan en la copia de seguridad.
class TraktSettings {
  const TraktSettings({
    this.enabled = true,
    this.send = true,
    this.scrobble = true,
    this.history = true,
    this.progress = true,
    this.watchlist = true,
  });
  final bool enabled;

  /// «Enviar a Trakt lo que veo». Apagado, Rensi solo recibe.
  final bool send;
  final bool scrobble;
  final bool history;
  final bool progress;
  final bool watchlist;

  static Future<TraktSettings> load() async => TraktSettings(
        enabled: await UserPreferences.getTraktEnabled(),
        send: await UserPreferences.getTraktSend(),
        scrobble: await UserPreferences.getTraktSyncScrobble(),
        history: await UserPreferences.getTraktSyncHistory(),
        progress: await UserPreferences.getTraktSyncProgress(),
        watchlist: await UserPreferences.getTraktSyncWatchlist(),
      );

  /// ¿Puede salir algo hacia Trakt?
  bool get sends => enabled && send;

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
    this.elapsed = monotonic,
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
  final Elapsed elapsed;

  late final TraktAuth auth = TraktAuth(
    config: const TraktConfig(clientId: ''),
    httpClient: _http,
    store: _tokens,
    now: _now,
  );
  late final TraktClient client = TraktClient(
    auth: auth,
    httpClient: _http,
    // El ajuste y el estado: al encenderlo no se abre hasta haber apuntado
    // desde cuándo.
    mayWrite: () => _settings.sends && store.sending == true,
    delay: _delay,
    now: _now,
    elapsed: elapsed,
    onServerDate: (offset) {
      // Por debajo de un minuto es la latencia; y sin cambios de un minuto no
      // se mueve, para que las fechas guardadas sigan cuadrando.
      final d = offset.abs() < _clockSlack ? Duration.zero : offset;
      if ((d - store.clockOffset).abs() >= _clockSlack) store.clockOffset = d;
    },
  );
  static const _clockSlack = Duration(minutes: 1);
  late final TraktOutbox outbox = TraktOutbox(
    store: store,
    client: client,
    refresh: () => _sync.refreshRemote(),
    elapsed: elapsed,
    now: _now,
  );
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

  // Hasta leerlos, como si no se quisiera enviar.
  TraktSettings _settings = const TraktSettings(send: false);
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
  Timer? _syncTimer, _retryTimer, _episodesTimer, _firstSync;
  final List<StreamSubscription<dynamic>> _subs = [];
  Duration? _positionsAt;
  Duration? _blockedFor;

  String get username => store.username;
  DateTime? get lastSyncAt => store.lastSyncAt;
  int get pendingCount => store.outbox.length;

  /// Títulos recibidos de Trakt y cuántos están en las listas de aquí.
  int? get received => store.received;
  int? get matched => store.matched;

  /// Cómo se lleva «Mi lista» con la lista de seguimiento de Trakt.
  TraktListMode get listMode =>
      !isConnected || !_settings.enabled || !_settings.watchlist
          ? TraktListMode.none
          : _settings.send
              ? TraktListMode.both
              : TraktListMode.receive;

  /// ¿Está [wishKey] (`603|movie`) en la lista de seguimiento de Trakt?
  bool onTraktList(String? wishKey) =>
      listMode != TraktListMode.none &&
      (store.remote.wishes?.contains(wishKey) ?? false);

  /// Pendientes de una versión anterior que esperan un «Enviar» o «Descartar».
  int get heldCount => _settings.sends ? store.held.length : 0;
  List<TraktUnmatched> get unmatched => List.unmodifiable(store.unmatched);

  /// Lo que «Deshacer» quitaría: el último envío aprobado, llegado o en cola.
  /// Quitar de Trakt también es escribir: solo recibiendo no se ofrece.
  int get undoable => store.session == 0 || !_settings.sends
      ? 0
      : store.sent.where((s) => s.session == store.session).length +
          store.outbox.where((o) => o.session == store.session).length;

  /// Trakt rechaza a la app o a la cuenta: no se le habla hasta pasado un rato.
  bool get _blocked {
    final until = _blockedFor;
    return until != null && elapsed() < until;
  }

  /// Al abrir la app: lo que quede del bloqueo guardado, sin fiarse de más de
  /// lo que dura (el reloj pudo cambiar).
  void _resumeBlock() {
    final until = store.blockedUntil;
    if (until == null) return;
    var left = until.difference(_now());
    if (left > TraktOutbox.blockedWait) left = TraktOutbox.blockedWait;
    _blockedFor = elapsed() + left;
    if (_blocked) lastError = store.blockedBy;
  }

  void _unblock() {
    _blockedFor = null;
    store.blockedUntil = null;
    store.blockedBy = null;
    lastError = null;
    outbox.retryNow();
  }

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
    final adopted = store.sending == null;
    var paused = false;
    if (store.connectedAt != null || await auth.tokens() != null) {
      paused = await _settleSend() && !adopted;
    }
    await _adoptOldState();
    await _noteSending();
    await _checkSendOff(adopted: adopted, paused: paused);
    await _loadMatches();
    _resumeBlock();
    try {
      auth.userAgent =
          'RensiIPTV/${(await PackageInfo.fromPlatform()).version}';
    } catch (_) {
      // Sin complemento (tests): se queda el nombre a secas.
    }
    await _refreshStatus();
  }

  /// Con una cuenta vinculada, «Enviar a Trakt lo que veo» queda siempre
  /// guardado: así una copia lo lleva y no se confunde con una versión que no lo
  /// tenía. Hasta la 2.24.0 solo existía «Registrar lo que veo», y quien lo apagó
  /// creyó elegir que no se enviara nada: se le hace verdad. «Solo descargar» no
  /// era eso: dejaba fuera lo que ya había al vincular, y lo nuevo se enviaba.
  ///
  /// Cierto si lo ha apagado.
  Future<bool> _settleSend() async {
    if (await UserPreferences.hasTraktSend()) return false;
    // Con la 2.24.1 ya contestó qué enviar: apagó solo los avisos.
    final chosen = store.sending == true &&
        store.decision != TraktUploadDecision.pending;
    await UserPreferences.setTraktSend(_settings.scrobble || chosen);
    _settings = await TraktSettings.load();
    return !_settings.send;
  }

  /// Estado de una versión sin «Enviar a Trakt lo que veo»: lo que esperaba en
  /// la cola se aparta hasta que el usuario conteste.
  Future<void> _adoptOldState() async {
    if (store.sending != null || store.connectedAt == null) return;
    store.sending = _settings.sends;
    if (store.outbox.isEmpty) return store.save();
    // Con el envío ya apagado no hay nada que preguntar: no se envía.
    if (_settings.send) store.held.addAll(store.outbox);
    store.outbox.clear();
    await _startAfresh();
    await store.save();
  }

  /// Una vez, tras actualizar: ¿pudo apagar el envío la 2.24.1 y no el usuario?
  /// Con [adopted] ([_adoptOldState] acaba de hacerlo) esa versión no pasó por
  /// aquí. No se enciende solo: quien eligió «Solo recibir» queda igual.
  /// [paused]: enviaba con la 2.24.1 y el registro apagado, sin haberlo decidido;
  /// lo ha apagado [_settleSend].
  Future<void> _checkSendOff({
    required bool adopted,
    required bool paused,
  }) async {
    if (paused) {
      store.askSendOff = true;
      return store.save();
    }
    if (store.askSendOff != null) return;
    store.askSendOff = !adopted &&
        store.connectedAt != null &&
        store.decision == TraktUploadDecision.downloadOnly &&
        !_settings.send &&
        _settings.scrobble;
    await store.save();
  }

  /// ¿Se enseña «El envío a Trakt está apagado»?
  bool get asksSendOff =>
      isConnected &&
      _settings.enabled &&
      !_settings.send &&
      store.askSendOff == true;

  /// Respuesta a esa pregunta; no se repite. Al encender, solo sale lo nuevo.
  Future<void> answerSendOff({required bool turnOn}) async {
    store.askSendOff = false;
    await store.save();
    if (turnOn) return updateSettings(() => UserPreferences.setTraktSend(true));
    _notify();
  }

  /// A partir de ahora solo se envía lo nuevo.
  Future<void> _startAfresh() async {
    store.approved.clear();
    store.sendFrom = await _sync.seenUntil();
    await _sync.muteWishes();
  }

  Future<void>? _noting;

  /// Apunta si se enciende o se apaga el envío. Apagarlo vacía la cola: lo que
  /// quedara no saldrá al volver a encenderlo.
  Future<void> _noteSending() async {
    // De una en una, y siempre contra el ajuste de ahora.
    while (_noting != null) {
      await _noting;
    }
    if (store.sending == _settings.sends) return;
    try {
      await (_noting = _switchSending());
    } finally {
      _noting = null;
    }
  }

  Future<void> _switchSending() async {
    final sends = _settings.sends;
    if (sends && store.sending == false) {
      await _startAfresh();
    } else if (!sends) {
      store.outbox.clear();
      store.held.clear();
      store.approved.clear();
      plan = TraktUploadPlan.empty;
    }
    store.sending = sends;
    // Ya lo ha cambiado el usuario: no hay nada que preguntarle.
    if (store.askSendOff == true) store.askSendOff = false;
    await store.save();
  }

  /// Respuesta a «Hay N sin enviar». Se pregunta una sola vez.
  Future<void> answerHeld({required bool send}) async {
    final ops = [...store.held];
    store.held.clear();
    if (send && ops.isNotEmpty) {
      store.mutedAdds.removeAll(ops.map((o) => o.target));
      store.mutedRemovals.removeAll(ops.map((o) => o.target));
      _sync.enqueue(ops);
    }
    await store.save();
    _notify();
    await flushOutbox();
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
  /// sincronizaciones (al abrir, cada 6 h y al volver a primer plano). La
  /// primera espera [delay] para no competir con el Inicio.
  Future<void> start({
    PlaybackEvents? events,
    TraktCastSource? cast,
    Duration delay = const Duration(seconds: 8),
  }) async {
    if (_started) return;
    _started = true;
    var playback = events ?? LegacyPlaybackEvents();
    if (cast != null) {
      cast.isConnected = () => _scrobbling;
      playback = CastAwarePlaybackEvents(playback, cast, elapsed: elapsed);
    }
    _events = playback;
    _scrobbler = TraktScrobbler(events: playback, sink: this);
    WidgetsBinding.instance.addObserver(this);
    _subs.add(library.episodesChanged.listen((_) => _onEpisodes()));
    // Lo añadido o quitado de «Mi lista» debe llegar sin esperar seis horas.
    for (final e in const ['tmdb_wishlist_changed', 'favorites_changed']) {
      _subs.add(EventBus().on<dynamic>(e).listen((_) => _syncSoon()));
    }
    _subs.add(EventBus()
        .on<HistoryReceived>(HistoryReceived.event)
        .listen((r) async {
      await load();
      final from = r.movedFrom;
      await store.noteForeign(from == null
          ? r.rows
          : r.rows.where((row) => store.isForeign(from, row.at)));
    }));
    _subs.add(EventBus()
        .on<SavedReceived>(SavedReceived.event)
        .listen(_onSavedReceived));
    _subs.add(EventBus().on<WatchedMark>(WatchedMark.event).listen((m) async {
      try {
        await onMarked(m);
      } catch (e) {
        debugPrint('Trakt: ${scrubCredentials(e)}');
      }
    }));
    // Catálogo nuevo: los títulos sin identificar se vuelven a buscar en él.
    _subs.add(EventBus()
        .on<dynamic>('catalogue_changed')
        .listen((_) {
      store.scannedTitles.clear();
      _onEpisodes(); // y lo ya recibido encuentra su sitio sin esperar 6 h
    }));
    _subs.add(EventBus()
        .on<dynamic>('backup_restored')
        .listen((_) => reloadAfterRestore()));
    _syncTimer = Timer.periodic(syncEvery, (_) => syncNow());
    if (delay == Duration.zero) return syncNow();
    _firstSync = Timer(delay, syncNow);
  }

  Future<void> _onSavedReceived(SavedReceived r) async {
    await load();
    // Quitado en otro aparato: quitarlo también de Trakt es cosa de aquel.
    final gone = {
      ...r.goneWishes,
      for (final e in (store.wishFavorites ?? const {}).entries)
        if (e.value.any(r.goneFavorites.contains)) e.key,
    };
    store.mutedRemovals.addAll(gone.intersection(store.wishBase));
    await store.noteForeignSaved(
      favorites: [
        for (final f in r.favorites)
          // El que ya era de aquí lo sigue siendo.
          if (f.had == null || store.isForeignFavorite(f.row, f.had!))
            (f.row, f.at),
      ],
      wishes: r.wishes,
    );
    if (gone.isNotEmpty) await store.save();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final last = store.lastSyncAt;
    final since = last == null ? null : _now().difference(last);
    // Negativo: el reloj se atrasó desde la última vez.
    if (since == null || since.isNegative || since >= syncEvery) {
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
    for (final t in [_syncTimer, _retryTimer, _episodesTimer, _firstSync, _soon]) {
      t?.cancel();
    }
    super.dispose();
  }

  // ── Cuenta ────────────────────────────────────────────────────────────────

  /// La pantalla de conexión ya guardó los tokens en [auth].
  Future<void> onConnected() async {
    await _run; // una sincronización a medias escribiría sobre la nueva cuenta
    await _settleSend();
    await _noteSending();
    _unblock();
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
    await _leave();
    await _run;
    plan = TraktUploadPlan.empty;
    _unblock();
    await auth.revoke();
    await store.clearAccount();
    await _refreshStatus();
  }

  Future<void> setCustomClientId(String value) async {
    await UserPreferences.setTraktClientIdCustom(value);
    auth.config = await TraktConfig.load();
    _unblock();
    await store.save();
    await _refreshStatus();
  }

  Future<void> updateSettings(Future<void> Function() save) async {
    await save();
    final next = await TraktSettings.load();
    if (_scrobbling && !(next.sends && next.scrobble)) await _leave();
    _settings = next;
    await _noteSending();
    _notify();
  }

  /// Retira el «viendo ahora» mientras aún se puede escribir. Sin red no se
  /// espera: el envío se apaga igual.
  Future<void> _leave() async =>
      _scrobbler?.leave().timeout(leaveTimeout, onTimeout: () {});

  @visibleForTesting
  static Duration leaveTimeout = const Duration(seconds: 5);

  // ── Sincronización ────────────────────────────────────────────────────────

  /// [force]: lo pide el usuario; se intenta aunque Trakt nos rechazara antes.
  Future<void> syncNow({bool force = false}) =>
      _run ??= _syncOnce(force).whenComplete(() {
        _run = null;
        _scheduleRetry();
      });

  Future<void> _syncOnce(bool force) async {
    await load();
    if (!isConnected || !_settings.enabled) return;
    if (_blocked) {
      if (!force) return;
      _unblock();
    }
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
      // Con una vista previa sin contestar, lo nuevo espera a la siguiente: lo
      // que se enseñó es lo único que se puede aprobar.
      final still = r.plan.only(plan);
      // Si se apagó mientras tanto, ya no hay nada que preguntar.
      plan = !_settings.sends
          ? TraktUploadPlan.empty
          : still.isEmpty
              ? TraktUploadPlan([...r.plan.ops.where(outbox.admits)])
              : still;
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
    // Se apagó el envío a mitad: no es un fallo.
    if (e.kind == TraktErrorKind.receiveOnly) return;
    lastError = e.kind;
    if (e.kind == TraktErrorKind.sessionExpired ||
        e.kind == TraktErrorKind.unauthorized) {
      store.needsReconnect = true;
      await store.save();
      await _refreshStatus();
    } else if (e.isBlocked) {
      _blockedFor = elapsed() + TraktOutbox.blockedWait;
      store.blockedUntil = _now().add(TraktOutbox.blockedWait);
      store.blockedBy = e.kind;
      await store.save();
      _notify();
    }
  }

  /// Envía lo pendiente sin sincronizar.
  Future<void> flushOutbox() async {
    if (!isConnected ||
        !_settings.sends ||
        _blocked ||
        store.outbox.isEmpty ||
        store.unverifiedAccount) {
      return;
    }
    try {
      await _sync.dropPrivate();
      await outbox.flush();
    } on TraktException catch (e) {
      await _fail(e);
    }
    _scheduleRetry();
    _notify();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (!_started || _disposed || !isConnected || !_settings.enabled) return;
    final next = outbox.nextAttempt;
    if (next == null) return;
    var wait = next.difference(_now());
    final blocked = (_blockedFor ?? Duration.zero) - elapsed();
    if (blocked > wait) wait = blocked;
    _retryTimer = Timer(
      wait < const Duration(seconds: 30) ? const Duration(seconds: 30) : wait,
      flushOutbox,
    );
  }

  /// Al abrir una ficha: trae las posiciones de otros aparatos. Como mucho una
  /// petición por minuto; sin conexión no hace nada.
  Future<void> refreshPositions() async {
    if (!isConnected || !_settings.enabled || _syncing || _blocked) return;
    final last = _positionsAt;
    if (last != null && (elapsed() - last).inSeconds < 60) return;
    _positionsAt = elapsed();
    try {
      final n = await _sync.pullPositions(
        _settings.sync,
        preferred: AppState.currentPlaylist?.id,
      );
      if (n > 0) EventBus().emit('history_changed', null);
    } on TraktException catch (e) {
      // La ficha enseña lo que hay aquí; que la sesión murió hay que decirlo.
      if (_blocksAccount(e.kind)) await _fail(e);
    }
  }

  /// Respuesta a la vista previa. [send]: también lo que ya había aquí; si no,
  /// solo lo que se vea desde que se conectó. [receiveOnly]: ni eso, y apaga
  /// «Enviar a Trakt lo que veo». [shown]: lo que se enseñó, si una
  /// sincronización pudo cambiar [plan] después. [skip]: lo desmarcado.
  Future<void> decideUpload({
    required bool send,
    bool receiveOnly = false,
    TraktUploadPlan? shown,
    Set<String> skip = const {},
  }) async {
    assert(!(send && receiveOnly));
    final ops = (shown == null ? plan : plan.only(shown)).ops;
    plan = TraktUploadPlan.empty;
    if (receiveOnly) {
      await updateSettings(() => UserPreferences.setTraktSend(false));
    }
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
  /// sin tocar las que el usuario ya tuviera del mismo título. Lo que aún
  /// esperaba en la cola ya no saldrá.
  Future<bool> undoLastUpload() async {
    if (undoable == 0) return false;
    bool queued(TraktOp o) => o.session == store.session;
    // También durante un envío en marcha: lo que llegue mientras, se quita.
    store.excluded.addAll(store.outbox.where(queued).map((o) => o.target));
    store.outbox.removeWhere(queued);
    await store.save();
    await outbox.idle;
    final items =
        store.sent.where((s) => s.session == store.session).toList();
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
      store.remote.forget(s.key);
    }
    store.sent.removeWhere(items.contains);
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
    final List<TraktTitle> list;
    try {
      list = await client.search(query ?? item.title, show: item.isShow);
    } on TraktException catch (e) {
      if (_blocksAccount(e.kind)) await _fail(e);
      rethrow;
    }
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
    await _saveMatches();
    _notify();
    _syncSoon();
  }

  Future<void> ignore(TraktUnmatched item) async {
    store.ignored.add(item.link);
    store.unmatched.removeWhere((u) => u.link == item.link);
    await store.save();
    await _saveMatches();
    _notify();
  }

  // ── Marcar a mano (fichas) ────────────────────────────────────────────────

  /// «Marcar como visto» / «no visto»: la única vía por la que Rensi quita un
  /// visto de Trakt.
  Future<void> setWatched(TraktRef ref, bool watched) async {
    await load();
    await _mark({
      if (watched) ref.key: (ref, _now()),
    }, {
      if (!watched) ref.key: ref,
    });
  }

  /// Lo que cambió en Trakt la última marca de cada título, para deshacerla sin
  /// tocar lo que ya estaba allí de antes.
  final _markAdded = <String>{}, _markRemoved = <String>{};

  /// ¿Hay que preguntar antes de desmarcar [rows]? Null si no saldría nada hacia
  /// Trakt; si no, cuántas reproducciones constan allí desde la última
  /// sincronización (0: ninguna que se sepa).
  Future<int?> playsToRemove(List<WatchHistory> rows) async {
    await load();
    if (!isConnected || !_settings.sends || !_settings.history) return null;
    final keys = {
      for (final e in await library.resolve(rows))
        if (e.id.ref case final ref? when e.id.confident && !e.id.private)
          ref.key,
    };
    return keys.isEmpty
        ? null
        : keys.fold<int>(0, (n, k) => n + store.remote.playsOf(k));
  }

  /// Lleva a Trakt lo que el usuario marcó en la app. De Trakt solo se quita lo
  /// que aceptó quitar allí ([WatchedMark.inTrakt]) o lo que deshace; lo demás
  /// que desmarque aquí no vuelve en la siguiente sincronización.
  Future<void> onMarked(WatchedMark mark) async {
    await load();
    if (store.connectedAt == null) return;
    final add = <String, (TraktRef, DateTime)>{}, remove = <String, TraktRef>{};
    final gone = <String>{}, marked = <String>{};
    for (final e in await library.resolve(mark.unwatched)) {
      final ref = e.id.ref;
      if (ref == null) continue;
      gone.add(ref.key);
      if (e.id.confident && !e.id.private) remove[ref.key] = ref;
    }
    for (final e in await library.resolve(mark.watched)) {
      final ref = e.id.ref;
      if (ref == null) continue;
      marked.add(ref.key);
      if (e.id.private || !e.id.confident) continue;
      add[ref.key] = (ref, e.row.watchedAt ?? e.row.lastWatched);
    }
    if (mark.undo) {
      add.removeWhere((k, _) => !_markRemoved.contains(k));
      // Con más de una, alguna no la puso esa marca, y Trakt las borraría todas.
      remove.removeWhere(
          (k, _) => !_markAdded.contains(k) || store.remote.playsOf(k) > 1);
    } else {
      if (!mark.inTrakt) remove.clear();
      _markAdded.removeAll(gone);
      _markRemoved.removeAll(gone);
    }
    void hide() {
      _sync.keepAway(gone);
      final now = store.toServer(_now()).millisecondsSinceEpoch;
      for (final k in gone) {
        final last = store.applied[k] ?? 0;
        store.unwatched[k] = last > now ? last : now;
      }
    }

    marked.forEach(store.unwatched.remove);
    // Antes y después: una sincronización en marcha no debe reponer lo quitado,
    // y al acabar trae otra copia de Trakt.
    hide();
    await _run;
    hide();
    await _mark(add, remove);
    hide();
    await store.save();
  }

  Future<void> _mark(
    Map<String, (TraktRef, DateTime)> add,
    Map<String, TraktRef> remove,
  ) async {
    if (!isConnected || !_settings.sends || !_settings.history) return;
    final now = store.toServer(_now());
    void push(TraktOpType type, TraktRef ref, DateTime at) => outbox.add(
          TraktOp(
            type: type,
            target: ref.key,
            title: ref.title,
            year: ref.year,
            at: at,
          ),
          asked: true,
        );
    for (final MapEntry(:key, value: (ref, at)) in add.entries) {
      _markRemoved.remove(key);
      _markAdded.remove(key);
      if (store.remote.watched.containsKey(key)) continue;
      final server = store.toServer(at);
      store.excluded.remove(key);
      store.unwatched.remove(key);
      push(TraktOpType.history, ref, server);
      store.remote.watched[key] = server;
      _markAdded.add(key);
    }
    for (final MapEntry(:key, value: ref) in remove.entries) {
      _markAdded.remove(key);
      store.unwatched[key] = now.millisecondsSinceEpoch;
      store.remote.forget(key) != null
          ? _markRemoved.add(key)
          : _markRemoved.remove(key);
      store.sent.removeWhere((s) => s.key == key);
      push(TraktOpType.historyRemove, ref, now);
    }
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
      isConnected && _settings.sends && _settings.scrobble;

  @override
  Future<TraktRef?> identify(PlaybackItem item) async {
    await load();
    if (!_scrobbling || item.type == ContentType.liveStream) return null;
    final id = await library.identify(
      playlistId: item.playlistId,
      streamId: item.streamId,
      type: item.type,
    );
    return id != null && id.confident && !id.private ? id.ref : null;
  }

  @override
  Future<void> scrobbleStart(TraktRef ref, double progress) async {
    if (!_scrobbling || _blocked) return;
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
    final when = store.toServer(at);
    await _deliver(
      () async {
        await client.scrobble('pause', ref, progress);
        store.agree(ref.key, when);
        store.remote.playback[ref.key] = TraktPlayback(
          ref: ref,
          progress: progress,
          pausedAt: store.toServer(_now()),
          runtimeMinutes: store.remote.runtimeOf(ref),
        );
      },
      TraktOp(
        type: TraktOpType.pause,
        target: ref.key,
        title: ref.title,
        year: ref.year,
        at: when,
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
    final when = store.toServer(at);
    await _deliver(
      () async {
        final id = await client.scrobble('stop', ref, progress);
        store.sent.add(TraktSent(
          key: ref.key,
          title: ref.label,
          watchedAt: when,
          // Lo recién visto no forma parte de ningún envío masivo.
          session: 0,
          historyId: id,
        ));
        store.remote.played(ref.key, when);
        store.remote.playback.remove(ref.key);
      },
      TraktOp(
        type: TraktOpType.history,
        target: ref.key,
        title: ref.title,
        year: ref.year,
        at: when,
      ),
    );
  }

  @override
  Future<void> scrobbleLeave(TraktRef ref, double progress) async {
    if (!_scrobbling || _blocked) return;
    try {
      await client.scrobble('pause', ref, progress);
      store.agree(ref.key, store.toServer(_now()));
    } on TraktException catch (e) {
      // Trakt lo retira solo al cabo de un rato; no se encola nada.
      if (_blocksAccount(e.kind)) await _fail(e);
    }
  }

  static bool _blocksAccount(TraktErrorKind k) =>
      k == TraktErrorKind.sessionExpired ||
      k == TraktErrorKind.unauthorized ||
      k == TraktErrorKind.client ||
      k == TraktErrorKind.locked;

  /// Envía ahora y, si no hay red, deja [fallback] en la cola.
  Future<void> _deliver(Future<void> Function() send, TraktOp fallback) async {
    // Trakt fecha los avisos al recibirlos: lo que pasó hace rato va por la
    // cola, que lleva su hora y respeta lo más nuevo.
    final late = store.toServer(_now()).difference(fallback.at) >
        const Duration(minutes: 2);
    if (_blocked || store.unverifiedAccount || late) {
      outbox.add(fallback);
      await store.save();
      return late ? flushOutbox() : _notify();
    }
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

  /// Las correspondencias hechas a mano van también a una preferencia: es
  /// trabajo del usuario y así viaja en la copia como cualquier otro ajuste.
  Future<void> _saveMatches() => UserPreferences.setTraktMatches(jsonEncode({
        'links': {
          for (final e in store.links.entries)
            if (!e.value.auto) e.key: e.value.toJson(),
        },
        'ignored': store.ignored.toList(),
      }));

  /// Tolera cualquier basura: la copia es un archivo del usuario.
  Future<void> _loadMatches() async {
    Object? raw;
    try {
      raw = jsonDecode(await UserPreferences.getTraktMatches());
    } on FormatException {
      return;
    }
    if (raw is! Map) return;
    final links = raw['links'];
    final ignored = raw['ignored'];
    store.links.removeWhere((_, l) => !l.auto);
    if (links is Map) {
      for (final e in links.entries) {
        final l = TraktLink.fromJson(e.value);
        if (l != null) {
          store.links['${e.key}'] = TraktLink(l.tmdb, l.title, l.year);
        }
      }
    }
    store.ignored
      ..clear()
      ..addAll([if (ignored is List) ...ignored.whereType<String>()]);
    store.unmatched.removeWhere((u) =>
        store.links.containsKey(u.link) || store.ignored.contains(u.link));
  }

  /// Se restauró una copia: ajustes, correspondencias, historial y deseos
  /// pueden ser otros.
  ///
  /// - La sesión de la copia (D-12) solo se usa si aquí no había una viva.
  /// - La cuenta se comprueba antes de usar lo que había en cola.
  /// - Que falten deseos no es que el usuario los quitara: se vuelve a la unión.
  /// - Lo que trae la copia pide permiso otra vez antes de subir.
  Future<void> reloadAfterRestore() async {
    await load();
    await _run;
    auth.config = await TraktConfig.load();
    final receivingOnly = store.connectedAt != null && !_settings.send;
    _settings = await TraktSettings.load();
    if (receivingOnly && _settings.send) {
      // Una copia no vuelve a encender el envío que aquí se apagó.
      await UserPreferences.setTraktSend(false);
      _settings = await TraktSettings.load();
    }
    if (store.connectedAt != null || await auth.tokens() != null) {
      await _settleSend();
    }
    await _noteSending();
    await _loadMatches();
    await outbox.idle;
    plan = TraktUploadPlan.empty;
    _unblock();
    store
      ..wishBase.clear()
      ..wishBefore = null
      ..wishFavorites = null
      ..approved.clear()
      ..decision = TraktUploadDecision.pending
      ..outbox.removeWhere((o) =>
          o.type == TraktOpType.wishAdd || o.type == TraktOpType.wishRemove);
    if (store.connectedAt != null) store.connectedAt = _now();
    store.needsReconnect
        ? auth.forgetLiveSession()
        : await auth.keepLiveSession();
    if (await auth.tokens() != null) {
      store.needsReconnect = false;
      store.unverifiedAccount = true;
    }
    await store.save();
    await _refreshStatus();
    if (_started) await syncNow();
  }
}
