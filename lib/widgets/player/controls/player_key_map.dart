// Mapa de teclas del reproductor de TV: contexto × tecla → acción.
//
// Tabla pura. El módulo de remapeo puede sustituirla entera asignando
// `TvPlayerController.keyResolver`; la capa solo ejecuta acciones.
// Las flechas, OK y ATRÁS dentro de una capa abierta NO pasan por aquí (mueven
// el foco) y no son reasignables.
import 'package:flutter/services.dart';

enum PlayerKeyContext { vod, live }

enum PlayerAction {
  playPause,
  play,
  pause,
  showTransport,
  showOptions,
  seekForward,
  seekBack,
  seekForwardLarge,
  seekBackLarge,
  nextItem,
  previousItem,
  channelUp,
  channelDown,
  lastChannel,
  channelList,
  episodeList,
  audioPicker,
  subtitlePicker,
  toggleSubtitles,
  toggleFavorite,
  streamInfo,
  exit,

  /// Cierra el vídeo y abre TV en vivo.
  goToLive,
}

/// Acción de pulsación corta y, si la hay, la de mantener.
class PlayerKeyBinding {
  const PlayerKeyBinding(this.tap, {this.hold});
  final PlayerAction tap;
  final PlayerAction? hold;
}

typedef PlayerKeyResolver = PlayerKeyBinding? Function(
    PlayerKeyContext context, LogicalKeyboardKey key);

bool isOkKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.gameButtonA;

bool isBackKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.goBack ||
    k == LogicalKeyboardKey.escape ||
    k == LogicalKeyboardKey.browserBack;

final Map<LogicalKeyboardKey, int> _digits = {
  LogicalKeyboardKey.digit0: 0, LogicalKeyboardKey.numpad0: 0,
  LogicalKeyboardKey.digit1: 1, LogicalKeyboardKey.numpad1: 1,
  LogicalKeyboardKey.digit2: 2, LogicalKeyboardKey.numpad2: 2,
  LogicalKeyboardKey.digit3: 3, LogicalKeyboardKey.numpad3: 3,
  LogicalKeyboardKey.digit4: 4, LogicalKeyboardKey.numpad4: 4,
  LogicalKeyboardKey.digit5: 5, LogicalKeyboardKey.numpad5: 5,
  LogicalKeyboardKey.digit6: 6, LogicalKeyboardKey.numpad6: 6,
  LogicalKeyboardKey.digit7: 7, LogicalKeyboardKey.numpad7: 7,
  LogicalKeyboardKey.digit8: 8, LogicalKeyboardKey.numpad8: 8,
  LogicalKeyboardKey.digit9: 9, LogicalKeyboardKey.numpad9: 9,
};

int? digitOf(LogicalKeyboardKey key) => _digits[key];

final Map<LogicalKeyboardKey, PlayerKeyBinding> _common = {
  LogicalKeyboardKey.contextMenu: const PlayerKeyBinding(PlayerAction.showOptions),
  LogicalKeyboardKey.keyM: const PlayerKeyBinding(PlayerAction.showOptions),
  LogicalKeyboardKey.space: const PlayerKeyBinding(PlayerAction.playPause),
  LogicalKeyboardKey.mediaPlayPause: const PlayerKeyBinding(PlayerAction.playPause),
  LogicalKeyboardKey.mediaPlay: const PlayerKeyBinding(PlayerAction.play),
  LogicalKeyboardKey.mediaPause: const PlayerKeyBinding(PlayerAction.pause),
  LogicalKeyboardKey.mediaStop: const PlayerKeyBinding(PlayerAction.exit),
  LogicalKeyboardKey.mediaAudioTrack: const PlayerKeyBinding(PlayerAction.audioPicker),
  LogicalKeyboardKey.keyA: const PlayerKeyBinding(PlayerAction.audioPicker),
  LogicalKeyboardKey.closedCaptionToggle: const PlayerKeyBinding(
      PlayerAction.toggleSubtitles,
      hold: PlayerAction.subtitlePicker),
  LogicalKeyboardKey.colorF0Red: const PlayerKeyBinding(PlayerAction.audioPicker),
  LogicalKeyboardKey.colorF1Green: const PlayerKeyBinding(PlayerAction.subtitlePicker),
  LogicalKeyboardKey.colorF2Yellow: const PlayerKeyBinding(PlayerAction.toggleFavorite),
  LogicalKeyboardKey.colorF3Blue: const PlayerKeyBinding(PlayerAction.streamInfo),
  LogicalKeyboardKey.keyI: const PlayerKeyBinding(PlayerAction.streamInfo),
  // La «estrella» de muchos mandos (KEYCODE_BOOKMARK, 174).
  LogicalKeyboardKey.browserFavorites: const PlayerKeyBinding(PlayerAction.toggleFavorite),
  LogicalKeyboardKey.asterisk: const PlayerKeyBinding(PlayerAction.toggleFavorite),
};

final Map<LogicalKeyboardKey, PlayerKeyBinding> _vod = {
  LogicalKeyboardKey.select: const PlayerKeyBinding(PlayerAction.playPause,
      hold: PlayerAction.showOptions),
  LogicalKeyboardKey.arrowUp: const PlayerKeyBinding(PlayerAction.showTransport),
  LogicalKeyboardKey.arrowDown: const PlayerKeyBinding(PlayerAction.showOptions),
  LogicalKeyboardKey.arrowRight: const PlayerKeyBinding(PlayerAction.seekForward),
  LogicalKeyboardKey.arrowLeft: const PlayerKeyBinding(PlayerAction.seekBack),
  LogicalKeyboardKey.mediaFastForward: const PlayerKeyBinding(PlayerAction.seekForwardLarge),
  LogicalKeyboardKey.mediaRewind: const PlayerKeyBinding(PlayerAction.seekBackLarge),
  LogicalKeyboardKey.mediaStepForward: const PlayerKeyBinding(PlayerAction.seekForward),
  LogicalKeyboardKey.mediaStepBackward: const PlayerKeyBinding(PlayerAction.seekBack),
  LogicalKeyboardKey.channelUp: const PlayerKeyBinding(PlayerAction.nextItem),
  LogicalKeyboardKey.channelDown: const PlayerKeyBinding(PlayerAction.previousItem),
  LogicalKeyboardKey.mediaTrackNext: const PlayerKeyBinding(PlayerAction.nextItem),
  LogicalKeyboardKey.mediaTrackPrevious: const PlayerKeyBinding(PlayerAction.previousItem),
  LogicalKeyboardKey.guide: const PlayerKeyBinding(PlayerAction.audioPicker),
  LogicalKeyboardKey.tv: const PlayerKeyBinding(PlayerAction.goToLive),
  LogicalKeyboardKey.info: const PlayerKeyBinding(PlayerAction.showTransport,
      hold: PlayerAction.streamInfo),
};

final Map<LogicalKeyboardKey, PlayerKeyBinding> _live = {
  LogicalKeyboardKey.select: const PlayerKeyBinding(PlayerAction.showOptions,
      hold: PlayerAction.toggleFavorite),
  LogicalKeyboardKey.arrowUp: const PlayerKeyBinding(PlayerAction.channelUp),
  LogicalKeyboardKey.arrowDown: const PlayerKeyBinding(PlayerAction.channelDown),
  LogicalKeyboardKey.channelUp: const PlayerKeyBinding(PlayerAction.channelUp),
  LogicalKeyboardKey.channelDown: const PlayerKeyBinding(PlayerAction.channelDown),
  LogicalKeyboardKey.pageUp: const PlayerKeyBinding(PlayerAction.channelUp),
  LogicalKeyboardKey.pageDown: const PlayerKeyBinding(PlayerAction.channelDown),
  LogicalKeyboardKey.mediaTrackNext: const PlayerKeyBinding(PlayerAction.channelUp),
  LogicalKeyboardKey.mediaTrackPrevious: const PlayerKeyBinding(PlayerAction.channelDown),
  LogicalKeyboardKey.arrowLeft: const PlayerKeyBinding(PlayerAction.channelList),
  LogicalKeyboardKey.guide: const PlayerKeyBinding(PlayerAction.channelList),
  LogicalKeyboardKey.arrowRight: const PlayerKeyBinding(PlayerAction.lastChannel),
  LogicalKeyboardKey.tv: const PlayerKeyBinding(PlayerAction.lastChannel),
  LogicalKeyboardKey.mediaLast: const PlayerKeyBinding(PlayerAction.lastChannel),
  LogicalKeyboardKey.info: const PlayerKeyBinding(PlayerAction.showOptions,
      hold: PlayerAction.streamInfo),
};

/// Teclas con acción en ese contexto (la prueba de la tabla exige una fila por
/// cada una).
Set<LogicalKeyboardKey> boundKeys(PlayerKeyContext context) => {
      ..._common.keys,
      ...(context == PlayerKeyContext.live ? _live : _vod).keys,
    };

/// Tabla por defecto (PLAN §4.3, leída con el mando del dueño).
PlayerKeyBinding? defaultPlayerKeyResolver(
    PlayerKeyContext context, LogicalKeyboardKey key) {
  final k = isOkKey(key) ? LogicalKeyboardKey.select : key;
  final own = context == PlayerKeyContext.live ? _live : _vod;
  return own[k] ?? _common[k];
}
