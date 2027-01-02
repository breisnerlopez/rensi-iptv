// El relevo entre aparatos visto desde la app: qué se está viendo aquí, cómo se
// abre aquí lo que se ve en otro, y el aviso «Recibido de…» con deshacer.
//
// Quien recibe resuelve la referencia con SU lista activa (su base de datos,
// sus credenciales). Lo que llega por la red no trae ni una dirección.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../database/database.dart';
import '../../l10n/localization_extension.dart';
import '../../models/content_type.dart';
import '../../models/m3u_item.dart';
import '../../models/playlist_content_model.dart';
import '../../models/playlist_model.dart';
import '../../screens/drive/drive_player_host.dart';
import '../../screens/live_stream/live_stream_screen.dart';
import '../../services/app_lock.dart';
import '../../services/app_navigator.dart';
import '../../services/app_state.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/cast/handoff_pending.dart';
import '../../services/commands/app_commands.dart';
import '../../services/commands/provider_gate.dart';
import '../../services/cast/cast_privacy.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../services/drive/drive_link.dart';
import '../../services/live/live_rules.dart';
import '../../services/parental_categories.dart';
import '../../services/player_state.dart';
import '../../services/playlist_service.dart';
import '../../services/service_locator.dart';
import '../../utils/navigate_by_content_type.dart';
import '../player_widget.dart';

String _typeOf(ContentType t) => switch (t) {
      ContentType.liveStream => 'live',
      ContentType.vod => 'vod',
      ContentType.series => 'series',
    };

/// La huella de [playlist], o '' si no tiene (un archivo suelto).
String handoffSourceOf(Playlist? playlist) =>
    castSourceKey(url: playlist?.url, username: playlist?.username);

/// Por qué [item] no se puede enviar a otro aparato, para decirlo en vez de
/// esconder la acción o fallar en silencio.
enum HandoffBlocker {
  /// Se puede.
  none,

  /// La lista se cargó de un archivo: no tiene un origen que otro aparato
  /// pueda reconocer como «la misma lista».
  listWithoutSource,

  /// Solo existe aquí: grabación, descarga, archivo de Drive o repetición.
  localOnly,
}

HandoffBlocker handoffBlockerOf(ContentItem item, {Playlist? playlist}) {
  final list = playlist ?? AppState.currentPlaylist;
  if (item.isCatchup || item.overrideUrl != null) {
    return HandoffBlocker.localOnly;
  }
  if (list == null || handoffSourceOf(list).isEmpty) {
    return HandoffBlocker.listWithoutSource;
  }
  return handoffDraftOf(item, playlist: list) == null
      ? HandoffBlocker.localOnly
      : HandoffBlocker.none;
}

/// [item] como referencia para otro aparato, o null si no se puede enviar: una
/// grabación, una descarga, un archivo de Drive o una repetición, que solo
/// existen aquí, o una lista sin origen que el otro pueda reconocer.
///
/// De un elemento de una lista M3U solo sale la huella de su dirección, y se
/// calcula después, ya emparejado: la dirección se queda en este aparato.
HandoffDraft? handoffDraftOf(
  ContentItem item, {
  Playlist? playlist,
  String seriesTitle = '',
  String? seriesId,
  int? episode,
}) {
  final list = playlist ?? AppState.currentPlaylist;
  final source = handoffSourceOf(list);
  if (list == null ||
      source.isEmpty ||
      item.isCatchup ||
      item.overrideUrl != null) {
    return null;
  }
  HandoffRef ref({String id = ''}) => HandoffRef(
        contentType: _typeOf(item.contentType),
        id: id,
        seriesId: item.contentType == ContentType.series
            ? (item.seriesId ?? seriesId ?? '')
            : '',
        season: item.season,
        episode: episode,
        title: item.name,
        seriesTitle: seriesTitle,
        source: source,
      );
  if (list.type == PlaylistType.m3u || item.m3uItem != null) {
    final url = item.m3uItem?.url ?? item.url;
    if (url.isEmpty || DriveLink.isDrive(url)) return null;
    final draft = ref();
    // Un id de serie de una lista M3U puede ser cualquier texto: no viaja.
    return HandoffDraft(
      HandoffRef(
        contentType: draft.contentType,
        season: draft.season,
        episode: draft.episode,
        title: draft.title,
        seriesTitle: draft.seriesTitle,
        source: source,
      ),
      url: url,
    );
  }
  var draft = ref(id: item.id);
  // Un id de serie raro no impide enviar el episodio: solo no viaja.
  if (!draft.isValid && draft.seriesId.isNotEmpty) {
    draft = HandoffRef(
      contentType: draft.contentType,
      id: draft.id,
      season: draft.season,
      episode: draft.episode,
      title: draft.title,
      seriesTitle: draft.seriesTitle,
      source: source,
    );
  }
  return draft.isValid ? HandoffDraft(draft) : null;
}

/// Lo que se ve ahora en el reproductor de este aparato, como borrador de
/// envío. De un episodio busca su serie en el catálogo de aquí: el otro
/// aparato la necesita si nunca ha abierto esa serie.
Future<HandoffDraft?> handoffDraftOfPlaying({
  HandoffCatalog catalog = const HandoffCatalog(),
}) async {
  final item = PlayerState.currentContent;
  final list = catalog.active;
  if (item == null || list == null || !PlayerState.isPlayerActive) return null;
  String? seriesId;
  if (item.contentType == ContentType.series &&
      item.seriesId == null &&
      list.type == PlaylistType.xtream) {
    try {
      seriesId = (await catalog.db.findEpisodesById(item.id, list.id))?.seriesId;
    } catch (_) {/* sin catálogo: viaja sin serie */}
  }
  return handoffDraftOf(item, playlist: list, seriesId: seriesId);
}

/// Cierra [route] (la del reproductor) y espera a que suelte su conexión.
Future<void> closePlayerRoute(Route<Object?>? route) async {
  if (route == null || !route.isActive) return;
  final navigator = route.navigator;
  route.isCurrent ? navigator?.pop() : navigator?.removeRoute(route);
  for (var i = 0; i < 40 && PlayerState.isPlayerActive; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  await PlayerState.released
      .timeout(const Duration(seconds: 3), onTimeout: () {});
}

/// Una referencia resuelta con la lista de este aparato.
class HandoffResolved {
  final String code;
  final ContentItem? item;
  final List<ContentItem> queue;
  final String? categoryId;
  final String playlistId;
  const HandoffResolved(
    this.code, {
    this.item,
    this.queue = const [],
    this.categoryId,
    this.playlistId = '',
  });
}

/// De dónde salen las listas y los títulos: la app, o unos de mentira en tests.
class HandoffCatalog {
  const HandoffCatalog();

  Playlist? get active => AppState.currentPlaylist;

  /// Pide al proveedor, con la cuenta de ESTE aparato, los episodios de una
  /// serie que aquí aún no se había abierto. false si no contesta.
  ///
  /// Si falla (sin red, tiempo agotado) LANZA: el paso común lo recuerda poco.
  Future<bool> fetchSeries(String seriesId) async {
    final info = await AppState.xtreamCodeRepository
        // Sin forzar: lo que la TV ya tiene guardado vale; desde fuera no
        // se le hace repetir la consulta.
        ?.getSeriesInfo(seriesId)
        .timeout(const Duration(seconds: 8));
    return info != null;
  }

  Future<List<Playlist>> playlists() => PlaylistService.getPlaylists();

  List<M3uItem> get m3uItems => AppState.m3uItems ?? const [];

  AppDatabase get db => getIt<AppDatabase>();
}

/// Resuelve [ref] con la lista activa, sin pedir nada a la red.
Future<HandoffResolved> resolveHandoff(
  HandoffRef ref,
  String Function(String url) urlKey, {
  HandoffCatalog catalog = const HandoffCatalog(),
}) async {
  if (!ref.isValid) return const HandoffResolved(HandoffCode.rejected);
  final active = catalog.active;
  if (active == null || handoffSourceOf(active) != ref.source) {
    var known = false;
    try {
      known = (await catalog.playlists())
          .any((p) => handoffSourceOf(p) == ref.source);
    } catch (_) {/* sin base de datos: no la tiene */}
    return HandoffResolved(
        known ? HandoffCode.otherSource : HandoffCode.noSource);
  }
  const missing = HandoffResolved(HandoffCode.notFound);
  final type = switch (ref.contentType) {
    'live' => ContentType.liveStream,
    'vod' => ContentType.vod,
    _ => ContentType.series,
  };
  if (active.type == PlaylistType.m3u) {
    if (ref.urlKey.isEmpty) return missing;
    for (final m in catalog.m3uItems) {
      if (m.contentType != type || urlKey(m.url) != ref.urlKey) continue;
      return HandoffResolved(
        HandoffCode.opened,
        item: ContentItem(m.id, m.name ?? '', m.tvgLogo ?? '', m.contentType,
            m3uItem: m),
        categoryId: m.categoryId,
        playlistId: active.id,
      );
    }
    return missing;
  }
  if (ref.id.isEmpty) return missing;
  final db = catalog.db;
  switch (type) {
    case ContentType.vod:
      final v = await db.findMovieById(ref.id, active.id);
      if (v == null) return missing;
      return HandoffResolved(
        HandoffCode.opened,
        item: ContentItem(v.streamId, v.name, v.streamIcon, ContentType.vod,
            containerExtension: v.containerExtension, vodStream: v),
        categoryId: v.categoryId,
        playlistId: active.id,
      );
    case ContentType.liveStream:
      final l = await db.findLiveStreamById(ref.id, active.id);
      if (l == null) return missing;
      return HandoffResolved(
        HandoffCode.opened,
        item: ContentItem(
            l.streamId, l.name, l.streamIcon, ContentType.liveStream,
            liveStream: l),
        categoryId: l.categoryId,
        playlistId: active.id,
      );
    case ContentType.series:
      final episode = await db.findEpisodesById(ref.id, active.id);
      if (episode == null) return missing;
      final series = await db.findSeriesById(episode.seriesId, active.id);
      final all = await db.getEpisodesBySeriesId(episode.seriesId, active.id);
      ContentItem of(EpisodesData e) => ContentItem(
            e.episodeId,
            e.title,
            e.movieImage ?? series?.cover ?? '',
            ContentType.series,
            containerExtension: e.containerExtension,
            season: e.season,
            seriesId: e.seriesId,
          );
      return HandoffResolved(
        HandoffCode.opened,
        item: of(episode),
        queue: [for (final e in all) of(e)],
        categoryId: series?.categoryId,
        playlistId: active.id,
      );
  }
}

/// Quién pinta los avisos del relevo. Lo implementan las pantallas
/// (`lib/widgets/cast/handoff_notice.dart`) y se asigna en
/// [AppHandoffHost.notices]; sin él, la tarjeta de siempre.
abstract class HandoffNotices {
  /// Se abrió aquí algo enviado por [from]. [undo] lo cierra y vuelve a lo
  /// que había.
  void received({
    required String from,
    required String title,
    required bool live,
    required Future<void> Function() undo,
  });

  /// Lo de aquí lo sigue [to] y aquí se ha cerrado. [keepHere] lo reabre aquí
  /// donde iba.
  void movedAway({
    required String to,
    required String title,
    required Future<void> Function() keepHere,
  });

  /// [from] envió algo protegido: se está pidiendo el PIN parental aquí.
  void pinAsked({required String from, required String title});
}

class AppHandoffHost implements HandoffHost, HandoffPendingHost {
  /// Traspasos que aún no reproducen (PIN pendiente, o abiertos sin sonar).
  /// Las pantallas pintan la cuenta atrás con [pending].
  static final ValueNotifier<PendingHandoff?> pending = ValueNotifier(null);

  /// Una sola espera a la vez en el aparato, venga de un traspaso o de un
  /// envío del teléfono (`CastReceiverRuntime`).
  static final HandoffPendingBox box = HandoffPendingBox()
    ..onChanged = () => pending.value = box.current;
  HandoffPendingBox get _box => box;

  @override
  PendingHandoff? get pendingHandoff => _box.current;

  @override
  Future<bool> cancelPending(String id) async => _box.cancel(id);

  /// La ruta de arriba ahora mismo (para volver a ella quitando lo de encima).
  static Route<Object?>? topOf(NavigatorState nav) {
    Route<Object?>? top;
    nav.popUntil((r) {
      top ??= r;
      return true;
    });
    return top;
  }

  /// Espera a que lo abierto llegue a sonar; si no (app en segundo plano), se
  /// retira su pantalla al caducar o cuando quien envió dice «déjalo».
  void _awaitPlayback(Route<Object?> route, String from, String title,
      {String? id}) {
    final p = _box.start(
        from: from,
        title: title,
        asksPin: false,
        id: id,
        withdraw: () {
          if (!PlayerState.isPlayerActive && route.isActive) {
            route.navigator?.removeRoute(route);
          }
        });
    // En cuanto suena ya no hay nada que esperar.
    var tries = 0;
    Timer.periodic(const Duration(milliseconds: 500), (t) {
      if (!_box.alive(p.id) || ++tries > 200) return t.cancel();
      if (PlayerState.isPlayerActive) {
        _box.settle(p.id);
        t.cancel();
      }
    });
  }

  AppHandoffHost({
    NavigatorState? Function()? navigator,
    this.catalog = const HandoffCatalog(),
    this.castSessionActive,
    this.noticeFor = const Duration(seconds: 12),
    this.screenBuilder,
  }) : _navigator = navigator ?? (() => appNavigatorKey.currentState);

  static AppHandoffHost instance = AppHandoffHost();

  /// Presentador de avisos de las pantallas. Null = la tarjeta de siempre.
  static HandoffNotices? notices;

  final NavigatorState? Function() _navigator;
  final HandoffCatalog catalog;

  /// Solo pruebas: la pantalla que se abre en vez del reproductor.
  @visibleForTesting
  final Widget Function(HandoffResolved resolved, int posMs)? screenBuilder;

  /// Lo que suena lo envió un teléfono con su cuenta: no es de esta lista.
  final bool Function()? castSessionActive;

  /// Cuánto se queda el aviso «Recibido de…» si nadie lo toca.
  final Duration noticeFor;

  @override
  Future<String> canOpen(
      HandoffRef ref, String Function(String url) urlKey) async {
    final r = await _resolveShown(ref, urlKey);
    return r.code;
  }

  /// Lo que aquí está oculto no se abre porque lo pida otro aparato.
  Future<HandoffResolved> _resolveShown(
      HandoffRef ref, String Function(String url) urlKey,
      {String session = ''}) async {
    var r = await resolveHandoff(ref, urlKey, catalog: catalog);
    // Un episodio de una serie que aquí nunca se abrió: sus episodios se piden
    // al proveedor con la cuenta de este aparato.
    // Por el paso común (ProviderGate.series): una consulta por serie, con
    // memoria y con tope por quien pide y entre todos.
    if (r.code == HandoffCode.notFound &&
        ref.contentType == 'series' &&
        ref.seriesId.isNotEmpty) {
      final gate =
          ProviderGate.series ??= ProviderGate(catalog.fetchSeries);
      switch (await gate.tryAsk(ref.seriesId, session: session)) {
        case GateAnswer.yes:
          r = await resolveHandoff(ref, urlKey, catalog: catalog);
        case GateAnswer.limited:
          return const HandoffResolved(CommandError.rate);
        case GateAnswer.no:
          break;
      }
    }
    if (r.item == null) return r;
    final rules = await ParentalCategories.load();
    return rules.shows(r.categoryId)
        ? r
        : const HandoffResolved(HandoffCode.notFound);
  }

  @override
  Future<String> open(
    HandoffRef ref, {
    required int posMs,
    required String Function(String url) urlKey,
    String from = '',
  }) async {
    // Con la app cerrada con PIN sonaría detrás del bloqueo.
    if (await AppLock.blocksPlayback()) return HandoffCode.rejected;
    final r = await _resolveShown(ref, urlKey, session: from);
    final item = r.item;
    if (item == null) return r.code;
    final nav = _navigator();
    if (nav == null || !nav.mounted) return HandoffCode.rejected;
    final rules = await ParentalCategories.load();
    final asksPin = rules.asks(r.categoryId) ||
        await LiveRules.asksPinFor(r.playlistId, item);
    // Lo que había, por si se deshace.
    final before = from.isEmpty ? null : await _snapshot();
    if (asksPin) {
      // El PIN se escribe aquí, delante de este aparato; quien envía no espera.
      // La pregunta caduca sola: un PIN puesto cuando quien envió ya siguió
      // con lo suyo dejaría dos aparatos reproduciendo.
      // La pregunta sale en el navegador de arriba del todo: de ahí se quita.
      final root = Navigator.of(nav.context, rootNavigator: true);
      final under = topOf(root);
      final waiting = _box.start(
          from: from,
          title: item.name,
          asksPin: true,
          withdraw: () {
            if (under != null && under.isActive && root.mounted) {
              root.popUntil((route) => identical(route, under));
            }
          });
      unawaited(_openAfterPin(nav, r, posMs, from, before, waiting.id));
      return HandoffCode.parental;
    }
    await _closePlayer();
    if (!nav.mounted) return HandoffCode.rejected;
    _awaitPlayback(_push(nav, r, posMs), from, item.name);
    if (from.isNotEmpty) _notice(nav, from, item.name, before);
    return HandoffCode.opened;
  }

  Future<void> _openAfterPin(NavigatorState nav, HandoffResolved r, int posMs,
      String from, _Snapshot? before, String waiting) async {
    final item = r.item!;
    if (from.isNotEmpty) notices?.pinAsked(from: from, title: item.name);
    // Se fue sin dar el PIN: ya no se espera nada.
    if (!await parentalAllowsCategory(nav.context, r.categoryId)) {
      return _box.settle(waiting);
    }
    if (!_box.alive(waiting)) return; // caducó o lo retiraron: no arranca nada
    if (!nav.mounted ||
        !await parentalAllowsChannel(nav.context, r.playlistId, item)) {
      return _box.settle(waiting);
    }
    if (!_box.alive(waiting)) return;
    await _closePlayer();
    if (!nav.mounted || !_box.alive(waiting)) return;
    _awaitPlayback(_push(nav, r, posMs), from, item.name, id: waiting);
    if (from.isNotEmpty) _notice(nav, from, item.name, before);
  }

  Route<void> _push(NavigatorState nav, HandoffResolved r, int posMs) {
    final item = r.item!;
    final live = item.contentType == ContentType.liveStream;
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'handoff'),
      builder: (_) => screenBuilder != null
          ? screenBuilder!(r, posMs)
          : live
          // Con su lista de canales y su zapping, como al abrirlo a mano.
          ? LiveStreamScreen(content: item)
          : Scaffold(
              backgroundColor: RensiColors.dark(amoled: true).bg,
              body: DrivePlayerGate(
                item: item,
                queue: r.queue.isEmpty ? null : r.queue,
                builder: (item, queue) => PlayerWidget(
                  contentItem: item,
                  queue: queue,
                  // Sin posición decide el historial de este aparato.
                  startPositionMs: posMs > 0 ? posMs : null,
                  skipCastGate: true,
                ),
              ),
            ),
    );
    unawaited(nav.push(route));
    return route;
  }

  Future<_Snapshot?> _snapshot() async {
    final draft = _playingDraft();
    final item = PlayerState.currentContent;
    if (draft == null || item == null) return null;
    return _Snapshot(item, List.of(PlayerState.queue ?? const []), _position());
  }

  HandoffDraft? _playingDraft() {
    if (!PlayerState.isPlayerActive ||
        PlayerState.incognito.value ||
        (castSessionActive?.call() ?? false)) {
      return null;
    }
    final item = PlayerState.currentContent;
    return item == null ? null : handoffDraftOf(item, playlist: catalog.active);
  }

  int _position() {
    final item = PlayerState.currentContent;
    if (item == null || item.contentType == ContentType.liveStream) return 0;
    return PlayerState.activePlayer?.state.position.inMilliseconds ?? 0;
  }

  @override
  Future<HandoffReply?> nowPlaying(String Function(String url) urlKey) async {
    if (!PlayerState.isPlayerActive) return null;
    // Se reproduce algo que no se cuenta (oculto, sin rastro, otro tipo de
    // envío): se dice SOLO que hay algo y si ya se ve, sin referencia. Quien
    // acaba de enviar lo necesita para saber que llegó; no hay qué traerse.
    final untold = HandoffReply(HandoffCode.playing, state: _playState());
    final draft = _playingDraft();
    if (draft == null) return untold;
    final ref = draft.needsUrlKey
        ? draft.ref.withUrlKey(urlKey(draft.url))
        : draft.ref;
    if (!ref.isValid) return untold;
    // Lo que aquí no deja rastro tampoco se le cuenta a otro aparato.
    if (await CastPrivacy.hides(
      playlistId: catalog.active?.id ?? '',
      contentType: ref.contentType,
      streamId: ref.id,
      seriesId: ref.seriesId,
      title: '${ref.seriesTitle} ${ref.title}',
    )) {
      return untold;
    }
    return HandoffReply(HandoffCode.playing,
        ref: ref, posMs: _position(), state: _playState());
  }

  /// «Abriendo» hasta la primera imagen o el primer avance de verdad: quien
  /// envía no suelta su conexión antes.
  String _playState() {
    final state = PlayerState.activePlayer?.state;
    if (state == null) return HandoffReply.opening;
    final started = (state.width ?? 0) > 0 || state.position > Duration.zero;
    return started && !state.buffering
        ? HandoffReply.nowPlaying
        : HandoffReply.opening;
  }

  @override
  Future<void> release({String to = ''}) async {
    // Algo enviado que aún no suena (PIN pendiente, app en segundo plano):
    // «déjalo» también lo retira, para que no arranque después.
    if (!PlayerState.isPlayerActive) {
      _box.cancelAny();
      return;
    }
    final before = await _snapshot();
    await _closePlayer();
    final context = _navigator()?.context;
    if (to.isEmpty || context == null || !context.mounted) return;
    final shown = notices;
    if (shown != null) {
      return shown.movedAway(
        to: to,
        title: before?.item.name ?? '',
        keepHere: () async {
          final nav = _navigator();
          if (before == null || nav == null || !nav.mounted) return;
          _push(
              nav,
              HandoffResolved(HandoffCode.opened,
                  item: before.item, queue: before.queue),
              before.posMs);
        },
      );
    }
    RensiToast.show(context, context.loc.env_moved_to(to),
        icon: RensiIcons.castOn);
  }

  @override
  void pauseLocal() => unawaited(PlayerState.activePlayer?.pause());

  @override
  void resumeLocal() => unawaited(PlayerState.activePlayer?.play());

  /// Cierra el reproductor y espera a que suelte su conexión y su
  /// decodificador: dos a la vez son dos conexiones de la cuenta.
  Future<void> _closePlayer() async {
    if (!PlayerState.isPlayerActive) return;
    if (!AppNavigation.prepareForExternalLink()) {
      _navigator()?.popUntil((r) => r.isFirst);
    }
    for (var i = 0; i < 40 && PlayerState.isPlayerActive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await PlayerState.released
        .timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  // ── Aviso con deshacer ────────────────────────────────────────────────────

  Route<bool>? _noticeRoute;
  Timer? _noticeTimer;

  void _hideNotice() {
    _noticeTimer?.cancel();
    final route = _noticeRoute;
    _noticeRoute = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  /// «Recibido de [from]» sobre lo recién abierto. OK lo quita; «Deshacer»
  /// cierra lo recibido y vuelve a lo que había. Se va solo.
  void _notice(
      NavigatorState nav, String from, String title, _Snapshot? before) {
    Future<void> undoIt() async {
      await _closePlayer();
      if (before == null || !nav.mounted) return;
      _push(
          nav,
          HandoffResolved(HandoffCode.opened,
              item: before.item, queue: before.queue),
          before.posMs);
    }

    final shown = notices;
    if (shown != null) {
      return shown.received(
        from: from,
        title: title,
        live: PlayerState.currentContent?.contentType == ContentType.liveStream,
        undo: undoIt,
      );
    }
    _hideNotice();
    // Tras el fotograma en que entra el reproductor, para quedar encima.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!nav.mounted) return;
      final route = _noticeRoute = RawDialogRoute<bool>(
        barrierDismissible: true,
        barrierLabel: '',
        barrierColor: null,
        transitionDuration: const Duration(milliseconds: 120),
        pageBuilder: (_, __, ___) =>
            HandoffReceivedCard(from: from, title: title),
      );
      _noticeTimer = Timer(noticeFor, _hideNotice);
      unawaited(nav.push(route).then((undo) async {
        if (identical(_noticeRoute, route)) {
          _noticeRoute = null;
          _noticeTimer?.cancel();
        }
        if (undo == true) await undoIt();
      }));
    });
    WidgetsBinding.instance.scheduleFrame();
  }
}

class _Snapshot {
  final ContentItem item;
  final List<ContentItem> queue;
  final int posMs;
  const _Snapshot(this.item, this.queue, this.posMs);
}

/// Tarjeta «Recibido de…» con sus dos botones, abajo, sin tapar la imagen.
class HandoffReceivedCard extends StatelessWidget {
  const HandoffReceivedCard(
      {super.key, required this.from, required this.title});
  final String from;
  final String title;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.all(m.marginV),
          child: Material(
            color: c.surface2,
            borderRadius: RensiRadius.containerAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: RensiSpace.s4, vertical: RensiSpace.s3),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(RensiIcons.castOn, color: c.accentText),
                    const SizedBox(width: RensiSpace.s3),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(loc.env_received_from(from),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.bodyStrong.copyWith(color: c.text)),
                          if (title.isNotEmpty)
                            Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.caption.copyWith(color: c.text2)),
                        ],
                      ),
                    ),
                    const SizedBox(width: RensiSpace.s4),
                    RensiButton(
                      key: const ValueKey('f:relevo:aceptar'),
                      label: loc.env_keep,
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                    const SizedBox(width: RensiSpace.s2),
                    RensiButton(
                      key: const ValueKey('f:relevo:deshacer'),
                      label: loc.env_undo,
                      style: RensiButtonStyle.secondary,
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
