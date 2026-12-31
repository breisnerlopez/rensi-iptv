import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

/// Pantalla del reproductor para una película o un episodio con su cola.
///
/// Decide el punto de arranque con el historial: a medias reanuda; visto, casi
/// terminado o apenas abierto empieza de cero (el reproductor, por su cuenta,
/// reanudaría un título terminado en los créditos). [fromStart] fuerza el cero.
class DetailPlayerPage extends StatefulWidget {
  const DetailPlayerPage({
    super.key,
    required this.item,
    required this.queue,
    this.historyKey,
    this.fromStart = false,
  });

  final ContentItem item;
  final List<ContentItem> queue;
  final String? historyKey;
  final bool fromStart;

  /// Clave `streamId` del historial de un ítem, la misma que usa el reproductor.
  static String historyKeyOf(ContentItem item) => item.m3uItem?.id ?? item.id;

  /// Un fallo de red también llega como «terminado»: por debajo de este tiempo
  /// en pantalla no se cierra solo, para que se vea el error del reproductor.
  @visibleForTesting
  static Duration minWatch = const Duration(seconds: 60);

  @override
  State<DetailPlayerPage> createState() => _DetailPlayerPageState();
}

class _DetailPlayerPageState extends State<DetailPlayerPage> {
  StreamSubscription<String>? _completed;
  final DateTime _openedAt = DateTime.now();
  bool _ready = false;
  Duration? _start;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );
    _completed = EventBus()
        .on<String>('cast_player_completed')
        .listen(_onCompleted);
    if (widget.fromStart) {
      _start = Duration.zero;
      _ready = true;
    } else {
      _resolveStart();
    }
  }

  Future<void> _resolveStart() async {
    Duration? start;
    try {
      final h = await DetailServices.instance
          .history(
            widget.historyKey ?? DetailPlayerPage.historyKeyOf(widget.item),
          )
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      start = h == null ? null : WatchState.of(h).startOverride;
    } catch (_) {
      // Sin historial legible: que decida el reproductor.
    }
    if (!mounted) return;
    setState(() {
      _start = start;
      _ready = true;
    });
  }

  /// En la TV, al acabar el último de la cola se vuelve a donde se estaba. Con
  /// otro detrás, el reproductor encadena solo.
  void _onCompleted(String id) {
    if (!mounted || DateTime.now().difference(_openedAt) < DetailPlayerPage.minWatch) return;
    if (widget.queue.isNotEmpty && widget.queue.last.id != id) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _completed?.cancel();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: RensiColors.dark(amoled: true).bg,
    body: SafeArea(
      child: SizedBox.expand(
        child: _ready
            ? DetailServices.instance.buildPlayer(
                widget.item,
                widget.queue,
                start: _start,
              )
            : const SizedBox.shrink(),
      ),
    ),
  );
}

/// Abre el reproductor y devuelve el id de lo último que sonó, que tras un
/// avance automático ya no es [item].
Future<String> openDetailPlayer(
  BuildContext context, {
  required ContentItem item,
  required List<ContentItem> queue,
  bool fromStart = false,
}) async {
  var last = item.id;
  final ids = {for (final q in queue) q.id};
  final sub = EventBus().on<dynamic>('player_content_item').listen((e) {
    if (e is ContentItem &&
        e.contentType != ContentType.liveStream &&
        ids.contains(e.id)) {
      last = e.id;
    }
  });
  try {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            DetailPlayerPage(item: item, queue: queue, fromStart: fromStart),
      ),
    );
  } finally {
    unawaited(sub.cancel());
  }
  return last;
}
