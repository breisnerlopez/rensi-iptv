import 'open_failure.dart';

/// Qué se hace cuando falla una película o un episodio.
enum VodStep {
  /// Otra apertura, tras la espera que toque.
  retry,

  /// No se insiste: la pantalla de error, con «Intentar de nuevo».
  stop,
}

/// Cine y series se recuperan solos de un corte.
///
/// Lo que ya se estaba viendo se reabre sin límite mientras se siga en el
/// reproductor: la red vuelve cuando vuelve. Lo que aún no ha llegado a abrir
/// tiene un tope, porque ahí lo normal es que no vaya a abrir. Y lo que el
/// proveedor no deja o no tiene ([OpenFailure.refused], [OpenFailure.missing])
/// no se reintenta en bucle en ningún caso.
abstract final class VodRecovery {
  /// Segundos antes de cada reapertura de algo que se estaba viendo; después,
  /// siempre la última.
  static const waits = [2, 4, 8, 15, 30];

  /// Reaperturas de algo que aún no ha abierto (1, 2, 4 y 8 s).
  static const openingTries = 4;

  /// Fallos seguidos a partir de los cuales se mira qué contesta el servidor.
  static const failuresToAsk = 2;

  /// Segundos con la imagen parada y sin que entre nada para decirlo, y para
  /// dejar de esperar al motor y reabrir.
  static const freezeNotice = 5;
  static const freezeReopen = 15;

  /// Reaperturas fallidas tras un corte con solo un aviso discreto; a partir
  /// de ahí (medio minuto), el aviso grande con «Intentar de nuevo».
  static const quietTries = 4;

  /// Reaperturas que, habiendo abierto, vuelven a acabar en el mismo punto
  /// antes de dar por hecho que el archivo termina ahí.
  static const sameSpotCuts = 2;

  /// Espera antes de la reapertura número [tries] + 1 tras un corte.
  static Duration wait(int tries) =>
      Duration(seconds: waits[tries.clamp(0, waits.length - 1)]);

  /// Reaperturas que se permiten: null, sin límite.
  static int? limit({required bool wasPlaying}) =>
      wasPlaying ? null : openingTries;

  /// Tras [failures] aperturas fallidas seguidas, toca preguntar al servidor
  /// por qué. Al abrir se pregunta una sola vez ([asked]); tras un corte, cada
  /// vez: durante una caída larga puede caducar el permiso, y seguiría
  /// reintentándose para siempre algo que ya no va a abrir.
  static bool shouldAsk(
          {required bool wasPlaying,
          required int failures,
          required bool asked}) =>
      failures >= failuresToAsk && (wasPlaying || !asked);

  /// Con lo que contestó el servidor ([failure]; [OpenFailure.temporary] si
  /// calló, está caído o dio un 5xx).
  static VodStep after(OpenFailure failure) =>
      failure == OpenFailure.temporary ? VodStep.retry : VodStep.stop;
}
