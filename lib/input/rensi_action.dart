/// Dónde está el usuario cuando pulsa una tecla. Los contextos son los del plan
/// (§4.3): el mismo botón puede hacer cosas distintas en cada uno.
enum RemoteContext {
  /// Herencia: lo que vale en los demás cuando no redefinen una tecla.
  global,

  /// Raíl, filas, rejillas, listas, Ajustes y fichas.
  navigation,

  /// Reproductor de películas y series.
  vodPlayer,

  /// Reproductor de TV en directo.
  livePlayer,

  /// Guía de programación.
  guide,

  /// Escritura. Tiene tabla por defecto pero no se reasigna.
  text;

  bool get remappable => this != text;
  bool get isPlayer => this == vodPlayer || this == livePlayer;

  static RemoteContext? byName(String name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }

  static List<RemoteContext> get remappableValues =>
      [for (final c in values) if (c.remappable) c];
}

/// Forma de pulsar. La doble no existe en el plan: sumaría una espera a cada
/// pulsación simple de todas las teclas.
enum KeyPress { short, long }

/// Agrupación del selector de acciones.
enum ActionGroup { basic, goTo, browse, playback, tracks, live, guide, system }

const _all = {
  RemoteContext.global,
  RemoteContext.navigation,
  RemoteContext.vodPlayer,
  RemoteContext.livePlayer,
  RemoteContext.guide,
};
const _browse = {RemoteContext.navigation, RemoteContext.guide};
const _nav = {RemoteContext.navigation};
const _players = {RemoteContext.vodPlayer, RemoteContext.livePlayer};
const _vod = {RemoteContext.vodPlayer};
const _live = {RemoteContext.livePlayer};
const _guide = {RemoteContext.guide};
const _liveGuide = {RemoteContext.livePlayer, RemoteContext.guide};

/// Lista cerrada de lo que un botón del mando puede hacer.
///
/// [name] es lo que se guarda en la copia de seguridad: no se renombra.
enum RensiAction {
  /// «Ignorar»: la tecla se consume y no hace nada.
  none(ActionGroup.basic, _all),

  // Fijas: existen como valor de fábrica; no se ofrecen en el selector.
  moveUp(ActionGroup.basic, _all, assignable: false, repeatable: true),
  moveDown(ActionGroup.basic, _all, assignable: false, repeatable: true),
  moveLeft(ActionGroup.basic, _all, assignable: false, repeatable: true),
  moveRight(ActionGroup.basic, _all, assignable: false, repeatable: true),
  numberEntry(ActionGroup.basic, _all, assignable: false),

  /// La atiende el sistema (Inicio, volumen…).
  system(ActionGroup.system, _all, assignable: false),

  activate(ActionGroup.basic, _all),
  back(ActionGroup.basic, _all),

  goHome(ActionGroup.goTo, _all),
  goMovies(ActionGroup.goTo, _all),
  goSeries(ActionGroup.goTo, _all),
  goLive(ActionGroup.goTo, _all),
  goGuide(ActionGroup.goTo, _all),
  goMyList(ActionGroup.goTo, _all),
  goSettings(ActionGroup.goTo, _all),
  goSearch(ActionGroup.goTo, _all),
  voiceSearch(ActionGroup.goTo, _all),
  goAssistant(ActionGroup.goTo, _all),
  resumeLast(ActionGroup.goTo, _all),
  lastLiveChannel(ActionGroup.goTo, _all),

  contextMenu(ActionGroup.browse, _browse),
  playFocused(ActionGroup.browse, _browse),
  toggleMyList(ActionGroup.browse, _all),
  // No en el reproductor: su guardado de posición la desharía al momento.
  markWatched(ActionGroup.browse, _nav),
  pageUp(ActionGroup.browse, _browse, repeatable: true),
  pageDown(ActionGroup.browse, _browse, repeatable: true),
  listStart(ActionGroup.browse, _nav),
  listEnd(ActionGroup.browse, _nav),
  jumpToLetter(ActionGroup.browse, _nav),
  sortFilter(ActionGroup.browse, _nav),
  toggleView(ActionGroup.browse, _nav),

  togglePlay(ActionGroup.playback, _players),
  play(ActionGroup.playback, _players),
  pause(ActionGroup.playback, _players),
  stop(ActionGroup.playback, _players),
  showTransport(ActionGroup.playback, _players),
  showOptions(ActionGroup.playback, _players),
  seekBack(ActionGroup.playback, _players, repeatable: true),
  seekForward(ActionGroup.playback, _players, repeatable: true),
  restart(ActionGroup.playback, _vod),
  nextEpisode(ActionGroup.playback, _vod),
  previousEpisode(ActionGroup.playback, _vod),
  episodeList(ActionGroup.playback, _vod),
  cycleSpeed(ActionGroup.playback, _vod),
  screenMode(ActionGroup.playback, _players),
  streamInfo(ActionGroup.playback, _players),
  statistics(ActionGroup.playback, _players),
  externalPlayer(ActionGroup.playback, _players),
  videoLooksWrong(ActionGroup.playback, _players),
  closePlayer(ActionGroup.playback, _players),

  audioPicker(ActionGroup.tracks, _players),
  subtitlePicker(ActionGroup.tracks, _players),
  nextAudioTrack(ActionGroup.tracks, _players),
  toggleSubtitles(ActionGroup.tracks, _players),
  audioDelay(ActionGroup.tracks, _players),

  channelUp(ActionGroup.live, _live, repeatable: true),
  channelDown(ActionGroup.live, _live, repeatable: true),
  channelList(ActionGroup.live, _live),
  lastChannel(ActionGroup.live, _live),
  showBanner(ActionGroup.live, _live),
  goToLiveEdge(ActionGroup.live, _live),
  enterChannelNumber(ActionGroup.live, _live),
  guideOverlay(ActionGroup.live, _live),
  channelGroups(ActionGroup.live, _liveGuide),

  guideNow(ActionGroup.guide, _guide),
  guideNextDay(ActionGroup.guide, _guide),
  guidePreviousDay(ActionGroup.guide, _guide),

  switchPlaylist(ActionGroup.system, _all),
  sleepTimer(ActionGroup.system, _all),
  exitApp(ActionGroup.system, _all);

  const RensiAction(
    this.group,
    this.contexts, {
    this.assignable = true,
    this.repeatable = false,
  });

  final ActionGroup group;

  /// Contextos en los que la acción tiene sentido.
  final Set<RemoteContext> contexts;

  /// Se ofrece en el selector.
  final bool assignable;

  /// Mantener la tecla repite la acción (si no hay acción larga).
  final bool repeatable;

  bool validIn(RemoteContext context) => contexts.contains(context);

  static RensiAction? byName(Object? name) {
    for (final a in values) {
      if (a.name == name) return a;
    }
    return null;
  }
}
