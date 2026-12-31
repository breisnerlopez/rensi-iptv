import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/loading_widget.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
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
    if (zap != null) PlayerLinks.channelNumber = zap.numberOf;
    setState(() => _queue = zap?.items ?? [widget.content]);
    _onChannel(widget.content);
  }

  void _onChannel(ContentItem item) {
    if (!mounted) return;
    final same = item.id == _playing.id && _dwell != null;
    _playing = item;
    if (same) return;
    // Con todas las fuentes juntas, el canal siguiente puede ser de otra lista:
    // el historial y la guía van con la suya. Al cerrar la repone quien abrió.
    final own = _zap?.playlistOf(item);
    if (own != null && own.id != AppState.currentPlaylist?.id) {
      GlobalSearchService().repointTo(own);
    }
    _dwell?.cancel();
    _dwell = Timer(LiveRecents.dwell, () {
      if (_incognito) return;
      final playlistId = item.liveStream?.playlistId ??
          item.m3uItem?.playlistId ??
          AppState.currentPlaylist?.id;
      if (playlistId != null) unawaited(LiveRecents.add(playlistId, item));
    });
    _follow?.cancel();
    _follow = Timer(LiveStreamScreen.followDelay, _followChannel);
  }

  /// El modo incógnito se elige en los controles de TV: esa sesión no deja
  /// rastro. Se mira al ir a apuntar, no antes.
  bool get _incognito {
    var on = false;
    void visit(Element e) {
      final w = e.widget;
      if (w is TvPlayerControls) {
        on = w.controller.snap.incognito;
      } else if (!on) {
        e.visitChildElements(visit);
      }
    }

    if (mounted) context.visitChildElements(visit);
    return on;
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
