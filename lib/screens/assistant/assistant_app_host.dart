import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/screens/assistant/assistant_texts.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/live/live_handover.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/trailer_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Lo que el asistente hace de verdad en la app: abrir, reproducir, preguntar
/// y cambiar ajustes, por los mismos caminos que usa el mando.
class AssistantAppHost implements AssistantHost {
  AssistantAppHost(this._context, {SettingsStore? store, TrailerService? trailers})
      : _store = store ?? SettingsStore(),
        _trailers = trailers ?? TrailerService();

  /// La pantalla del asistente: los diálogos salen sobre ella.
  final BuildContext Function() _context;
  final SettingsStore _store;
  final TrailerService _trailers;
  bool _storeLoaded = false;

  /// Hay una pregunta en pantalla: mientras, nada abre otra pantalla.
  bool _asking = false;

  /// Lo que se deja una confirmación sin contestar.
  static const confirmTimeout = Duration(seconds: 60);

  Future<void> prepare() async {
    if (_storeLoaded) return;
    _storeLoaded = true;
    _store.tv = isTv;
    try {
      await _store.load();
    } catch (_) {
      // Sin los datos de más, las preferencias se leen igual.
    }
  }

  void dispose() => _store.dispose();

  @override
  bool get isTv => ResponsiveHelper.isTelevisionDevice;

  BuildContext? get _live {
    final c = _context();
    return c.mounted ? c : null;
  }

  // --- Preguntar --------------------------------------------------------------

  @override
  Future<bool> confirm(AssistantConfirm what,
      {String? subject, int? count}) async {
    final context = _live;
    if (context == null) return false;
    final (question, yes) =
        context.loc.assistantConfirm(what, subject: subject, count: count);
    return _ask(context, question, yes);
  }

  @override
  Future<bool> confirmChange(AssistantChange change, String subject) async {
    final context = _live;
    if (context == null) return false;
    final (question, yes) = context.loc.assistantChange(change, subject);
    return _ask(context, question, yes);
  }

  /// La pregunta la escribe la app; el foco nace en «Cancelar» y, sin
  /// respuesta, se cierra sola como un «no».
  Future<bool> _ask(BuildContext context, String question, String yes) async {
    if (_asking) return false; // una pregunta cada vez
    _asking = true;
    // Solo la contesta quien está delante de la TV: ni otra TV, ni el móvil,
    // ni la página pulsan «sí» por él.
    final prompt = TvOnlyPrompts.enter('asistente: confirmación');
    final loc = context.loc;
    final navigator = Navigator.of(context, rootNavigator: true);
    final answer = Completer<bool>();
    Route<dynamic>? own, before;
    Timer? timer;
    navigator.popUntil((route) {
      before = route;
      return true;
    });
    void grab() => navigator.popUntil((route) {
          if (!identical(route, before)) own = route;
          return true;
        });
    try {
      unawaited(showRensiDialog<bool>(
        context,
        title: loc.asi_confirm_title,
        message: question,
        actions: [
          RensiDialogAction(label: loc.asi_cancel, value: false, autofocus: true),
          RensiDialogAction(
            label: yes,
            value: true,
            style: RensiButtonStyle.destructive,
          ),
        ],
      ).then((ok) {
        if (!answer.isCompleted) answer.complete(ok ?? false);
      }, onError: (Object _) {
        if (!answer.isCompleted) answer.complete(false);
      }));
      // La ruta recién apilada es la de esta pregunta: al caducar se quita
      // ESA, aunque para entonces haya otra pantalla encima.
      grab();
      if (own == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (own == null && !answer.isCompleted && navigator.mounted) grab();
        });
      }
      timer = Timer(confirmTimeout, () {
        if (answer.isCompleted) return;
        answer.complete(false);
        final route = own;
        if (route != null && route.isActive && navigator.mounted) {
          navigator.removeRoute(route);
        }
      });
      return await answer.future;
    } finally {
      timer?.cancel();
      TvOnlyPrompts.leave(prompt);
      _asking = false;
    }
  }

  @override
  Future<bool> connectionsFull() async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null) return false;
    final max = await LiveConnections.max(playlist);
    if (max == null) return false; // el proveedor no lo dice
    // La reproducción en curso no cuenta: [afterRelease] no abre nada hasta
    // que ha soltado su conexión.
    final playing = PlayerState.isPlayerActive || PlayerState.replacing ? 1 : 0;
    return await LiveConnections.inUse() - playing >= max;
  }

  @override
  Future<bool> switchSource(Playlist playlist) async {
    final context = appNavigatorKey.currentContext;
    if (context == null || _asking) return false;
    return afterRelease((c) => c
        .read<PlaylistController>()
        .openPlaylist(c, playlist));
  }

  /// Una sola vía de reproducción: lo que suena se cierra y, solo cuando ha
  /// soltado del todo su conexión con el proveedor, se llama a [go]. Falso,
  /// sin abrir nada, si no termina de cerrarse. Es el mismo relevo que usa el
  /// cambio de canal (`replacePlayer`).
  @visibleForTesting
  Future<bool> afterRelease(
    Future<void> Function(BuildContext) go, {
    NavigatorState? navigator,
    bool Function(Widget w)? isPlayer,
  }) async {
    bool open() {
      final context = _live ?? appNavigatorKey.currentContext;
      if (context == null || !context.mounted) return false;
      // Las funciones de navegación vuelven al CERRAR lo abierto: no se espera.
      unawaited(go(context).catchError((Object _) {}));
      return true;
    }

    if (PlayerState.replacing) return false; // ya hay un relevo en marcha
    if (!PlayerState.isPlayerActive) return open();
    final nav = navigator ?? appNavigatorKey.currentState;
    if (nav == null) return false;
    var opened = false;
    final released = await replacePlayer(nav, () async {
      opened = open();
    },
        // ignore: invalid_use_of_visible_for_testing_member
        isPlayer: isPlayer);
    return released && opened;
  }

  @override
  Future<bool> verifyPin() async {
    final context = _live;
    if (context == null) return false;
    final prompt = TvOnlyPrompts.enter('asistente: PIN');
    try {
      return await showParentalPinDialog(context, always: true);
    } finally {
      TvOnlyPrompts.leave(prompt);
    }
  }

  // --- Abrir y reproducir -----------------------------------------------------

  /// Deja que la ruta se apile y dice si el control parental dejó pasar. Las
  /// funciones de navegación vuelven al CERRAR lo abierto, y eso no se espera.
  Future<HostResult> _launch(
      ContentItem content, Future<void> Function(BuildContext) go) async {
    final context = _live;
    if (context == null || _asking) return HostResult.unavailable;
    if (!await parentalAllowsContent(context, content)) {
      return HostResult.blocked;
    }
    // Con el PIN recién dado, la segunda comprobación ya no pregunta.
    return await afterRelease(go) ? HostResult.done : HostResult.unavailable;
  }

  @override
  Future<HostResult> open(AssistantItem item) async {
    final content = await item.content();
    if (content == null) return HostResult.unavailable;
    return _launch(content, (c) => navigateByContentType(c, content));
  }

  @override
  Future<HostResult> play(AssistantItem item, {int? season, int? episode}) async {
    final content = await item.content();
    if (content == null) return HostResult.unavailable;
    if (item.kind != AssistantKind.series) {
      return _launch(content, (c) => playByContentType(c, content));
    }
    if (season == null) return _resumeSeries(item, content);
    if (!isXtreamCode) {
      // Las series de listas M3U se eligen en su ficha.
      return _launch(content, (c) => navigateByContentType(c, content));
    }
    final info =
        await AppState.xtreamCodeRepository?.getSeriesInfo(item.id);
    final match = info?.episodes
        .where((e) => e.season == season && e.episodeNum == episode)
        .firstOrNull;
    if (info == null || match == null) return HostResult.unavailable;
    return _launch(
      content,
      (c) => Navigator.push<void>(
        c,
        MaterialPageRoute(
          builder: (_) => EpisodeScreen(
            seriesInfo: info.seriesInfo,
            seasons: info.seasons,
            episodes: info.episodes,
            contentItem: ContentItem(
              match.episodeId,
              match.title,
              match.movieImage ?? content.imagePath,
              ContentType.series,
              containerExtension: match.containerExtension,
              season: match.season,
              seriesId: item.id,
            ),
          ),
        ),
      ),
    );
  }

  /// Sigue por el último episodio empezado; sin ninguno, abre la ficha.
  Future<HostResult> _resumeSeries(AssistantItem item, ContentItem content) async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null) return HostResult.unavailable;
    final rows = [
      for (final h in await WatchHistoryService()
          .getWatchHistoryByContentType(ContentType.series, playlist.id))
        if (h.seriesId == item.id) h,
    ];
    if (rows.isEmpty) {
      return _launch(content, (c) => navigateByContentType(c, content));
    }
    return _launch(content, (c) async {
      final controller = WatchHistoryController();
      try {
        await controller.playContent(c, rows.first);
      } finally {
        controller.dispose();
      }
    });
  }

  @override
  Future<bool> trailer({String? youtubeKey, required String query}) async {
    if (youtubeKey != null && !await _trailers.isGone(youtubeKey)) {
      if (await _trailers.open(youtubeKey, tv: isTv)) return true;
    }
    return _trailers.search(query, tv: isTv);
  }

  @override
  Future<bool> navigate(AssistantPlace screen) async {
    final section = switch (screen) {
      AssistantPlace.home => AppSection.home,
      AssistantPlace.movies => AppSection.movies,
      AssistantPlace.series => AppSection.series,
      AssistantPlace.live => AppSection.live,
      AssistantPlace.myList => AppSection.myList,
      AssistantPlace.settings => AppSection.settings,
      AssistantPlace.search || AssistantPlace.sources => null,
    };
    if (_asking) return false;
    if (section != null) return AppNavigation.openSection(section);
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return false;
    unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (context) => screen == AssistantPlace.sources
          ? const PlaylistScreen()
          : SearchRedesign(
              onOpen: (item) => navigateByContentType(context, item)),
    )));
    return true;
  }

  // --- Ajustes ----------------------------------------------------------------

  /// Lo que no se cambia hablando: el propio asistente y lo que solo tiene
  /// sentido con la pantalla delante.
  static const _vetoed = {'assistant_provider', 'assistant_on'};

  @override
  List<AssistantSetting> settings() {
    final context = _live;
    if (context == null) return const [];
    final loc = context.loc;
    final out = <AssistantSetting>[];
    for (final e in SettingsRegistry.entries) {
      if (_vetoed.contains(e.id) || !e.isVisible(_store, tv: isTv)) continue;
      if (!e.isEnabled(_store)) continue;
      final sensitive = e.category == SettingsCategory.parental;
      final section = e.category.title(loc);
      final title = e.title(loc);
      switch (e) {
        case ToggleEntry():
          out.add(AssistantSetting(
            id: e.id,
            title: title,
            section: section,
            kind: 'toggle',
            value: e.value(_store),
            sensitive: sensitive,
          ));
        case ChoiceEntry<Object>():
          out.add(AssistantSetting(
            id: e.id,
            title: title,
            section: section,
            kind: 'choice',
            value: e.value(_store),
            options: {for (final o in e.options) o.value: o.label(loc)},
            sensitive: sensitive,
          ));
        case StepperEntry():
          final value = e.value(_store);
          out.add(AssistantSetting(
            id: e.id,
            title: title,
            section: section,
            kind: 'number',
            value: value == value.roundToDouble() ? value.round() : value,
            min: e.min,
            max: e.max,
            step: e.step,
            sensitive: sensitive,
          ));
        default:
          // Textos (pueden ser direcciones o claves), acciones y tarjetas: no.
          break;
      }
    }
    return out;
  }

  @override
  Future<bool> applySetting(String id, Object value) async {
    final context = _live;
    // Lo vetado no se cambia aunque alguien llegue aquí con su nombre.
    if (context == null || _vetoed.contains(id)) return false;
    final entry =
        SettingsRegistry.entries.where((e) => e.id == id).firstOrNull;
    try {
      switch (entry) {
        case ToggleEntry() when value is bool:
          await entry.onChanged(context, _store, value);
        case ChoiceEntry<Object>():
          if (!await entry.apply(context, _store, value)) return false;
        case StepperEntry() when value is num:
          await entry.onChanged(context, _store, value.toDouble());
        default:
          return false;
      }
    } catch (_) {
      return false;
    }
    _store.refresh();
    return true;
  }

  // --- Cuentas e historial ----------------------------------------------------

  @override
  Future<void> disconnect(String account) async {
    if (account == 'trakt') {
      await TraktService.instance.disconnect();
    } else {
      await (await DriveService.instance()).disconnect();
    }
  }

  @override
  Future<void> historyChanged() async {
    EventBus().emit('history_changed', null);
    try {
      await TvHomeService.instance.historyDeleted();
    } catch (_) {
      // Sin pantalla de inicio del sistema (teléfono, pruebas).
    }
  }
}
