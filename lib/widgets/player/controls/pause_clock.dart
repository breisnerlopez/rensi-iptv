// El único temporizador de «Detalles con alma»: un tic por minuto, vivo solo
// mientras este widget está montado. Quien lo pone lo monta ÚNICAMENTE con el
// vídeo en pausa, la app delante y una hora de fin a la vista (sin él, la hora
// mentiría a los dos minutos); al reanudar, ocultar los controles, mandar la
// app al fondo o salir se desmonta y el temporizador se cancela.
//
// El tic va alineado al cambio de minuto del reloj: el primero salta al
// empezar el minuto siguiente, no 60 s después de montarse.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

class PauseClock extends StatefulWidget {
  const PauseClock({super.key, required this.onMinute, this.now});

  /// Ha cambiado el minuto en pausa: repintar las horas.
  final VoidCallback onMinute;

  /// El reloj (inyectado en pruebas); por defecto, el del paquete `clock`.
  final DateTime Function()? now;

  /// Cuántos temporizadores hay vivos ahora mismo (pruebas de fugas).
  @visibleForTesting
  static int alive = 0;

  /// Lo que falta desde [now] hasta que el reloj cambie de minuto.
  @visibleForTesting
  static Duration untilNextMinute(DateTime now) {
    final into = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );
    return const Duration(minutes: 1) - into;
  }

  @override
  State<PauseClock> createState() => _PauseClockState();
}

class _PauseClockState extends State<PauseClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    PauseClock.alive++;
    _arm();
  }

  /// Siempre UNO: cada disparo arma el siguiente, otra vez al cambio de minuto
  /// (así no se desfasa aunque un tic llegue tarde).
  void _arm() {
    final now = (widget.now ?? clock.now)();
    _timer = Timer(PauseClock.untilNextMinute(now), () {
      if (!mounted) return;
      _arm();
      widget.onMinute();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    PauseClock.alive--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
