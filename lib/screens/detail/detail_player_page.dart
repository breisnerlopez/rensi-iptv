import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart' show formatClock;
import 'package:rensi_iptv/services/event_bus.dart';

/// Lo que pasó en el reproductor, para que la ficha sepa qué decir al volver.
class PlaybackOutcome {
  PlaybackOutcome(this.lastId);

  /// Lo último que sonó: tras un avance automático ya no es lo que se abrió.
  String lastId;

  /// Llegó a verse algo. Null = el reproductor no lo ha dicho.
  bool? started;

  /// El proveedor ya no tiene el archivo.
  bool gone = false;
}

/// Pantalla del reproductor para una película o un episodio con su cola.
///
/// Decide el punto de arranque con el historial: a medias reanuda; visto o
/// apenas abierto empieza de cero (el reproductor, por su cuenta, reanudaría un
/// título terminado en los créditos). [fromStart] fuerza el cero.
///
/// Se cierra sola al terminar de verdad el último de la cola. Un corte de red
/// también se anuncia como «terminado»: entonces se queda, lo dice y ofrece
/// seguir por donde iba.
class DetailPlayerPage extends StatefulWidget {
  const DetailPlayerPage({
    super.key,
    required this.item,
    required this.queue,
    this.historyKey,
    this.fromStart = false,
    this.outcome,
    this.whenGone,
  });

  final ContentItem item;
  final List<ContentItem> queue;
  final String? historyKey;
  final bool fromStart;

  /// Lo rellena la página para la ficha que la abrió.
  final PlaybackOutcome? outcome;

  /// Sin ficha detrás («Seguir viendo»), la pantalla que explica que el título
  /// ya no existe. Null = se avisa con un diálogo.
  final WidgetBuilder? whenGone;

  /// Clave `streamId` del historial de un ítem, la misma que usa el reproductor.
  static String historyKeyOf(ContentItem item) => item.m3uItem?.id ?? item.id;

  /// Un fallo al abrir también llega como «terminado»: por debajo de este tiempo
  /// en pantalla se deja hablar al error del reproductor.
  @visibleForTesting
  static Duration minWatch = const Duration(seconds: 60);

  /// Si a estas alturas no se ha visto nada, se comprueba si el archivo existe.
  static const Duration goneCheckDelay = Duration(seconds: 6);

  @override
  State<DetailPlayerPage> createState() => _DetailPlayerPageState();
}

class _DetailPlayerPageState extends State<DetailPlayerPage> {
  StreamSubscription<String>? _completed;
  StreamSubscription<dynamic>? _current;
  StreamSubscription<PlaybackBeat>? _beats;
  Timer? _goneCheck;
  final DateTime _openedAt = DateTime.now();
  late final PlaybackOutcome _outcome =
      widget.outcome ?? PlaybackOutcome(widget.item.id);
  late ContentItem _item = widget.item;
  bool _ready = false;
  bool _wasPlaying = false;

  /// Último latido con imagen de lo que suena. El historial va hasta 20 s por
  /// detrás: no sirve para saber si se llegó al final.
  PlaybackBeat? _last;
  bool _asking = false;
  bool _closing = false;
  Duration? _start;

  /// Cambia al reanudar tras un corte: monta un reproductor nuevo.
  int _attempt = 0;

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
        .listen((id) => unawaited(_onCompleted(id)));
    final ids = {for (final q in widget.queue) q.id};
    _current = EventBus().on<dynamic>('player_content_item').listen((e) {
      if (e is ContentItem &&
          e.contentType != ContentType.liveStream &&
          ids.contains(e.id)) {
        if (_outcome.lastId != e.id) _last = null;
        _outcome.lastId = e.id;
      }
    });
    _beats = DetailServices.instance.playback().listen(_onBeat);
    _goneCheck = Timer(DetailPlayerPage.goneCheckDelay, _checkGone);
    if (widget.fromStart) {
      _start = Duration.zero;
      _ready = true;
    } else {
      _resolveStart();
    }
  }

  @override
  void dispose() {
    _goneCheck?.cancel();
    _completed?.cancel();
    _current?.cancel();
    _beats?.cancel();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  Future<WatchHistory?> _history(ContentItem item) async {
    try {
      return await DetailServices.instance
          .history(
            (item.id == widget.item.id ? widget.historyKey : null) ??
                DetailPlayerPage.historyKeyOf(item),
          )
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null; // Sin historial legible: que decida el reproductor.
    }
  }

  Future<void> _resolveStart() async {
    final h = await _history(_item);
    if (!mounted) return;
    setState(() {
      _start = h == null ? null : WatchState.of(h).startOverride;
      _ready = true;
    });
  }

  // --- Final --------------------------------------------------------------

  bool get _isLast =>
      widget.queue.isEmpty || widget.queue.last.id == _outcome.lastId;

  void _onBeat(PlaybackBeat b) {
    if (b.position > Duration.zero) {
      _outcome.started = true;
      _last = b;
    } else {
      _outcome.started ??= false;
    }
    final total = b.duration;
    final stopped = _wasPlaying && !b.playing;
    _wasPlaying = b.playing;
    // El aviso de fin solo sale en la TV. En el teléfono, acabar es pararse en
    // el último segundo.
    if (stopped &&
        _isLast &&
        total != null &&
        total > const Duration(seconds: 30) &&
        b.position >= total - const Duration(seconds: 1)) {
      _close();
    }
  }

  /// Al acabar el último de la cola se vuelve a donde se estaba. Con otro
  /// detrás, el reproductor encadena solo.
  Future<void> _onCompleted(String id) async {
    if (!mounted || _asking || _closing) return;
    if (widget.queue.isNotEmpty && widget.queue.last.id != id) return;
    final item = widget.queue.isEmpty ? widget.item : widget.queue.last;
    final row = await _history(item);
    if (!mounted || _asking || _closing) return;
    final state = _stateAtEnd(item, row);
    if (DateTime.now().difference(_openedAt) < DetailPlayerPage.minWatch) {
      return;
    }
    if (state == null) return; // Sin saber dónde paró no se afirma un corte.
    if (state.isWatched) return _close();
    await _offerResume(item, state);
  }

  /// Dónde estaba el vídeo al pararse, según el reproductor. El historial solo
  /// aporta la duración si falta, o confirma que se había visto.
  WatchState? _stateAtEnd(ContentItem item, WatchHistory? row) {
    final beat = _last;
    final saved = WatchState.of(row);
    final total = beat?.duration ?? row?.totalDuration ?? item.duration;
    if (beat == null || total == null || total <= Duration.zero) {
      return saved.isWatched ? saved : null;
    }
    return WatchState.at(beat.position, total);
  }

  void _close() {
    if (_closing || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<void> _offerResume(ContentItem item, WatchState state) async {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _asking = true;
    final loc = context.loc;
    final at = formatClock(state.position);
    final resume = await remoteNavigable(context, () => showRensiDialog<bool>(
      context,
      title: loc.fic_cut_title,
      message: loc.fic_cut_body(at),
      overVideo: true,
      actions: [
        RensiDialogAction(
          label: loc.fic_resume_from(at),
          value: true,
          style: RensiButtonStyle.primary,
          autofocus: true,
        ),
        RensiDialogAction(label: loc.fic_cut_exit, value: false),
      ],
    ));
    _asking = false;
    if (!mounted || resume == null) return; // ATRÁS: se queda en el vídeo
    if (!resume) return _close();
    setState(() {
      _item = item;
      _start = state.position;
      _last = null;
      _attempt++;
    });
  }

  // --- Ya no existe -------------------------------------------------------

  Future<void> _checkGone() async {
    if (_outcome.started ?? false) return;
    final item = widget.queue.firstWhere(
      (q) => q.id == _outcome.lastId,
      orElse: () => widget.item,
    );
    final gone = await DetailServices.instance.isGone(item);
    if (!gone || !mounted || _asking || _closing) return;
    if (_outcome.started ?? false) return;
    _outcome.gone = true;
    final whenGone = widget.whenGone;
    if (widget.outcome != null) return _close();
    if (whenGone != null) {
      _closing = true;
      unawaited(
        Navigator.of(
          context,
        ).pushReplacement(MaterialPageRoute<void>(builder: whenGone)),
      );
      return;
    }
    _asking = true;
    await showGoneDialog(context, item, overVideo: true);
    _asking = false;
    _close();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: RensiColors.dark(amoled: true).bg,
    body: SafeArea(
      child: SizedBox.expand(
        child: _ready
            ? KeyedSubtree(
                key: ValueKey(_attempt),
                child: DetailServices.instance.buildPlayer(
                  _item,
                  widget.queue,
                  start: _start,
                ),
              )
            : const SizedBox.shrink(),
      ),
    ),
  );
}

/// «Tu proveedor ya no tiene este episodio».
Future<void> showGoneDialog(
  BuildContext context,
  ContentItem item, {
  bool overVideo = false,
}) => remoteNavigable(context, () => showRensiDialog<void>(
  context,
  title: context.loc.fic_gone_title,
  message:
      '${item.name}\n\n'
      '${item.contentType == ContentType.series ? context.loc.fic_gone_ep : context.loc.fic_gone_movie}',
  overVideo: overVideo,
  actions: [
    RensiDialogAction(label: context.loc.close, value: null, autofocus: true),
  ],
));

/// Abre el reproductor y cuenta cómo fue.
Future<PlaybackOutcome> openDetailPlayer(
  BuildContext context, {
  required ContentItem item,
  required List<ContentItem> queue,
  bool fromStart = false,
}) async {
  final outcome = PlaybackOutcome(item.id);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => DetailPlayerPage(
        item: item,
        queue: queue,
        fromStart: fromStart,
        outcome: outcome,
      ),
    ),
  );
  return outcome;
}
