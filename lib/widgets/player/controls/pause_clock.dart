// El único temporizador de «Detalles con alma»: uno por minuto, vivo solo
// mientras este widget está montado. Quien lo pone lo monta ÚNICAMENTE con el
// vídeo en pausa y una hora de fin a la vista (sin él, la hora mentiría a los
// dos minutos); al reanudar o salir se desmonta y el temporizador se cancela.
import 'dart:async';

import 'package:flutter/widgets.dart';

class PauseClock extends StatefulWidget {
  const PauseClock({super.key, required this.onMinute});

  /// Ha pasado un minuto en pausa: repintar las horas.
  final VoidCallback onMinute;

  static const Duration period = Duration(minutes: 1);

  /// Cuántos temporizadores hay vivos ahora mismo (pruebas de fugas).
  @visibleForTesting
  static int alive = 0;

  @override
  State<PauseClock> createState() => _PauseClockState();
}

class _PauseClockState extends State<PauseClock> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    PauseClock.alive++;
    _timer = Timer.periodic(PauseClock.period, (_) => widget.onMinute());
  }

  @override
  void dispose() {
    _timer.cancel();
    PauseClock.alive--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
