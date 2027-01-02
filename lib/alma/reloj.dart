/// Los relojes del reproductor: a qué hora acabas si sigues, con cada
/// velocidad, cuándo se apaga y cuánto dura el siguiente episodio.
///
/// Funciones puras sobre [Alma]: sin widgets, temporizadores ni E/S. Devuelven
/// null cuando no hay una hora de fiar (sin duración, ya acabado) o cuando la
/// regla única no deja enseñar horas: la compuerta (`AlmaPieza.hora`, que
/// obedece a `alma_detalles`) va dentro, en `end()` y en [sleepAt]. Que no
/// salgan en directo lo decide quien llama.
library;

import 'alma.dart';

extension AlmaReloj on Alma {
  static String _day(AlmaEnd e) => e.tomorrow ? 'tomorrow' : 'today';

  /// «Si sigues ahora, acabas a las 23:47». [remaining] es lo que queda del
  /// vídeo en pausa; [speed], la velocidad a la que se reanudará.
  String? pauseEnd(Duration remaining, {double speed = 1}) {
    final e = end(remaining, speed: speed);
    return e == null ? null : loc.rep_alma_pause_end(_day(e), e.time, e.form);
  }

  /// «Acabas a las 23:10»: lo que dice una velocidad del menú, debajo de su
  /// nombre. [speed] es la de esa fila, no la actual.
  String? finishAt(Duration remaining, {required double speed}) {
    final e = end(remaining, speed: speed);
    return e == null ? null : loc.rep_alma_finish(_day(e), e.time, e.form);
  }

  /// «1,25× · acabas a las 23:10», para donde la velocidad y la hora van en
  /// un solo rótulo. [label] es el nombre de la velocidad ya escrito.
  String? speedEnd(String label, Duration remaining, {required double speed}) {
    final e = end(remaining, speed: speed);
    return e == null ? null : loc.rep_alma_speed(_day(e), label, e.time, e.form);
  }

  /// «Se apaga a las 0:30»: un temporizador de apagado de [after] puesto
  /// ahora. Corre con el reloj, no con el vídeo: la velocidad no cuenta.
  String? sleepAt(Duration after) {
    if (after <= Duration.zero || !Alma.permite(AlmaPieza.hora)) return null;
    final at = now().add(after);
    return loc.rep_alma_sleep_at(hora(at), horaForma(at));
  }

  /// «23:47»: la hora a la que acaba este vídeo, para la opción «Al terminar
  /// este vídeo» del temporizador.
  String? sleepAtEnd(Duration remaining, {double speed = 1}) =>
      end(remaining, speed: speed)?.time;

  /// «Siguiente: 43 min · acabarías a las 0:31». [next] es la duración del
  /// episodio siguiente; [remaining], lo que queda del actual. Null sin una
  /// duración de fiar del siguiente.
  String? nextEpisode(
    Duration? next, {
    Duration remaining = Duration.zero,
    double speed = 1,
  }) {
    if (next == null) return null;
    final length = duration(next);
    if (length == null) return null;
    final left = remaining > Duration.zero ? remaining : Duration.zero;
    final e = end(left + next, speed: speed);
    return e == null ? null : loc.rep_alma_next(_day(e), length, e.time, e.form);
  }
}
