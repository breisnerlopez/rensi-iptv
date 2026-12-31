import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/epg/epg_actions.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/live/live_archive.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_handover.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/live/live_guide.dart';
import 'package:rensi_iptv/widgets/loading_widget.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

/// Un canal en directo a pantalla completa.
///
/// Pone la cola de zapping ([LiveZapQueue]: el grupo desde el que se abrió) y
/// apunta en «Recientes» lo que se ve de verdad. Ni una cosa ni la otra piden
/// nada al proveedor: salen de la base de datos.
class LiveStreamScreen extends StatefulWidget {
  final ContentItem content;

  const LiveStreamScreen({super.key, required this.content, this.player});

  /// Sustituye al reproductor en los tests.
  @visibleForTesting
  final Widget Function(ContentItem content, List<ContentItem> queue)? player;

  /// Lo que se espera tras cambiar de canal para ampliar la cola: lo primero es
  /// que salga la imagen.
  static const Duration followDelay = Duration(seconds: 1);

  @override
  State<LiveStreamScreen> createState() => _LiveStreamScreenState();
}

class _LiveStreamScreenState extends State<LiveStreamScreen> {
  LiveZapQueue? _zap;
  List<ContentItem>? _queue;
  StreamSubscription<ContentItem>? _sub;
  Timer? _dwell, _follow;
  late ContentItem _playing = widget.content;
  final _defaultNumber = PlayerLinks.channelNumber;

  @override
  void initState() {
    super.initState();
    _hideSystemUI();
    // El reproductor avisa de cada canal que pone, el primero incluido.
    _sub = EventBus().on<ContentItem>('player_content_item').listen(_onChannel);
    _load();
  }

  Future<void> _load() async {
    LiveZapQueue? zap;
    try {
      zap = await LiveZapQueue.open(widget.content);
    } catch (_) {
      // Sin cola no hay zapping, pero el canal elegido se ve igual.
    }
    if (!mounted) return;
    LiveZapQueue.current = _zap = zap;
    if (zap != null) {
      PlayerLinks.channelNumber = zap.numberOf;
      PlayerLinks.loadNumber = _loadNumber;
      PlayerLinks.zapWraps = () => zap!.isWhole;
    }
    setState(() => _queue = zap?.items ?? [widget.content]);
    _onChannel(widget.content);
  }

  static String? _playlistIdOf(ContentItem item) =>
      item.liveStream?.playlistId ?? item.m3uItem?.playlistId;

  void _onChannel(ContentItem item) {
    if (!mounted) return;
    // Dos listas pueden usar el mismo id para canales distintos.
    final same = _dwell != null &&
        item.id == _playing.id &&
        _playlistIdOf(item) == _playlistIdOf(_playing);
    _playing = item;
    if (same) return;
    PlayerLinks.startOver =
        LiveArchive.daysOf(item) > 0 && _zap != null ? _startOver : null;
    // Con todas las fuentes juntas, el canal siguiente puede ser de otra lista:
    // el historial y la guía van con la suya. Al cerrar la repone quien abrió.
    final own = _zap?.playlistOf(item);
    if (own != null && own.id != AppState.currentPlaylist?.id) {
      GlobalSearchService().repointTo(own);
    }
    _dwell?.cancel();
    _dwell = Timer(LiveRecents.dwell, () {
      if (PlayerState.incognito.value) return;
      final playlistId = _playlistIdOf(item) ?? AppState.currentPlaylist?.id;
      if (playlistId != null) unawaited(LiveRecents.add(playlistId, item));
    });
    _follow?.cancel();
    _follow = Timer(LiveStreamScreen.followDelay, _followChannel);
  }

  Future<bool> _loadNumber(int number) async {
    final zap = _zap;
    if (zap == null || await zap.reach(number) == null || !mounted) return false;
    if (!identical(PlayerState.queue, zap.items)) {
      PlayerState.queue = zap.items;
      EventBus().emit('player_content_item', _playing);
    }
    return true;
  }

  bool _leaving = false;

  /// Cierra este reproductor y abre el programa en emisión desde su comienzo.
  Future<void> _startOver() async {
    final item = _playing, zap = _zap;
    if (zap == null || _leaving) return;
    final playlist = zap.playlistOf(item);
    final now = (await LiveGuide(
                playlistId: playlist.id,
                service: EpgPanel.of(playlist)?.service)
            .upcoming(item))
        .where((e) => e.isLiveAt(DateTime.now()))
        .firstOrNull;
    if (!mounted || _leaving) return;
    if (now == null) {
      RensiToast.show(context, context.loc.epg_catchup_unavailable,
          isError: true);
      return;
    }
    _leaving = true;
    final navigator = Navigator.of(context);
    // Primero se cierra este del todo: nunca dos conexiones a la vez.
    final opened = await replacePlayer(navigator, () async {
      final below = navigator.overlay?.context;
      if (below == null) return;
      await epgPlayArchive(below,
          streamId: LiveFavorites.idOf(item),
          programme: EpgProgramme.fromEntry(now),
          categoryId: item.liveStream?.categoryId ?? item.m3uItem?.categoryId,
          playlist: playlist,
          channelKey: LiveRules.keyOf(item));
    });
    final below = navigator.mounted ? navigator.overlay?.context : null;
    if (!opened && below != null && below.mounted) {
      RensiToast.show(below, below.loc.epg_catchup_unavailable, isError: true);
    }
  }

  Future<void> _followChannel() async {
    final zap = _zap, item = _playing;
    if (zap == null) return;
    try {
      final next = await zap.follow(item);
      // El reproductor lee de aquí la cola en cada cambio de canal.
      if (next != null && mounted && LiveZapQueue.current == zap) {
        PlayerState.queue = next;
        // El mismo canal tiene otro puesto: sus controles deben enterarse antes
        // de la próxima tecla.
        EventBus().emit('player_content_item', item);
      }
    } catch (_) {
      // Queda la ventana que había.
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _dwell?.cancel();
    _follow?.cancel();
    if (LiveZapQueue.current == _zap) {
      LiveZapQueue.current = null;
      PlayerLinks.channelNumber = _defaultNumber;
      PlayerLinks.loadNumber = null;
      PlayerLinks.zapWraps = null;
      PlayerLinks.startOver = null;
    }
    _showSystemUI();
    super.dispose();
  }

  void _hideSystemUI() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.immersiveSticky,
      overlays: [],
    );
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );
  }

  void _showSystemUI() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
  }

  @override
  Widget build(BuildContext context) {
    final queue = _queue;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: queue == null
            ? buildFullScreenLoadingWidget(context)
            : SizedBox.expand(
                child: widget.player?.call(widget.content, queue) ??
                    PlayerWidget(contentItem: widget.content, queue: queue),
              ),
      ),
    );
  }
}
