import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/input/remote_context.dart';
import 'package:rensi_iptv/input/remote_toast.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/input/route_guard.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/sleep_timer_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/build_media_url.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/player-buttons/sleep_timer_widget.dart';

/// Acción que este módulo sabe ejecutar sin ayuda de la pantalla.
class BuiltinAction {
  const BuiltinAction(this.available, this.run);
  final bool Function(RemoteContextInfo info) available;
  final FutureOr<void> Function(RemoteContextInfo info) run;
}

bool _always(RemoteContextInfo _) => true;
bool _player(RemoteContextInfo i) => i.context.isPlayer;
bool _vod(RemoteContextInfo i) => i.context == RemoteContext.vodPlayer;
bool _queue(RemoteContextInfo i) =>
    i.context.isPlayer && (PlayerState.queue?.length ?? 0) > 1;
bool _content(RemoteContextInfo i) =>
    i.context.isPlayer && PlayerState.currentContent != null;
bool _playlist(RemoteContextInfo _) => AppState.currentPlaylist != null;

/// El reproductor escucha estos avisos en el bus de eventos desde siempre; es el
/// contrato más estable que ofrece.
BuiltinAction _emit(
  String event,
  Object? data, [
  bool Function(RemoteContextInfo) available = _player,
]) =>
    BuiltinAction(available, (_) => EventBus().emit(event, data));

final Map<RensiAction, BuiltinAction> builtinActions = {
  RensiAction.goHome: BuiltinAction(_always, RouteGuard.popToHome),
  RensiAction.exitApp: BuiltinAction(_always, (_) => SystemNavigator.pop()),
  RensiAction.goSearch: BuiltinAction(_playlist, _openSearch),
  RensiAction.voiceSearch:
      BuiltinAction(_playlist, (i) => _openSearch(i, voice: true)),
  RensiAction.resumeLast: BuiltinAction(_playlist, (i) => _playFromHistory(i)),
  RensiAction.lastLiveChannel: BuiltinAction(
      _playlist, (i) => _playFromHistory(i, only: ContentType.liveStream)),
  RensiAction.switchPlaylist: BuiltinAction(_always, (info) {
    unawaited(_closePlayer(info));
    appNavigatorKey.currentState?.push(
      MaterialPageRoute<void>(builder: (_) => const PlaylistScreen()),
    );
  }),
  RensiAction.sleepTimer: BuiltinAction(_always, (_) => _cycleSleepTimer()),

  RensiAction.closePlayer: BuiltinAction(_player, _closePlayer),
  RensiAction.stop: BuiltinAction(_player, _closePlayer),
  RensiAction.showOptions: _emit('toggle_video_settings', true),
  // Hoy audio y subtítulos comparten panel; quien separe los selectores registra
  // estas dos acciones y deja de pasar por aquí.
  RensiAction.audioPicker: _emit('toggle_video_settings', true),
  RensiAction.subtitlePicker: _emit('toggle_video_settings', true),
  RensiAction.streamInfo: _emit('toggle_video_info', true),
  RensiAction.episodeList: _emit('toggle_channel_list', true, _queue),
  RensiAction.channelList: _emit('toggle_channel_list', true, _queue),
  // El receptor de casting ya escucha «ir a la posición N».
  RensiAction.restart: _emit('cast_seek', 0, _vod),
  RensiAction.toggleMyList: BuiltinAction(_content, (_) async {
    final saved = await FavoritesRepository()
        .toggleFavorite(PlayerState.currentContent!);
    _say((c) =>
        saved ? c.loc.added_to_favorites : c.loc.removed_from_favorites);
  }),
  RensiAction.externalPlayer: BuiltinAction(
    (i) => _content(i) && ExternalPlayerService.isSupported,
    (_) {
      final content = PlayerState.currentContent!;
      return ExternalPlayerService.open(buildMediaUrl(content),
          title: content.name);
    },
  ),
  RensiAction.screenMode: BuiltinAction(_player, (_) async {
    const fits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];
    final next =
        fits[(fits.indexOf(PlayerState.videoFit.value) + 1) % fits.length];
    PlayerState.videoFit.value = next;
    await UserPreferences.setVideoFit(PlayerState.videoFitToString(next));
    _say((c) => c.loc.map_toast_screen(switch (next) {
          BoxFit.cover => c.loc.map_screen_cover,
          BoxFit.fill => c.loc.map_screen_fill,
          _ => c.loc.map_screen_contain,
        }));
  }),
  RensiAction.cycleSpeed: BuiltinAction(_vod, (_) async {
    const speeds = [1.0, 1.25, 1.5, 1.75, 2.0, 0.5, 0.75];
    final now = await UserPreferences.getPlaybackSpeed();
    final next = speeds[(speeds.indexOf(now) + 1) % speeds.length];
    EventBus().emit('playback_speed_changed', next);
    _say((c) => c.loc.map_toast_speed('$next×'));
  }),
  RensiAction.nextAudioTrack: BuiltinAction(_player, (_) {
    final tracks = [
      for (final t in PlayerState.audios)
        if (t.id != 'auto' && t.id != 'no') t,
    ];
    if (tracks.length < 2) {
      _say((c) => c.loc.map_toast_single_audio);
      return;
    }
    final now = tracks.indexWhere((t) => t.id == PlayerState.selectedAudio.id);
    // Con «auto» no se sabe cuál suena: es la primera.
    final next = tracks[((now < 0 ? 0 : now) + 1) % tracks.length];
    EventBus().emit('audio_track_changed', next);
    _say((c) =>
        c.loc.map_toast_audio(next.title ?? next.language ?? next.id));
  }),
  RensiAction.toggleSubtitles: BuiltinAction(_player, (_) {
    final tracks = [
      for (final t in PlayerState.subtitles)
        if (t.id != 'auto' && t.id != 'no') t,
    ];
    final now = PlayerState.selectedSubtitle;
    if (now.id != 'no' && now.id != 'auto') {
      _lastSubtitle = now.id;
      EventBus().emit('subtitle_track_changed', SubtitleTrack.no());
      _say((c) => c.loc.map_toast_subtitles_off);
      return;
    }
    if (tracks.isEmpty) {
      _say((c) => c.loc.map_toast_no_subtitles);
      return;
    }
    final next = tracks.firstWhere((t) => t.id == _lastSubtitle,
        orElse: () => tracks.first);
    EventBus().emit('subtitle_track_changed', next);
    _say((c) =>
        c.loc.map_toast_subtitles(next.title ?? next.language ?? next.id));
  }),
};

String? _lastSubtitle;

void _say(String Function(BuildContext) text) => RemoteToast.show(text);

/// Cierra el reproductor y todo lo que tenga encima (la guía, un diálogo), sin
/// pedir confirmación. Termina cuando ha soltado el vídeo.
Future<void> _closePlayer(RemoteContextInfo info) async {
  final route =
      info.playerRoute ?? RemoteContextInfo.openRoutes().firstOrNull;
  final navigator = route?.navigator;
  // Con la ruta ya saliendo, `popUntil` no la encontraría y se cerraría Inicio.
  if (route == null || navigator == null || !route.isActive || route.isFirst) {
    return;
  }
  navigator.popUntil((r) => r == route || r.isFirst);
  navigator.pop();
  await route.completed;
  await WidgetsBinding.instance.endOfFrame;
}

void _openSearch(RemoteContextInfo info, {bool voice = false}) {
  unawaited(_closePlayer(info));
  appNavigatorKey.currentState?.push(
    MaterialPageRoute<void>(
      builder: (context) => SearchRedesign(
        startWithVoice: voice,
        onOpen: (item) => navigateByContentType(context, item),
      ),
    ),
  );
}

/// Lo último que se pidió reanudar, y si aún está cerrando lo anterior.
Object? _resuming;
bool _closing = false;

Future<void> _playFromHistory(
  RemoteContextInfo info, {
  ContentType? only,
}) async {
  final playlist = AppState.currentPlaylist;
  if (playlist == null) return;
  // Otra pulsación antes de que aparezca el reproductor abriría un segundo.
  if (_resuming != null &&
      (_closing || RemoteContextInfo.openRoutes().isEmpty)) {
    return;
  }
  final token = _resuming = Object();
  _closing = true;
  try {
    await _resume(info, playlist.id, only);
  } finally {
    if (identical(_resuming, token)) {
      _resuming = null;
      _closing = false;
    }
  }
}

Future<void> _resume(
    RemoteContextInfo info, String playlistId, ContentType? only) async {
  final service = WatchHistoryService();
  final List<WatchHistory> items = only == null
      ? resumableFrom(await service.getContinueWatching(playlistId))
      : await service.getWatchHistoryByContentType(only, playlistId);
  if (items.isEmpty) {
    // Sin último canal todavía: la sección, para elegir uno.
    if (only == ContentType.liveStream &&
        AppNavigation.openSection(AppSection.live)) {
      return;
    }
    _say((c) => c.loc.map_toast_nothing_to_resume);
    return;
  }
  final last =
      items.reduce((a, b) => b.lastWatched.isAfter(a.lastWatched) ? b : a);
  // Ya se está viendo: reabrirlo solo cortaría la imagen. Se quita lo de encima.
  final player = RemoteContextInfo.openRoutes().firstOrNull;
  if (player != null && PlayerState.currentContent?.id == last.streamId) {
    player.navigator?.popUntil((r) => r == player || r.isFirst);
    return;
  }
  await _closePlayer(info);
  final context = appNavigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final controller = WatchHistoryController();
  _closing = false;
  try {
    await controller.playContent(context, last);
  } finally {
    controller.dispose();
  }
}

const _sleepSteps = [15, 30, 60, 90];

void _cycleSleepTimer() {
  final service = SleepTimerService.instance;
  final left = service.remaining.value;
  // Pulsaciones seguidas suben de escalón; el último lo apaga.
  final next = left == null
      ? _sleepSteps.first
      : _sleepSteps.cast<int?>().firstWhere(
            // El margen evita quedarse en 15 si la segunda pulsación tarda.
            (m) => Duration(minutes: m!) > left + const Duration(minutes: 3),
            orElse: () => null,
          );
  if (next == null) {
    service.cancel();
    _say((c) => c.loc.map_toast_sleep_off);
    return;
  }
  service.start(Duration(minutes: next));
  _say((c) => c.loc.map_toast_sleep(
      SleepTimerWidget.formatDuration(Duration(minutes: next), c)));
}
