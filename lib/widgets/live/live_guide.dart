import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/services/epg_service.dart';

/// Programación de los canales que se están MIRANDO.
///
/// Primero la guía ya guardada en el dispositivo (XMLTV): no cuesta red y es lo
/// único que tiene una lista M3U. Si no hay, se pregunta al panel (una petición
/// por canal), con un máximo de [maxConcurrent] a la vez y solo si la fila
/// sigue en pantalla cuando le toca el turno: pasar de largo por 2.900 canales
/// no puede ser 2.900 peticiones.
class LiveGuide {
  LiveGuide({required String playlistId, this.service, GuideStore? store})
      : _store = store ?? GuideBridge.store(playlistId);

  final EpgService? service;
  final GuideStore _store;

  /// Hay guía guardada nueva.
  Listenable? get changes => _store.changes;

  static const int maxConcurrent = 4;

  /// Lo que una fila espera quieta antes de pedir su programa.
  static const Duration settle = Duration(milliseconds: 300);

  int _running = 0;
  final Queue<Completer<void>> _waiting = Queue();

  /// Programas desde ahora, en orden. Vacío = no se sabe. [wanted] se consulta
  /// justo antes de gastar una petición.
  Future<List<EpgEntry>> upcoming(ContentItem item,
      {bool Function()? wanted}) async {
    final now = DateTime.now();
    try {
      final stored = _fromNow(
          await _store.range(item, now, now.add(const Duration(hours: 8))),
          now);
      if (stored.isNotEmpty) return stored;
    } catch (_) {
      // Sin guía guardada: se prueba con el panel.
    }
    final panel = service;
    final known = panel?.cached(item.id);
    if (known != null) return _fromNow(known, now);
    if (panel == null || wanted?.call() == false) return const [];
    await _acquire();
    try {
      if (wanted?.call() == false) return const [];
      return _fromNow(await panel.entriesFor(item.id), now);
    } catch (_) {
      return const [];
    } finally {
      _release();
    }
  }

  static List<EpgEntry> _fromNow(List<EpgEntry> all, DateTime now) =>
      [for (final e in all) if (e.end.isAfter(now)) e]
        ..sort((a, b) => a.start.compareTo(b.start));

  Future<void> _acquire() {
    if (_running < maxConcurrent) {
      _running++;
      return Future.value();
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    return turn.future;
  }

  void _release() {
    if (_waiting.isEmpty) {
      _running--;
    } else {
      _waiting.removeFirst().complete(); // el hueco pasa al siguiente
    }
  }
}

/// Mantiene la programación de [item] y la reconstruye cada minuto.
class LiveGuideBuilder extends StatefulWidget {
  const LiveGuideBuilder({
    super.key,
    required this.item,
    required this.guide,
    required this.builder,
    this.delay = LiveGuide.settle,
    this.enabled = true,
  });

  final ContentItem item;
  final LiveGuide guide;
  final Duration delay;

  /// Con false no pregunta nada (canal con candado).
  final bool enabled;

  /// [now] es null si no se sabe qué se emite; [loaded] distingue «aún no».
  final Widget Function(
      BuildContext context, EpgEntry? now, EpgEntry? next, bool loaded) builder;

  @override
  State<LiveGuideBuilder> createState() => _LiveGuideBuilderState();
}

class _LiveGuideBuilderState extends State<LiveGuideBuilder> {
  List<EpgEntry> _entries = const [];
  bool _loaded = false;
  Timer? _settle;
  Timer? _tick;

  bool _active = false;

  void _onNewGuide() {
    if (_active && _loaded) _load();
  }

  /// Con la sección oculta o tapada por el reproductor, ni reloj ni peticiones.
  void _setActive(bool active) {
    if (active == _active) return;
    _active = active;
    final changes = widget.guide.changes;
    active
        ? changes?.addListener(_onNewGuide)
        : changes?.removeListener(_onNewGuide);
    _tick?.cancel();
    _tick = null;
    if (!active) {
      _settle?.cancel();
      return;
    }
    if (!_loaded) _schedule();
    // Sin esto la barra se pinta una vez y se queda congelada.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
    if (_loaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    }
  }

  void _refresh() {
    if (!mounted) return;
    final now = DateTime.now();
    if (_entries.isNotEmpty && !_entries.any((e) => e.isLiveAt(now))) {
      _load();
    } else {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(LiveGuideBuilder old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id ||
        old.guide != widget.guide ||
        old.enabled != widget.enabled) {
      _entries = const [];
      _loaded = false;
      _schedule();
    }
  }

  @override
  void dispose() {
    _setActive(false);
    _position?.removeListener(_onScroll);
    _settle?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  ScrollPosition? _position;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setActive(TickerMode.of(context));
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_onScroll);
    _position = position?..addListener(_onScroll);
  }

  /// Mientras la lista se mueve, el reloj vuelve a empezar.
  void _onScroll() {
    if (!_loaded) _schedule();
  }

  void _schedule() {
    _settle?.cancel();
    if (!_active || !widget.enabled) return;
    _settle = Timer(widget.delay, () {
      // Construida por adelantado pero aún fuera de la vista: ya se pedirá al
      // llegar a ella.
      if (_onScreen) _load();
    });
  }

  bool get _onScreen {
    final viewport = _position?.context.notificationContext?.findRenderObject();
    final box = context.findRenderObject();
    if (viewport is! RenderBox || box is! RenderBox || !box.attached) {
      return true;
    }
    final at = box.localToGlobal(Offset.zero, ancestor: viewport) & box.size;
    // +1: antes de saber el programa puede medir cero, y un rectángulo vacío
    // no se cruza con nada.
    return at.inflate(1).overlaps(Offset.zero & viewport.size);
  }

  Future<void> _load() async {
    final item = widget.item;
    bool wanted() => mounted && widget.item.id == item.id;
    final entries = await widget.guide.upcoming(item, wanted: wanted);
    if (!wanted()) return;
    setState(() {
      _entries = entries;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final at = DateTime.now();
    final now = _entries.where((e) => e.isLiveAt(at)).firstOrNull;
    final next = _entries.where((e) => e.start.isAfter(at)).firstOrNull;
    return widget.builder(context, now, next, _loaded);
  }
}

/// Barra fina de «cuánto lleva el programa».
class LiveProgressBar extends StatelessWidget {
  const LiveProgressBar({super.key, required this.value, this.width});

  final double value;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final tone = RensiTone.of(context);
    return ClipRRect(
      borderRadius: RensiRadius.badgeAll,
      child: SizedBox(
        width: width,
        height: 3,
        child: LinearProgressIndicator(
          value: value,
          backgroundColor: tone.primary.withValues(alpha: 0.2),
          valueColor: AlwaysStoppedAnimation(tone.accent),
        ),
      ),
    );
  }
}
