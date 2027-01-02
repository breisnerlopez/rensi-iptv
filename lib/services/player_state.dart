import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// --- FIX: ADD REQUIRED IMPORT ---
import '../models/playlist_content_model.dart';
// ---------------------------------

abstract class PlayerState {
  static List<VideoTrack> videos = [];
  static VideoTrack selectedVideo = VideoTrack.auto();

  /// How the video fills its box: contain (fit, letterboxed — default), cover
  /// (fill the screen, crop), or fill (stretch). Reactive so the player rebuilds
  /// when the user changes it from the "screen fit" control. Persisted separately
  /// in UserPreferences.
  static final ValueNotifier<BoxFit> videoFit =
      ValueNotifier<BoxFit>(BoxFit.contain);

  /// Maps the persisted string ⇄ BoxFit for the fit setting.
  static BoxFit videoFitFromString(String v) {
    switch (v) {
      case 'cover':
        return BoxFit.cover;
      case 'fill':
        return BoxFit.fill;
      default:
        return BoxFit.contain;
    }
  }

  static String videoFitToString(BoxFit f) {
    if (f == BoxFit.cover) return 'cover';
    if (f == BoxFit.fill) return 'fill';
    return 'contain';
  }

  static List<AudioTrack> audios = [];
  static AudioTrack selectedAudio = AudioTrack.auto();

  /// «Sin audio» en un canal en directo: la pista sigue puesta, en silencio.
  static final ValueNotifier<bool> liveAudioOff = ValueNotifier(false);

  /// La pista que debe salir marcada en los selectores.
  static String get shownAudioId =>
      liveAudioOff.value ? 'no' : selectedAudio.id;

  static List<SubtitleTrack> subtitles = [];
  static SubtitleTrack selectedSubtitle = SubtitleTrack.auto();

  // --- FIX: ADD GLOBAL CONTENT ITEM VARIABLE ---
  static ContentItem? currentContent;
  // ---------------------------------------------

  static List<ContentItem>? queue;
  static int currentIndex = 0;

  /// True while a PlayerWidget is mounted. Reliable (set in initState, cleared
  /// in dispose) — unlike [currentContent], which is never nulled. Used to skip
  /// a background catalogue refresh while the user is watching (incl. PiP).
  static bool get isPlayerActive => playerActive.value;
  static set isPlayerActive(bool active) => playerActive.value = active;

  /// [isPlayerActive], para quien necesite enterarse del cambio. Avisa DENTRO
  /// del `initState`/`dispose` del reproductor: quien escuche no puede
  /// reconstruir nada en ese mismo momento.
  static final ValueNotifier<bool> playerActive = ValueNotifier(false);

  /// El motor del reproductor montado, para quien necesita su posición o
  /// pausarlo desde fuera (el relevo a otro aparato). Null sin reproductor.
  static Player? activePlayer;

  /// Termina cuando el último reproductor cerrado ha soltado su conexión y su
  /// decodificador, no solo su pantalla.
  static Future<void> released = Future.value();

  /// Reproductores que se están cerrando y aún no han soltado el motor.
  static int closing = 0;
  static DateTime _closeStarted = DateTime(0);

  /// Empieza a cerrarse uno; [closeEnded] cuando ha soltado el motor.
  static void closeStarted() {
    closing++;
    _closeStarted = DateTime.now();
  }

  static void closeEnded() {
    if (closing > 0) closing--;
  }

  /// ¿Lo que ocupa el motor puede ser «el vídeo anterior, que se cierra»? Solo
  /// si el último cierre es reciente: uno colgado hace rato ya no es el
  /// anterior de nadie, y rotularía así cualquier lentitud posterior.
  static bool get closingPrevious =>
      closing > 0 &&
      DateTime.now().difference(_closeStarted) < closingIsRecent;
  static const closingIsRecent = Duration(minutes: 1);

  /// ¿Espera cada reproductor a que el motor quede libre antes de abrir
  /// (`_engineFree` en `PlayerWidget`)? En los tests de pantalla, con reloj
  /// simulado, el motor no llega a contestar nunca y todo esperaría para
  /// siempre: ahí solo si el test lo pide (los de libmpv de verdad).
  static bool get waitsForEngine =>
      waitForEngineInTests || !Platform.environment.containsKey('FLUTTER_TEST');
  @visibleForTesting
  static bool waitForEngineInTests = false;

  /// Se está cerrando uno para abrir otro: entre medias no hay ninguno, pero la
  /// conexión no está libre.
  static bool replacing = false;

  /// Lo que se ve ahora no debe dejar rastro. Lo pone el reproductor al pasar
  /// a incógnito y lo quita al cerrarse.
  static final ValueNotifier<bool> incognito = ValueNotifier(false);
  static bool showChannelList = false;
  static bool showVideoInfo = false;
  static bool showVideoSettings = false;

  // Fix #10b: one-shot CONSUMABLE flag. A BACK that closes a player overlay
  // (channel list / settings / info) can, on some Android back dispatch, ALSO
  // fire the route-level pop for the SAME press — which would then leak into
  // leaving the player (the overlay already flipped its flag, so PopScope no
  // longer sees it open). Whoever closes an overlay BY BACK sets this true; the
  // player's PopScope reads AND resets it to swallow exactly that one trailing
  // pop. A flag (not a timestamp) is timing-independent and single-use.
  static bool overlayClosedByBack = false;

  static String title = '';
  static bool backgroundPlay = true;
  static SubtitleViewConfiguration subtitleConfiguration =
  SubtitleViewConfiguration();
}