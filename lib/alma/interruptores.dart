import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';

/// Los tres interruptores de «Detalles con alma», leídos de una vez.
///
/// No se lee nada al arrancar: cada pantalla llama a [read] dentro de la carga
/// que ya hace (son tres consultas al mapa de preferencias que ya está en
/// memoria) y pinta con lo que devuelve. [now] es lo último leído, para quien
/// pinta sin poder esperar; mientras nadie haya leído, todo cuenta como
/// apagado: mejor un hueco que un detalle que el usuario quitó.
///
/// Los relojes («termina a las…») no miran ningún interruptor.
@immutable
class AlmaSwitches {
  const AlmaSwitches({
    this.detalles = false,
    this.sorpresas = false,
    this.juegos = false,
  });

  /// Frases sobre lo que se ve (fichas, Inicio).
  final bool detalles;

  /// Huevos de pascua.
  final bool sorpresas;

  /// La sala de atrás y sus juegos.
  final bool juegos;

  static const AlmaSwitches off = AlmaSwitches();

  static AlmaSwitches _now = off;

  /// Lo último leído; [off] hasta la primera lectura.
  static AlmaSwitches get now => _now;

  /// Lee lo guardado ahora (también tras cambiarlo en Ajustes o restaurar una
  /// copia) y lo deja en [now].
  static Future<AlmaSwitches> read() async => _now = AlmaSwitches(
        detalles: await almaDetalles.read(),
        sorpresas: await almaHuevos.read(),
        juegos: await almaJuegos.read(),
      );

  @visibleForTesting
  static void debugSet(AlmaSwitches value) => _now = value;

  @override
  bool operator ==(Object other) =>
      other is AlmaSwitches &&
      other.detalles == detalles &&
      other.sorpresas == sorpresas &&
      other.juegos == juegos;

  @override
  int get hashCode => Object.hash(detalles, sorpresas, juegos);
}
