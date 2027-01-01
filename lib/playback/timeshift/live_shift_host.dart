// Lo que `PlayerWidget` tiene del retroceso en directo: una sola pieza que se
// crea con el reproductor, se prepara antes de abrir el canal y se suelta con él.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';

import 'live_shift.dart';
import 'live_shift_session.dart';

class LiveShiftHost {
  LiveShiftHost({
    required this.player,
    required this.isLive,
    required this.onReopen,
    this.onNotice,
    this.withRemote = true,
  });

  /// El reproductor de TV (con mando). Ver [liveShiftMinutes].
  final bool withRemote;

  final Player player;
  final bool isLive;

  /// Reabre el canal en el directo.
  final VoidCallback onReopen;
  final void Function(LiveShiftNotice notice)? onNotice;

  /// Lo que pinta la interfaz; null = sin retroceso ahora mismo.
  final ValueNotifier<LiveShift?> state = ValueNotifier(null);

  LiveShiftSession? _session;
  bool _disposed = false;

  /// El ajuste está encendido: IZQUIERDA y DERECHA son del retroceso, quepa
  /// mucho o poco.
  bool get enabled => _enabled;
  bool _enabled = false;

  /// Hay un archivo con lo guardado (no solo lo que el motor tiene en memoria).
  bool get active => _session != null && !_session!.inMemory;

  /// Desde dónde grabar para conservar lo ya guardado.
  double? get oldestPts => _session?.oldestPts;

  /// Cuánto hay guardado ahora.
  Duration get available => state.value?.available ?? Duration.zero;

  /// Antes de abrir el canal: si el ajuste está encendido, la caché va a disco.
  /// Con él apagado no toca nada del motor.
  Future<void> prepare() async {
    if (!isLive || _disposed || player.platform is! NativePlayer) return;
    try {
      final minutes = await liveShiftMinutes(withRemote: withRemote);
      if (minutes <= 0 || _disposed) return;
      _enabled = true;
      final session = await LiveShiftSession.open(
        engine: MpvLiveShiftEngine(player, onReopen: onReopen),
        minutes: minutes,
        onNotice: _notice,
      );
      if (session == null) return;
      if (_disposed) return unawaited(session.dispose());
      // Vuelve a caber en disco: si más adelante se acaba el sitio otra vez,
      // se dice otra vez.
      if (!session.inMemory) _toldNoSpace = false;
      // Y vuelve a guardarse en el USB: una segunda retirada se dice también.
      if (session.volume != null) _toldStore = false;
      // Por si el canal no llega a dar imagen: lo pendiente se dice igual.
      _late = Timer(lateAfter, _ready);
      _session = session;
      session.state.addListener(_forward);
      await session.applyOptions();
    } catch (_) {
      // Sin retroceso el canal se ve igual.
    }
  }

  /// Viene encendido para todos: que no quepa se dice una vez por sesión de
  /// la app, no en cada canal (el motivo queda en Ajustes).
  static bool _toldNoSpace = false;

  /// Lo mismo con el almacén: que el USB se fue, falló o es lento se dice
  /// una vez por sesión de la app.
  static bool _toldStore = false;

  @visibleForTesting
  static void debugResetNotices() => _toldNoSpace = _toldStore = false;

  /// Lo que se supo ANTES de que el canal se viera (no cabe, el USB es
  /// lento): decirlo entonces no sirve, la pantalla aún no tiene dónde
  /// pintarlo y el aviso se perdía. Se guarda hasta que hay imagen.
  final List<LiveShiftNotice> _waiting = [];
  bool _showing = false;
  Timer? _late, _soon;

  /// Con la primera imagen, un momento para que estén los controles.
  @visibleForTesting
  static Duration settle = const Duration(milliseconds: 1500);

  /// Sin imagen, cuándo se dice de todos modos.
  @visibleForTesting
  static Duration lateAfter = const Duration(seconds: 10);

  void _ready() {
    if (_disposed || _showing) return;
    _showing = true;
    _late?.cancel();
    final waiting = [..._waiting];
    _waiting.clear();
    waiting.forEach(_deliver);
  }

  void _notice(LiveShiftNotice notice) {
    if (_disposed) return;
    if (!_showing) {
      if (!_waiting.contains(notice)) _waiting.add(notice);
      return;
    }
    _deliver(notice);
  }

  void _deliver(LiveShiftNotice notice) {
    if (notice == LiveShiftNotice.noSpace) {
      if (_toldNoSpace) return;
      _toldNoSpace = true;
    }
    if (notice == LiveShiftNotice.storageLost ||
        notice == LiveShiftNotice.storageSlow ||
        notice == LiveShiftNotice.usbMissing) {
      if (_toldStore) return;
      _toldStore = true;
    }
    onNotice?.call(notice);
  }

  void _forward() {
    if (_disposed) return;
    state.value = _session?.state.value;
    if (!_showing && state.value != null) _soon ??= Timer(settle, _ready);
  }

  Future<void> seekBehind(Duration behind) async =>
      _session?.seekBehind(behind);

  Future<void> goLive() async => _session?.goLive();

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _late?.cancel();
    _soon?.cancel();
    _session?.state.removeListener(_forward);
    await _session?.dispose();
  }
}
