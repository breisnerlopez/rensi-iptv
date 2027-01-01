// «Pasar a la otra TV» disparado desde fuera (órdenes `handoff.targets` y
// `handoff.send`): es el «Enviar a…» de esta TV sin panel. Elige entre las
// TV que ve Y con las que ya está conectada (nunca pide un código: eso se
// hace aquí, con el mando), y usa el mismo [HandoffController].
import 'dart:async';

import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_sender_channel.dart';
import '../services/commands/areas/handoff_send_commands.dart';
import 'handoff_controller.dart';

/// Por qué lo que se ve no puede pasarse, si es el caso.
enum RemoteSendBlock { none, nothing, cannotMove }

class HandoffRemoteSend implements HandoffSendHost {
  HandoffRemoteSend({
    required this.discover,
    required this.trustedIds,
    required this.ownId,
    required this.playing,
    required this.newController,
    this.onLate,
    this.cacheFor = const Duration(seconds: 20),
  });

  /// Las TV que se ven ahora en la red.
  final Future<List<CastDevice>> Function() discover;

  /// Los ids de las TV con las que esta ya está conectada.
  final Future<Set<String>> Function() trustedIds;
  final String Function() ownId;

  /// Lo que se ve aquí, listo para enviar, o por qué no.
  final Future<({HandoffDraft? draft, RemoteSendBlock block})> Function()
      playing;

  /// El controlador de «Enviar a…» hacia [to], ya con cómo soltar lo de aquí.
  /// [onLateParental]: cómo acabó la espera tras un `parental` (ver
  /// [HandoffController.onLateParental]).
  final HandoffController Function(HandoffDraft draft, CastDevice to,
      void Function(bool moved) onLateParental) newController;

  /// Lo que pasó DESPUÉS de contestar `parental`: [HandoffSendCode.moved]
  /// (pusieron el PIN allí, ya se ve y aquí se ha parado) o
  /// [HandoffSendCode.parentalTimeout] (no lo pusieron; aquí se sigue viendo).
  final void Function(String code, String name)? onLate;

  /// Cuánto vale la última búsqueda: quien pide la lista y luego envía no
  /// espera dos búsquedas.
  final Duration cacheFor;

  List<CastDevice> _seen = const [];
  DateTime? _seenAt;

  Future<List<CastDevice>> _candidates({bool fresh = false}) async {
    final at = _seenAt;
    if (!fresh && at != null && DateTime.now().difference(at) < cacheFor) {
      return _seen;
    }
    final trusted = await trustedIds();
    if (trusted.isEmpty) return _seen = const [];
    final own = ownId();
    List<CastDevice> found;
    try {
      found = await discover();
    } catch (_) {
      found = const [];
    }
    final byId = <String, CastDevice>{};
    for (final d in found) {
      if (d.tvId.isEmpty || d.tvId == own || !trusted.contains(d.tvId)) {
        continue;
      }
      byId.putIfAbsent(d.tvId, () => d);
    }
    _seenAt = DateTime.now();
    return _seen = byId.values.toList();
  }

  @override
  Future<List<HandoffSendTarget>> targets() async => [
        for (final d in await _candidates(fresh: true))
          (id: handoffTargetId(d.tvId), name: handoffTargetName(d.name)),
      ];

  @override
  Future<String> send(String id) async {
    final now = await playing();
    final draft = now.draft;
    if (now.block == RemoteSendBlock.cannotMove) {
      return HandoffSendCode.cannotMove;
    }
    if (draft == null) return HandoffSendCode.nothing;
    CastDevice? find(List<CastDevice> from) {
      for (final d in from) {
        if (handoffTargetId(d.tvId) == id) return d;
      }
      return null;
    }

    final to = find(await _candidates()) ?? find(await _candidates(fresh: true));
    if (to == null) return HandoffSendCode.unreachable;
    final name = handoffTargetName(to.name);
    final controller = newController(
        draft,
        to,
        (moved) => onLate?.call(
            moved ? HandoffSendCode.moved : HandoffSendCode.parentalTimeout,
            name));
    try {
      await controller.start();
      if (controller.outcome == null &&
          controller.phase == HandoffPhase.devices) {
        await controller.choose(to);
      }
      // Pide código: ya no están conectadas. Eso se arregla en la TV.
      if (controller.phase == HandoffPhase.pin) return HandoffSendCode.failed;
      return switch (controller.outcome?.code) {
        HandoffCode.opened => HandoffSendCode.moved,
        HandoffCode.noSource => HandoffSendCode.noSource,
        HandoffCode.parental => HandoffSendCode.parental,
        HandoffCode.unreachable ||
        HandoffCode.timeout =>
          HandoffSendCode.unreachable,
        HandoffCode.nothing => HandoffSendCode.nothing,
        _ => HandoffSendCode.failed,
      };
    } finally {
      controller.dispose();
    }
  }
}
