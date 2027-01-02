import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';

/// Los tres interruptores de «Detalles con alma», leídos de una vez.
///
/// La primera lectura ya viene hecha: `RensiDisplay.load()` —que la app llama
/// antes de pintar, y otra vez tras restaurar una copia— los lee junto con sus
/// propias preferencias (el mapa ya está en memoria: no hay E/S nueva). Así
/// [now] es correcto desde el primer fotograma. Cambiarlos en Ajustes y
/// restaurar una copia también lo refrescan; una pantalla que quiera estar
/// segura puede llamar a [read] en la carga que ya hace.
///
/// Si nadie hubiera leído (una prueba, un punto de entrada nuevo), todo cuenta
/// como apagado: mejor un hueco que un detalle que el usuario quitó.
///
/// Nadie pregunta aquí directamente si algo se enseña: eso es `Alma.permite`.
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
  static Future<AlmaSwitches> read() async {
    if (debugReadError case final error?) throw error;
    return _now = AlmaSwitches(
      detalles: await almaDetalles.read(),
      sorpresas: await almaHuevos.read(),
      juegos: await almaJuegos.read(),
    );
  }

  /// Los valores de fábrica (los que declara cada clave).
  static AlmaSwitches get deFabrica => AlmaSwitches(
        detalles: almaDetalles.defaultValue,
        sorpresas: almaHuevos.defaultValue,
        juegos: almaJuegos.defaultValue,
      );

  /// [read] para el arranque: nunca lanza. Si las preferencias no se pueden
  /// leer, se queda con los valores [deFabrica].
  static Future<AlmaSwitches> readOrFactory() async {
    try {
      return await read();
    } catch (e) {
      debugPrint('AlmaSwitches: no se pudieron leer; valores de fábrica ($e)');
      return _now = deFabrica;
    }
  }

  /// Hace fallar [read], para probar que quien lo llama lo aguanta.
  @visibleForTesting
  static Object? debugReadError;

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
