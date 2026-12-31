// CastPlaybackPort sobre el reproductor real de la app: abre la ruta del
// PlayerWidget y habla con él por los eventos que ya publica (EventBus) y, si se
// registró, por CastPlayerBridge.
import 'package:rensi_iptv/design/design.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;

import '../../models/content_type.dart';
import '../../models/m3u_item.dart';
import '../../models/playlist_content_model.dart';
import '../../models/playlist_model.dart';
import '../../models/series.dart';
import '../../repositories/user_preferences.dart';
import '../../services/app_lock.dart';
import '../../services/app_state.dart';
import '../../services/cast/cast_history_link.dart';
import '../../services/cast/cast_playback_port.dart';
import '../../services/cast/cast_player_bridge.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../services/cast/cast_receiver_background.dart';
import '../../services/cast/cast_receiver_server.dart';
import '../../services/event_bus.dart';
import '../../services/player_state.dart';
import '../player_widget.dart';

/// Lo que la ruta del reproductor necesita para montarse.
class CastPlayerRequest {
  final int seq;
  final CastLoadRequest load;
  final List<ContentItem> queue;
  final int index;
  final int? startMs;
  const CastPlayerRequest(
      this.seq, this.load, this.queue, this.index, this.startMs);
}

typedef CastPlayerBuilder = Widget Function(
    BuildContext context, CastPlayerRequest request);

class PlayerWidgetCastPort implements CastPlaybackPort {
  PlayerWidgetCastPort({
    required this.navigator,
    this.resolveSource,
    this.playerBuilder = defaultCastPlayer,
    this.isLocalPlayer = _isPlayerWidget,
    this.background = const CastReceiverBackground(),
  }) {
    final bus = EventBus();
    _subs.addAll([
      bus.on<Map<String, dynamic>>('cast_player_position').listen((e) {
        if (!isOpen) return;
        _add(CastPortPosition(wireInt(e['pos']), wireInt(e['dur']),
            bufferedMs: CastPlayerBridge
                    .current.value?.player.state.buffer.inMilliseconds ??
                0));
      }),
      bus.on<bool>('cast_player_playing').listen((playing) {
        if (!isOpen) return;
        _playing = playing;
        _add(CastPortPlaying(playing));
      }),
      bus.on<double>('cast_player_volume').listen(
          (v) => isOpen ? _add(CastPortVolume(v)) : null),
      bus.on<double>('playback_speed_changed').listen(
          (x) => isOpen ? _add(CastPortRate(x)) : null),
      bus.on<Object?>('cast_player_completed').listen(
          (_) => isOpen ? _add(const CastPortCompleted()) : null),
      bus.on<Object?>('player_tracks').listen(
          (_) => isOpen ? _add(const CastPortTracksChanged()) : null),
      bus.on<Object?>('player_track_changed').listen(
          (_) => isOpen ? _add(const CastPortTracksChanged()) : null),
      bus.on<int>('player_content_item_index').listen(_onIndex),
    ]);
    CastPlayerBridge.current.addListener(_onBridge);
  }

  final NavigatorState? Function() navigator;
  final CastReceiverBackground background;

  /// La lista real de la TV para un LOAD, o null si no tiene esa fuente.
  final Playlist? Function(CastLoadRequest load)? resolveSource;
  final CastPlayerBuilder playerBuilder;

  /// Reconoce el reproductor de la propia TV en el árbol de widgets.
  final bool Function(Widget widget) isLocalPlayer;
  static bool _isPlayerWidget(Widget w) => w is PlayerWidget;

  final _events = StreamController<CastPortEvent>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];
  final List<StreamSubscription<Object?>> _bridgeSubs = [];

  ValueNotifier<CastPlayerRequest?>? _request;
  Route<void>? _route;
  int _seq = 0;
  bool _playing = false;
  List<String> _ids = const [];

  /// Tras abrir, el motor puede anunciar un índice de paso antes del bueno.
  String? _opening;

  /// Lista activa antes de reproducir; se repone cuando el reproductor ya se ha
  /// destruido, porque su último guardado de historial usa la lista activa.
  ({Playlist? playlist})? _saved;
  ({String audio, String sub})? _savedLangs;
  ({String audio, String sub})? _appliedLangs;

  bool get isOpen => _request != null;

  void _add(CastPortEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _onIndex(int index) {
    if (!isOpen || index < 0 || index >= _ids.length) return;
    final id = _ids[index];
    if (_opening != null) {
      if (id != _opening) return;
      _opening = null;
    }
    _add(CastPortItemChanged(id));
  }

  void _onBridge() {
    for (final s in _bridgeSubs) {
      unawaited(s.cancel());
    }
    _bridgeSubs.clear();
    final player = CastPlayerBridge.current.value?.player;
    if (player == null) return;
    _bridgeSubs.addAll([
      player.stream.buffering.listen(
          (b) => isOpen ? _add(CastPortBuffering(b)) : null),
      player.stream.error.listen((e) {
        // Un aviso del motor con el vídeo en marcha no es un fallo.
        if (isOpen && !player.state.playing) {
          _add(CastPortError(CastErrorCode.classify(e)));
        }
      }),
    ]);
  }

  @override
  Set<String> get caps {
    final bridge = CastPlayerBridge.current.value;
    return {
      CastCap.queue,
      CastCap.queueEdit,
      CastCap.tracks,
      CastCap.rate,
      CastCap.subExt,
      CastCap.remote,
      CastCap.config,
      if (bridge != null) ...{CastCap.subDelay, CastCap.audioDelay},
    };
  }

  @override
  Stream<CastPortEvent> get events => _events.stream;

  @override
  bool get reportsBuffering => CastPlayerBridge.current.value != null;

  @override
  List<CastTrackInfo> get audioTracks => [
        for (final t in PlayerState.audios)
          if (t.id != 'auto' && t.id != 'no')
            CastTrackInfo(
              id: t.id,
              label: t.title ?? '',
              lang: t.language ?? '',
              codec: t.codec ?? '',
              channels: t.audiochannels ?? t.channelscount ?? 0,
              selected: t.id == PlayerState.selectedAudio.id ||
                  PlayerState.selectedAudio.id == 'auto' &&
                      PlayerState.audios
                              .where((a) => a.id != 'auto' && a.id != 'no')
                              .length ==
                          1,
            ),
      ];

  static final _forced = RegExp('forced|forzad|forc[ée]', caseSensitive: false);

  @override
  List<CastTrackInfo> get subtitleTracks {
    final selected = PlayerState.selectedSubtitle;
    return [
      for (final t in PlayerState.subtitles)
        if (t.id != 'auto' && t.id != 'no')
          CastTrackInfo(
            id: t.id,
            label: t.title ?? '',
            lang: t.language ?? '',
            codec: t.codec ?? '',
            forced: _forced.hasMatch(t.title ?? ''),
            selected: t.id == selected.id,
          ),
    ];
  }

  @override
  Future<void> open(CastLoadRequest load, List<CastQueueItem> queue, int index,
      {int? startMs}) async {
    // Un «detener» (o un envío posterior) durante cualquiera de estas esperas
    // cambia [_seq] y esta apertura se abandona.
    final seq = ++_seq;
    if (!await background.bringToFront()) {
      if (seq == _seq) _add(const CastPortError(CastErrorCode.tvClosed));
      return;
    }
    // Con la app cerrada con PIN sonaría detrás del bloqueo: espera a que se dé.
    if (!await AppLock.opened()) {
      if (seq == _seq) _add(const CastPortClosed());
      return;
    }
    if (seq != _seq) return;
    if (!isOpen) await _closeLocalPlayer();
    if (seq != _seq) return;
    await _applyLanguages(load);
    if (seq != _seq) {
      if (!isOpen) unawaited(_restoreLanguages());
      return;
    }
    final nav = navigator();
    if (nav == null || !nav.mounted) {
      _add(const CastPortClosed());
      return;
    }
    _saved ??= (playlist: AppState.currentPlaylist);
    _ids = [for (final it in queue) it.id];
    _opening = queue[index].id;

    CastPlayerRequest prepare() {
      final list = AppState.currentPlaylist = playlistFor(load);
      return CastPlayerRequest(
          seq, load, _itemsFor(load, queue, list.id), index, startMs);
    }

    // Con el reproductor ya montado se cambia su contenido en el mismo sitio:
    // apilar rutas dejaba reproductores viejos detrás al pulsar ATRÁS. Primero se
    // desmonta el anterior, que aún guarda su progreso en su propia lista.
    final current = _request;
    if (current != null) {
      current.value = null;
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (seq == _seq && identical(current, _request)) {
        current.value = prepare();
      }
      return;
    }
    final notifier =
        _request = ValueNotifier<CastPlayerRequest?>(prepare());
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/cast'),
      builder: (_) => _CastRoute(
        request: notifier,
        builder: playerBuilder,
        onDisposed: () => _onPlayerGone(notifier),
      ),
    );
    _route = route;
    unawaited(nav.push(route).whenComplete(() => _onRouteClosed(notifier)));
  }

  /// Cierra lo que la TV estuviera reproduciendo por su cuenta. Encima seguiría
  /// sonando, gastaría la conexión del proveedor y obedecería las mismas órdenes.
  /// Al destruirse guarda su posición; al acabar el envío la TV queda en la
  /// pantalla desde la que se abrió.
  Future<void> _closeLocalPlayer() async {
    final root = navigator();
    if (root == null || !root.mounted) return;
    Element? player;
    void find(Element e) {
      if (player != null) return;
      if (isLocalPlayer(e.widget)) {
        player = e;
      } else {
        e.visitChildren(find);
      }
    }

    root.context.visitChildElements(find);
    final found = player;
    if (found == null) return;
    final route = ModalRoute.of(found);
    final nav = route?.navigator;
    if (route == null || nav == null || route.isFirst) return;
    // Sin animación: mientras durara, el reproductor seguiría vivo.
    nav.popUntil((r) => identical(r, route) || r.isFirst);
    if (route.isActive) nav.removeRoute(route);
    // Los paneles que tuviera encima sí se animan, y hasta entonces no se va.
    final limit = Stopwatch()..start();
    while (found.mounted && limit.elapsed < const Duration(seconds: 1)) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _onRouteClosed(ValueNotifier<CastPlayerRequest?> notifier) {
    if (!identical(_request, notifier)) return;
    _request = null;
    _route = null;
    _ids = const [];
    unawaited(_restoreLanguages());
    _add(const CastPortClosed());
  }

  void _onPlayerGone(ValueNotifier<CastPlayerRequest?> notifier) {
    // La ruta también puede desaparecer sin `pop` (se reemplazó la raíz).
    _onRouteClosed(notifier);
    notifier.dispose();
    if (isOpen) return; // ya hay otro envío usando la lista prestada
    final saved = _saved;
    _saved = null;
    if (saved != null) AppState.currentPlaylist = saved.playlist;
    EventBus().emit('tv_history_changed', null);
  }

  /// Lista activa mientras se reproduce [load]. Con la fuente real, el
  /// reproductor guarda el progreso en ella como si se hubiera abierto aquí.
  Playlist playlistFor(CastLoadRequest load) =>
      resolveSource?.call(load) ??
      Playlist(
        id: castHistoryPlaylistId(load.deviceId),
        name: 'Cast',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026, 1, 1),
      );

  List<ContentItem> _itemsFor(
      CastLoadRequest load, List<CastQueueItem> queue, String playlistId) {
    final type = switch (load.contentType) {
      'vod' || 'file' => ContentType.vod,
      'series' => ContentType.series,
      _ => ContentType.liveStream,
    };
    return [
      for (final it in queue)
        ContentItem(
          // La clave con la que el teléfono guarda este título: así el progreso
          // cae en la misma fila que si se hubiera visto desde la TV.
          it.historyKey,
          it.title.isEmpty ? 'Cast' : it.title,
          it.image.isNotEmpty ? it.image : (load.meta?.posterUrl ?? ''),
          type,
          containerExtension: it.ext.isNotEmpty ? it.ext : null,
          season: it.season,
          seriesId: load.seriesId.isNotEmpty ? load.seriesId : null,
          // Con el seriesId la fila de historial conserva el vínculo a la serie
          // (agrupar, y seguir sola en modo autónomo).
          seriesStream: load.seriesId.isNotEmpty
              ? SeriesStream(
                  playlistId: playlistId,
                  seriesId: load.seriesId,
                  name: it.seriesTitle.isNotEmpty ? it.seriesTitle : it.title,
                )
              : null,
          // La URL EXACTA del móvil, sea cual sea el tipo de la lista activa.
          overrideUrl: load.urlFor(it),
          m3uItem: M3uItem(
            id: it.historyKey,
            playlistId: playlistId,
            url: load.urlFor(it),
            contentType: type,
            name: it.title,
          ),
        ),
    ];
  }

  // ── Idiomas ───────────────────────────────────────────────────────────────
  // El reproductor elige pistas por la preferencia guardada, así que para que
  // acierte desde el primer fotograma se le presta la del móvil y al terminar se
  // devuelve la de la TV, salvo que alguien la cambiara durante la sesión.

  Future<void> _applyLanguages(CastLoadRequest load) async {
    if (load.audioLang.isEmpty && load.subtitleLang.isEmpty) return;
    if (_savedLangs != null) return; // ya prestadas en esta sesión
    try {
      final now = (
        audio: await UserPreferences.getAudioTrack(),
        sub: await UserPreferences.getSubtitleTrack(),
      );
      final want = (
        audio: load.audioLang.isNotEmpty ? load.audioLang : now.audio,
        sub: load.subtitleLang.isNotEmpty ? load.subtitleLang : now.sub,
      );
      _savedLangs = now;
      _appliedLangs = want;
      await UserPreferences.setAudioTrack(want.audio);
      await UserPreferences.setSubtitleTrack(want.sub);
    } catch (_) {/* sin preferencias: la TV usa las suyas */}
  }

  Future<void> _restoreLanguages() async {
    final saved = _savedLangs, applied = _appliedLangs;
    _savedLangs = _appliedLangs = null;
    if (saved == null || applied == null) return;
    try {
      if (await UserPreferences.getAudioTrack() == applied.audio) {
        await UserPreferences.setAudioTrack(saved.audio);
      }
      if (await UserPreferences.getSubtitleTrack() == applied.sub) {
        await UserPreferences.setSubtitleTrack(saved.sub);
      }
    } catch (_) {/* mejor esfuerzo */}
  }

  // ── Órdenes ───────────────────────────────────────────────────────────────

  @override
  void jump(int index) => _ifUnlocked(
      () => EventBus().emit('player_content_item_index_changed', index));

  /// Bajo el PIN de la app el teléfono no puede devolver el sonido.
  Future<void> _ifUnlocked(void Function() order) async {
    if (!await AppLock.blocksPlayback()) order();
  }

  @override
  bool replaceQueue(CastLoadRequest load, List<CastQueueItem> queue, int index) {
    final replace = CastPlayerBridge.current.value?.replaceQueue;
    if (replace == null || !isOpen) return false;
    final list = AppState.currentPlaylist;
    if (list == null || !replace(_itemsFor(load, queue, list.id), index)) {
      return false;
    }
    _ids = [for (final it in queue) it.id];
    return true;
  }

  @override
  void togglePlay() {
    void toggle() =>
        _ifUnlocked(() => EventBus().emit('cast_play_pause', true));
    if (_playing || background.inFront) return toggle();
    // Reanudar con otra app delante sonaría sin verse: antes, Rensi delante.
    unawaited(background.bringToFront().then((ok) {
      if (ok && isOpen) toggle();
    }));
  }

  /// Otra app pasó delante: sin imagen no sigue sonando.
  void pauseHidden() {
    if (isOpen && _playing) togglePlay();
  }

  @override
  void seek(int ms) => EventBus().emit('cast_seek', ms);

  @override
  void setVolume(double v) => EventBus().emit('cast_set_volume', v);

  @override
  void selectAudio(String id) => EventBus().emit(
      'audio_track_changed',
      PlayerState.audios
          .firstWhere((t) => t.id == id, orElse: AudioTrack.auto));

  @override
  void selectSubtitle(String id) => EventBus().emit(
      'subtitle_track_changed',
      id.isEmpty
          ? SubtitleTrack.no()
          : PlayerState.subtitles
              .firstWhere((t) => t.id == id, orElse: SubtitleTrack.no));

  @override
  void setRate(double x) => EventBus().emit('playback_speed_changed', x);

  @override
  void setSubtitleDelay(int ms) => unawaited(CastPlayerBridge.current.value
      ?.applyProperty('sub-delay', '${ms / 1000}'));

  @override
  void setAudioDelay(int ms) => unawaited(CastPlayerBridge.current.value
      ?.applyProperty('audio-delay', '${ms / 1000}'));

  @override
  void loadSubtitle(String url, String title) =>
      EventBus().emit('load_external_subtitle_uri', url);

  @override
  void close() {
    _seq++; // también anula una apertura a medias
    final route = _route;
    final nav = route?.navigator;
    if (route == null || nav == null) return;
    // `pop` imperativo: `maybePop` pasaba por la confirmación de doble ATRÁS del
    // reproductor y la orden solo armaba el aviso.
    nav.popUntil((r) => identical(r, route) || r.isFirst);
    if (route.isCurrent) nav.pop();
    // El bloqueo vigilaba esta pantalla: que vigile la que queda.
    if (AppLock.locked.value) unawaited(AppLock.check());
  }

  void dispose() {
    for (final s in [..._subs, ..._bridgeSubs]) {
      unawaited(s.cancel());
    }
    CastPlayerBridge.current.removeListener(_onBridge);
    _events.close();
  }
}

Widget defaultCastPlayer(BuildContext context, CastPlayerRequest r) => PlayerWidget(
      contentItem: r.queue[r.index],
      queue: r.queue,
      // Es la TV receptora: el reproductor lo sabe sin esperar a la detección.
      castReceiver: true,
      // Ficha TMDb que envió el móvil: el panel de pausa la pinta sin que la TV
      // necesite clave.
      castMeta: r.load.meta,
      startPositionMs: r.startMs,
      standaloneProviderId: r.load.standalone && r.load.providerId.isNotEmpty
          ? r.load.providerId
          : null,
    );

class _CastRoute extends StatefulWidget {
  const _CastRoute(
      {required this.request, required this.builder, required this.onDisposed});
  final ValueNotifier<CastPlayerRequest?> request;
  final CastPlayerBuilder builder;

  /// Se llama con el reproductor ya destruido: los hijos se desmontan antes.
  final VoidCallback onDisposed;

  @override
  State<_CastRoute> createState() => _CastRouteState();
}

class _CastRouteState extends State<_CastRoute> {
  @override
  void dispose() {
    super.dispose();
    // Fuera de la fase de destrucción, donde no se puede avisar a otros widgets.
    scheduleMicrotask(widget.onDisposed);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: RensiColors.dark(amoled: true).bg,
        body: ValueListenableBuilder<CastPlayerRequest?>(
          valueListenable: widget.request,
          builder: (context, request, _) => request == null
              ? const SizedBox.expand()
              : KeyedSubtree(
                  // Una key por envío: el reproductor se reinicia entero.
                  key: ValueKey('cast-${request.seq}'),
                  child: widget.builder(context, request),
                ),
        ),
      );
}
