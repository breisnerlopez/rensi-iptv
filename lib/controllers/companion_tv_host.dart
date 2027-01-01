// El «compañero del móvil» visto desde la app de la TV: lo que hacen de verdad
// las órdenes de lib/services/commands/areas/ (escribir en el campo con foco,
// teclas, buscar en el catálogo, «Seguir viendo», «Ver después» y el
// reproductor).
//
// Todo se resuelve con la lista y la base de datos de ESTE aparato. Lo que sale
// hacia el móvil son referencias (HandoffRef) y datos ya filtrados: lo que el
// control parental, el modo privado o el bloqueo con PIN ocultan aquí, no se
// cuenta fuera.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;

import '../input/remote_context.dart';
import '../models/content_type.dart';
import '../models/favorite.dart';
import '../models/playlist_content_model.dart';
import '../models/playlist_model.dart';
import '../models/watch_history.dart';
import '../repositories/favorites_repository.dart';
import '../repositories/search_repository.dart';
import '../services/app_lock.dart';
import '../services/app_navigator.dart';
import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_privacy.dart';
import '../services/commands/app_commands.dart';
import '../services/commands/areas/companion_commands.dart';
import '../services/event_bus.dart';
import '../services/local_hub/hub_events.dart';
import '../services/parental_categories.dart';
import '../services/player_state.dart';
import '../services/watch_history_service.dart';
import '../utils/navigate_by_content_type.dart';
import '../widgets/cast/cast_receiver_runtime.dart';
import '../widgets/cast/cast_remote_input.dart';
import '../widgets/cast/handoff_host.dart';
import '../widgets/player-buttons/video_next_episode_widget.dart'
    show hasNextEpisode;

bool _areaAdded = false;
StreamSubscription<void>? _textChanges;
Timer? _textDebounce;

/// Engancha el compañero al receptor de la TV. Se llama UNA vez al arrancar
/// la app (repetirlo no hace nada): apunta el área de órdenes y, antes de cada
/// arranque del receptor ([CastReceiverRuntime.beforeStart]), declara quién
/// puede escuchar sus avisos.
///
/// También empieza a avisar a los móviles suscritos de qué campo de texto
/// tiene el foco (tema `text`).
void registerCompanionArea() {
  if (_areaAdded) return;
  _areaAdded = true;
  CastReceiverRuntime.areas.add(CommandArea(
    CompanionCommands.names,
    () => appCompanionCommands(
        enabled: () => (_started ?? CastReceiverRuntime.instance).companionOn),
  ));
  CastReceiverRuntime.beforeStart.add((runtime) {
    _started = runtime;
    defineCompanionTopics(AppCommands.instance.events,
        enabled: () => runtime.companionOn);
  });
  publishTextChanges();
}

/// El receptor que arrancó (en la app, el único que hay).
CastReceiverRuntime? _started;

/// Quién escucha los avisos del compañero (el campo con foco y la pantalla):
/// quien puede manejar, y solo con «Conectar el móvil» encendido. Se mira al
/// suscribirse y en cada envío.
void defineCompanionTopics(HubEvents events, {required bool Function() enabled}) {
  bool rule(CommandContext c) => enabled() && c.can(companionPermission);
  events
    ..define(HubTopic.text, rule)
    ..define(HubTopic.state, rule);
}

/// Avisa del campo enfocado cada vez que cambia (otro campo, o lo escrito con
/// el mando). De una clave solo sale que lo es, nunca su contenido.
void publishTextChanges({AppCommands? commands}) {
  RemoteTextTargets.fallback ??= focusedTextTarget;
  void publish() {
    _textDebounce?.cancel();
    _textDebounce = Timer(const Duration(milliseconds: 120), () {
      if (AppLock.locked.value) return;
      final events = (commands ?? AppCommands.instance).events;
      if (!events.hasSubscribers(HubTopic.text)) return;
      unawaited(events.publish(
          HubTopic.text,
          // A cada uno lo que puede ver: el contenido solo si el campo tiene
          // eco y su papel lo permite (text_commands.dart, textEchoes).
          (c) => textStateOf(RemoteTextTargets.current, c.role)));
    });
  }

  unawaited(_textChanges?.cancel());
  _textChanges = RemoteTextTargets.changes.listen((_) => publish());
  // El foco que pasa a (o sale de) un campo de texto corriente.
  FocusManager.instance.removeListener(_onFocusChanged);
  FocusManager.instance.addListener(_onFocusChanged);
}

/// El controlador del campo con foco: lo que se escribe en él con el mando
/// también se avisa, no solo el cambio de campo.
TextEditingController? _watched;

void _watch(TextEditingController? controller) {
  if (identical(controller, _watched)) return;
  try {
    _watched?.removeListener(RemoteTextTargets.notifyChanged);
  } catch (_) {/* ya destruido */}
  _watched = controller;
  try {
    controller?.addListener(RemoteTextTargets.notifyChanged);
  } catch (_) {
    _watched = null;
  }
}

void _onFocusChanged() {
  _watch(_focusedField()?.widget.controller);
  RemoteTextTargets.notifyChanged();
}

/// Deja de avisar del campo enfocado (pruebas, o al apagar el receptor).
void stopPublishingTextChanges() {
  unawaited(_textChanges?.cancel());
  _textChanges = null;
  _textDebounce?.cancel();
  _textDebounce = null;
  FocusManager.instance.removeListener(_onFocusChanged);
  _watch(null);
}

/// Las órdenes del compañero con la app de verdad debajo. [enabled] es el
/// interruptor de Ajustes.
List<AppCommand> appCompanionCommands({bool Function()? enabled}) {
  RemoteTextTargets.fallback ??= focusedTextTarget;
  if (!TvOnlyPrompts.checks.contains(_dialogCheck)) {
    TvOnlyPrompts.checks.add(_dialogCheck);
  }
  return companionCommands(
    CompanionHosts(
      text: () => RemoteTextTargets.current,
      nav: const AppNavHost(),
      search: AppSearchHost(),
      library: AppLibraryHost(),
      playback: AppPlaybackHost(),
    ),
    enabled: enabled,
    locked: () => AppLock.locked.value,
  );
}

bool _dialogCheck() => tvDialogOnTop();

// ── Texto ───────────────────────────────────────────────────────────────────

EditableTextState? _focusedField() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || !context.mounted) return null;
  if (context is StatefulElement && context.state is EditableTextState) {
    return context.state as EditableTextState;
  }
  return context.findAncestorStateOfType<EditableTextState>();
}

/// El campo de texto que tiene el foco en esta app, como destino de lo que se
/// escribe desde el móvil. null si el foco no está en un campo.
RemoteTextTarget? focusedTextTarget() {
  final field = _focusedField();
  if (field == null || field.widget.readOnly) return null;
  final type = field.widget.keyboardType;
  final action = field.widget.textInputAction;
  final decoration = field.context
      .findAncestorWidgetOfExactType<InputDecorator>()
      ?.decoration;
  return RemoteTextTarget(
    read: () => field.mounted ? field.textEditingValue.text : '',
    write: (value, {required from}) {
      if (!field.mounted) return;
      field.userUpdateTextEditingValue(
        TextEditingValue(
            text: value,
            selection: TextSelection.collapsed(offset: value.length)),
        SelectionChangedCause.keyboard,
      );
    },
    submit: () {
      if (field.mounted) {
        field.performAction(action ?? TextInputAction.done);
      }
    },
    label: decoration?.labelText ?? decoration?.hintText ?? '',
    kind: action == TextInputAction.search
        ? RemoteTextKind.search
        : type == TextInputType.url
            ? RemoteTextKind.url
            : type == TextInputType.number || type == TextInputType.phone
                ? RemoteTextKind.number
                : RemoteTextKind.text,
    identity: field,
    // Un campo que ninguna pantalla apuntó: no se sabe qué guarda (el usuario
    // de una lista, su dirección…), así que su contenido no sale. Quien quiera
    // eco lo apunta con RemoteTextTargets.push.
    echo: false,
    secret: field.widget.obscureText ||
        type == TextInputType.visiblePassword,
  );
}

/// Hay algo encima de todo que pregunta al que está delante de la TV: un
/// diálogo de Flutter o de la app (`showRensiDialog`: «¿Borrar la lista?»,
/// restaurar una copia, «¿Recibir la configuración?», el PIN parental,
/// «¿Sigues ahí?», el código para emparejar) o un menú. No lo contesta nadie
/// desde fuera. Se mira por lo que ES la ruta (una ventana emergente con su
/// barrera), no por una lista de nombres: un diálogo nuevo queda cubierto sin
/// que nadie se acuerde de apuntarlo. Lo único emergente que sí se recorre
/// desde fuera son los paneles que su pantalla marcó con `RemoteNavigable`.
bool tvDialogOnTop([NavigatorState? navigator]) {
  final nav = navigator ?? appNavigatorKey.currentState;
  if (nav == null) return false;
  Route<Object?>? top;
  nav.popUntil((r) {
    top = r;
    return true;
  });
  return top is PopupRoute && !TvOnlyScreens.navigable.contains(top);
}

// ── Teclas ──────────────────────────────────────────────────────────────────

class AppNavHost implements NavHost {
  const AppNavHost();

  @override
  bool get backLeavesPlayer {
    if (!PlayerState.isPlayerActive) return false;
    // Un panel del reproductor abierto: «Atrás» solo lo cierra.
    if (PlayerState.showChannelList ||
        PlayerState.showVideoInfo ||
        PlayerState.showVideoSettings ||
        (RemoteContextInfo.playerControlsOpen?.call() ?? false)) {
      return false;
    }
    // Un diálogo o una hoja encima: «Atrás» cierra eso, no el vídeo.
    Route<Object?>? top;
    appNavigatorKey.currentState?.popUntil((r) {
      top = r;
      return true;
    });
    return top is! PopupRoute;
  }

  @override
  bool get backLeavesApp {
    if (PlayerState.isPlayerActive) return false;
    final nav = appNavigatorKey.currentState;
    return nav != null && !nav.canPop();
  }

  @override
  bool press(String key) => CastRemoteInput.handle(key);
}

// ── Catálogo ────────────────────────────────────────────────────────────────

String _kindOf(ContentType t) => switch (t) {
      ContentType.liveStream => CatalogEntry.live,
      ContentType.vod => CatalogEntry.vod,
      ContentType.series => CatalogEntry.episode,
    };

/// [draft] lista para viajar: con la huella de su dirección si la lista es
/// M3U. null si por esta puerta no hay huellas.
HandoffRef? _seal(HandoffDraft? draft, String Function(String url) urlKey) {
  if (draft == null) return null;
  final ref =
      draft.needsUrlKey ? draft.ref.withUrlKey(urlKey(draft.url)) : draft.ref;
  return ref.isValid ? ref : null;
}

/// Lo compartido por buscar y biblioteca: la lista activa y cómo se pasa de un
/// título de aquí a lo que viaja, y al revés.
class _Catalog {
  const _Catalog([this.catalog = const HandoffCatalog()]);
  final HandoffCatalog catalog;

  Playlist? get active => catalog.active;
  String get source => handoffSourceOf(active);

  CatalogEntry? entryOf(
    ContentItem item,
    String Function(String url) urlKey, {
    String seriesTitle = '',
    int? episode,
    int posMs = 0,
    int durMs = 0,
    bool? saved,
  }) {
    final ref = _seal(
        handoffDraftOf(item,
            playlist: active, seriesTitle: seriesTitle, episode: episode),
        urlKey);
    if (ref == null) return null;
    return CatalogEntry(
      kind: _kindOf(item.contentType),
      ref: ref,
      title: item.name,
      seriesTitle: seriesTitle,
      image: item.imagePath,
      posMs: posMs,
      durMs: durMs,
      saved: saved,
    );
  }

  CatalogEntry showOf(String id, String title, String? image, {bool? saved}) =>
      CatalogEntry(
        kind: CatalogEntry.show,
        showId: id,
        source: source,
        title: title,
        image: image ?? '',
        saved: saved,
      );

  /// La serie [show] de la lista activa, si se enseña aquí.
  Future<ContentItem?> showItem(ShowKey show) async {
    final list = active;
    if (list == null || show.source != source) return null;
    try {
      return (await SearchRepository.instance
              .find(list, ContentType.series, show.id))
          ?.content;
    } catch (_) {
      return null;
    }
  }

  /// El título al que se refiere [key], para guardarlo o abrir su ficha. De
  /// un episodio, su serie: en «Ver después» se guardan series.
  Future<ContentItem?> itemOf(
      CatalogKey key, String Function(String url) urlKey) async {
    final show = key.show;
    if (show != null) return showItem(show);
    final ref = key.ref!;
    if (ref.contentType == 'series' && ref.seriesId.isNotEmpty) {
      return showItem(ShowKey(ref.seriesId, ref.source));
    }
    final r = await resolveHandoff(ref, urlKey, catalog: catalog);
    final item = r.item;
    if (item == null) return null;
    final rules = await ParentalCategories.load();
    return rules.shows(r.categoryId) ? item : null;
  }
}

class AppSearchHost implements SearchHost {
  AppSearchHost({
    HandoffCatalog catalog = const HandoffCatalog(),
    NavigatorState? Function()? navigator,
    HandoffHost? handoff,
    ProviderGate? provider,
  })  : _c = _Catalog(catalog),
        _own = provider,
        _handoff = handoff,
        _navigator = navigator ?? (() => appNavigatorKey.currentState);

  final _Catalog _c;
  final ProviderGate? _own;

  /// El único paso por el que una orden de fuera hace preguntar al proveedor
  /// (los episodios de una serie que esta TV aún no abrió, sin forzar): el de
  /// la base, compartido con `item.open`, para que el tope sea de la TV
  /// entera y no de cada área.
  ProviderGate get _provider =>
      _own ?? (ProviderGate.series ??= ProviderGate(_c.catalog.fetchSeries));
  final HandoffHost? _handoff;
  final NavigatorState? Function() _navigator;

  /// La misma clave que usa la base: lo ya preguntado vale para las dos.
  String _gateKey(String seriesId) => seriesId;

  @override
  Future<SearchPage?> search(
    String query, {
    required String type,
    required int offset,
    required int limit,
    required String Function(String url) urlKey,
  }) async {
    final list = _c.active;
    if (list == null) return null;
    final contentType = switch (type) {
      CatalogEntry.live => ContentType.liveStream,
      CatalogEntry.show => ContentType.series,
      _ => ContentType.vod,
    };
    // El índice ya deja fuera las categorías ocultas.
    final page = await SearchRepository.instance.search(query,
        type: contentType, playlistId: list.id, offset: offset, limit: limit);
    final rules = await ParentalCategories.load();
    final items = <CatalogEntry>[];
    for (final m in page.items) {
      final item = m.content;
      if (!rules.shows(categoryIdOf(item))) continue;
      if (contentType == ContentType.series && item.m3uItem == null) {
        items.add(_c.showOf(item.id, item.name, item.imagePath));
      } else if (_c.entryOf(item, urlKey) case final e?) {
        items.add(e);
      }
    }
    return SearchPage(items, more: page.hasMore);
  }

  @override
  Future<List<CatalogEntry>?> episodes(ShowKey show,
      {String session = ''}) async {
    final list = _c.active;
    final series = await _c.showItem(show);
    if (list == null || series == null) return null;
    final db = _c.catalog.db;
    var all = await db.getEpisodesBySeriesId(show.id, list.id);
    // Una serie que aquí nunca se abrió: sus episodios se piden al proveedor
    // con la cuenta de ESTE aparato, por el paso con tope.
    if (all.isEmpty) {
      switch (await _provider.tryAsk(_gateKey(show.id), session: session)) {
        case GateAnswer.limited:
          throw const ProviderLimited();
        case GateAnswer.yes:
          all = await db.getEpisodesBySeriesId(show.id, list.id);
        case GateAnswer.no:
      }
    }
    return [
      for (final e in all)
        if (_c.entryOf(
          ContentItem(
            e.episodeId,
            e.title,
            e.movieImage ?? series.imagePath,
            ContentType.series,
            containerExtension: e.containerExtension,
            season: e.season,
            seriesId: e.seriesId,
          ),
          (_) => '',
          seriesTitle: series.name,
          episode: e.episodeNum,
        )
            case final entry?)
          entry,
    ];
  }

  @override
  Future<String> watch(
    HandoffRef ref, {
    required int posMs,
    required String Function(String url) urlKey,
    String from = '',
    String session = '',
  }) async {
    // Un episodio que esta TV no conoce (de una serie sin abrir aquí, o
    // inventado): antes de que abrirlo haga preguntar al proveedor, se
    // pregunta por el paso con tope; si ni así existe, no se abre.
    if (ref.contentType == 'series' && ref.seriesId.isNotEmpty) {
      var known = await resolveHandoff(ref, urlKey, catalog: _c.catalog);
      if (known.code == HandoffCode.notFound) {
        switch (
            await _provider.tryAsk(_gateKey(ref.seriesId), session: session)) {
          case GateAnswer.limited:
            return CommandError.rate;
          case GateAnswer.no:
            return CompanionCode.notFound;
          case GateAnswer.yes:
        }
        known = await resolveHandoff(ref, urlKey, catalog: _c.catalog);
        if (known.code == HandoffCode.notFound) return CompanionCode.notFound;
      }
    }
    // El mismo camino que «Enviar a…» entre TV: resuelve con la lista de
    // aquí, respeta el control parental y el bloqueo, cierra lo que hubiera
    // (una sola conexión) y avisa en pantalla de quién lo manda.
    return (_handoff ?? AppHandoffHost.instance)
        .open(ref, posMs: posMs, urlKey: urlKey, from: from);
  }

  /// La ficha que se abrió desde fuera la última vez, mientras siga encima.
  Route<Object?>? _remoteDetail;

  /// La apertura en curso (hasta que su ficha se cierre).
  Object? _opening;
  DateTime _lastDetail = DateTime.fromMillisecondsSinceEpoch(0);

  static Route<Object?>? _top(NavigatorState nav) {
    Route<Object?>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  @override
  Future<String> showDetail(
      CatalogKey key, String Function(String url) urlKey,
      {String from = '', String session = ''}) async {
    if (_c.active == null) return CompanionCode.noSource;
    // Una ficha encima taparía el vídeo: antes se deja de ver.
    if (PlayerState.isPlayerActive) return CompanionCode.inPlayer;
    if (tvDialogOnTop(_navigator())) return HandoffCode.busy;
    // De una en una y sin prisa: cada ficha mueve la pantalla de la TV.
    final now = DateTime.now();
    if (now.difference(_lastDetail) < const Duration(milliseconds: 1500)) {
      return CommandError.rate;
    }
    _lastDetail = now;
    final item = await _c.itemOf(key, urlKey);
    if (item == null) return CompanionCode.notFound;
    // La ficha de una serie que aquí no se abrió pide sus episodios al
    // proveedor: eso pasa antes por el tope. Con ellos ya guardados, la ficha
    // no vuelve a preguntar.
    if (item.contentType == ContentType.series && item.m3uItem == null) {
      final list = _c.active!;
      final have = await _c.catalog.db.getEpisodesBySeriesId(item.id, list.id);
      if (have.isEmpty) {
        switch (await _provider.tryAsk(_gateKey(item.id), session: session)) {
          case GateAnswer.limited:
            return CommandError.rate;
          case GateAnswer.no:
            return CompanionCode.notFound;
          case GateAnswer.yes:
        }
      }
    }
    final rules = await ParentalCategories.load();
    final asks = rules.asks(categoryIdOf(item));
    final nav = _navigator();
    if (nav == null || !nav.mounted) return CommandError.failed;
    if (tvDialogOnTop(nav)) return HandoffCode.busy;
    _lastDetail = DateTime.now();
    // No se apilan: si la ficha de antes (abierta desde fuera) sigue encima,
    // esta la sustituye.
    final before = _remoteDetail;
    if (before != null && before.isActive && identical(_top(nav), before)) {
      nav.removeRoute(before);
    }
    _remoteDetail = null;
    final under = _top(nav);
    final opening = _opening = Object();
    // Si pide el PIN, se escribe aquí, delante de la TV; el móvil no espera.
    // El futuro acaba cuando la ficha se cierra.
    unawaited(navigateByContentType(nav.context, item).whenComplete(() {
      if (!identical(_opening, opening)) return;
      _opening = null;
      _remoteDetail = null;
    }).catchError((Object _) {}));
    // La ficha entra un instante después (o tras el PIN): se apunta cuando
    // aparece, para poder sustituirla.
    var tries = 0;
    void capture() {
      if (!identical(_opening, opening) || !nav.mounted) return;
      final top = _top(nav);
      if (!identical(top, under) && top is PageRoute) {
        _remoteDetail = top;
        return;
      }
      if (++tries < 240) Timer(const Duration(milliseconds: 250), capture);
    }

    scheduleMicrotask(capture);
    return asks ? CompanionCode.parental : SearchCommands.opened;
  }
}

class AppLibraryHost implements LibraryHost {
  AppLibraryHost({HandoffCatalog catalog = const HandoffCatalog()})
      : _c = _Catalog(catalog);

  final _Catalog _c;

  Future<bool> _hidden(String type, String id,
          {String seriesId = '', String title = ''}) =>
      CastPrivacy.hides(
        playlistId: _c.active?.id ?? '',
        contentType: type,
        streamId: id,
        seriesId: seriesId,
        title: title,
      ).catchError((_) => true);

  ContentItem? _m3u(String id, ContentType type) {
    for (final m in _c.catalog.m3uItems) {
      if (m.id == id) {
        return ContentItem(m.id, m.name ?? '', m.tvgLogo ?? '', type,
            m3uItem: m);
      }
    }
    return null;
  }

  @override
  Future<List<CatalogEntry>?> continueWatching(
      int limit, String Function(String url) urlKey) async {
    final list = _c.active;
    if (list == null) return null;
    final rows = collapseSeriesByLatest(resumableFrom(
        await WatchHistoryService().getContinueWatching(list.id)));
    final out = <CatalogEntry>[];
    for (final h in rows) {
      if (out.length >= limit) break;
      final series = h.contentType == ContentType.series;
      if (await _hidden(series ? 'series' : 'vod', h.streamId,
          seriesId: h.seriesId ?? '', title: h.title)) {
        continue;
      }
      final item = list.type == PlaylistType.m3u
          ? _m3u(h.streamId, h.contentType)
          : ContentItem(h.streamId, h.title, h.imagePath ?? '', h.contentType,
              containerExtension: h.containerExtension,
              seriesId: h.seriesId);
      if (item == null) continue;
      final entry = _c.entryOf(item, urlKey,
          posMs: h.watchDuration?.inMilliseconds ?? 0,
          durMs: h.totalDuration?.inMilliseconds ?? 0);
      if (entry != null) {
        out.add(CatalogEntry(
          kind: entry.kind,
          ref: entry.ref,
          title: h.title,
          image: h.imagePath ?? '',
          posMs: entry.posMs,
          durMs: entry.durMs,
        ));
      }
    }
    return out;
  }

  @override
  Future<List<CatalogEntry>?> later(
      int limit, String Function(String url) urlKey) async {
    final list = _c.active;
    if (list == null) return null;
    final List<Favorite> all = await FavoritesRepository().getAllFavorites();
    all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final out = <CatalogEntry>[];
    for (final f in all) {
      if (out.length >= limit) break;
      final type = switch (f.contentType) {
        ContentType.liveStream => 'live',
        ContentType.vod => 'vod',
        ContentType.series => 'series',
      };
      final show = f.contentType == ContentType.series;
      if (await _hidden(type, f.streamId,
          seriesId: show ? f.streamId : '', title: f.name)) {
        continue;
      }
      if (show && list.type != PlaylistType.m3u) {
        out.add(_c.showOf(f.streamId, f.name, f.imagePath, saved: true));
        continue;
      }
      final item = list.type == PlaylistType.m3u
          ? _m3u(f.m3uItemId ?? f.streamId, f.contentType)
          : ContentItem(f.streamId, f.name, f.imagePath ?? '', f.contentType);
      if (item == null) continue;
      if (_c.entryOf(item, urlKey, saved: true) case final e?) out.add(e);
    }
    return out;
  }

  @override
  Future<bool?> isSaved(
      CatalogKey key, String Function(String url) urlKey) async {
    if (_c.active == null) return null;
    final item = await _c.itemOf(key, urlKey);
    if (item == null) return null;
    return FavoritesRepository().isFavorite(item.id, item.contentType);
  }

  @override
  Future<bool?> save(
      CatalogKey key, bool on, String Function(String url) urlKey) async {
    if (_c.active == null) return null;
    final item = await _c.itemOf(key, urlKey);
    if (item == null) return null;
    final repo = FavoritesRepository();
    final saved = await repo.isFavorite(item.id, item.contentType);
    if (saved == on) return on;
    on
        ? await repo.addFavorite(item)
        : await repo.removeFavorite(item.id, item.contentType);
    return on;
  }
}

// ── Reproductor ─────────────────────────────────────────────────────────────

class AppPlaybackHost implements PlaybackHost {
  AppPlaybackHost({HandoffHost? handoff, LibraryHost? library})
      : _handoff = handoff,
        _library = library;

  final HandoffHost? _handoff;
  final LibraryHost? _library;

  Player? get _player =>
      PlayerState.isPlayerActive ? PlayerState.activePlayer : null;

  @override
  bool get active => _player != null;

  @override
  bool get isLive =>
      PlayerState.currentContent?.contentType == ContentType.liveStream;

  bool get _hasNext => hasNextEpisode(
        contentType: PlayerState.currentContent?.contentType,
        queue: PlayerState.queue,
        currentIndex: PlayerState.currentIndex,
      );

  @override
  Future<PlaybackSnapshot?> snapshot(
      String Function(String url) urlKey) async {
    final player = _player;
    if (player == null) return null;
    final s = player.state;
    // Lo que no deja rastro aquí (incógnito, oculto, enviado por un teléfono
    // con su cuenta) se puede pausar, pero no se cuenta qué es.
    HandoffReply? now;
    try {
      now = await (_handoff ?? AppHandoffHost.instance).nowPlaying(urlKey);
    } catch (_) {/* sin base de datos: no se cuenta */}
    final ref = now?.ref;
    bool? saved;
    if (ref != null) {
      try {
        saved = await (_library ?? AppLibraryHost())
            .isSaved(CatalogKey.ref(ref), urlKey);
      } catch (_) {/* no se sabe */}
    }
    final live = isLive;
    return PlaybackSnapshot(
      playing: s.playing,
      buffering: s.buffering && s.playing,
      posMs: live ? 0 : s.position.inMilliseconds,
      durMs: live ? 0 : s.duration.inMilliseconds,
      live: live,
      rate: s.rate,
      title: ref?.title ?? '',
      seriesTitle: ref?.seriesTitle ?? '',
      season: ref?.season,
      episode: ref?.episode,
      hasNext: _hasNext,
      ref: ref,
      saved: saved,
    );
  }

  @override
  Future<void> stop({String to = ''}) =>
      (_handoff ?? AppHandoffHost.instance).release(to: to);

  @override
  void toggle({bool? play}) {
    final player = _player;
    if (player == null || play == player.state.playing) return;
    // Por el camino del propio reproductor: así enseña su barra.
    EventBus().emit('cast_play_pause', true);
  }

  @override
  void seekTo(int ms) => EventBus().emit('cast_seek', ms);

  @override
  bool next() {
    if (!_hasNext) return false;
    EventBus()
        .emit('player_content_item_index_changed', PlayerState.currentIndex + 1);
    return true;
  }

  static bool _real(String id) => id != 'auto' && id != 'no';

  @override
  PlaybackTracks get tracks {
    final audios = [for (final t in PlayerState.audios) if (_real(t.id)) t];
    final selectedAudio = PlayerState.selectedAudio.id;
    final subtitle = PlayerState.selectedSubtitle.id;
    return PlaybackTracks(
      audio: [
        for (final t in audios)
          PlaybackTrack(
            id: t.id,
            language: t.language ?? '',
            title: t.title ?? '',
            channels: t.audiochannels ?? t.channelscount,
            codec: t.codec ?? '',
            // Con «Auto» suena la primera.
            selected: t.id == selectedAudio ||
                !_real(selectedAudio) && identical(t, audios.first),
          ),
      ],
      subtitles: [
        for (final t in PlayerState.subtitles)
          if (_real(t.id))
            PlaybackTrack(
              id: t.id,
              language: t.language ?? '',
              title: t.title ?? '',
              codec: t.codec ?? '',
              selected: t.id == subtitle,
            ),
      ],
    );
  }

  @override
  bool selectAudio(String id) {
    for (final t in PlayerState.audios) {
      if (t.id == id && _real(id)) {
        EventBus().emit('audio_track_changed', t);
        return true;
      }
    }
    return false;
  }

  @override
  bool selectSubtitle(String id) {
    if (id.isEmpty) {
      EventBus().emit('subtitle_track_changed', SubtitleTrack.no());
      return true;
    }
    for (final t in PlayerState.subtitles) {
      if (t.id == id && _real(id)) {
        EventBus().emit('subtitle_track_changed', t);
        return true;
      }
    }
    return false;
  }

  @override
  void setRate(double rate) => EventBus().emit('playback_speed_changed', rate);
}
