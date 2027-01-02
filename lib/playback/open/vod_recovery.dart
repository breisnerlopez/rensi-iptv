import 'open_failure.dart';

/// Qué se hace cuando falla una película o un episodio.
enum VodStep {
  /// Otra apertura, tras la espera que toque.
  retry,

  /// No se insiste: la pantalla de error, con «Intentar de nuevo».
  stop,
}

/// Cómo ha acabado una película o un episodio.
enum VodEnd {
  /// Llegó al final.
  real,

  /// Se quedó lejos: un corte.
  cut,

  /// Cerca del final, pero no en él: puede ser un corte. Se comprueba
  /// reabriendo en ese punto; si vuelve a acabar ahí, era el final.
  doubtful,
}

/// Cine y series se recuperan solos de un corte.
///
/// Lo que ya se estaba viendo se reabre sin límite mientras se siga en el
/// reproductor: la red vuelve cuando vuelve. Lo que aún no ha llegado a abrir
/// tiene un tope, porque ahí lo normal es que no vaya a abrir. Y lo que el
/// proveedor no deja o no tiene ([OpenFailure.refused], [OpenFailure.missing])
/// no se reintenta en bucle en ningún caso.
abstract final class VodRecovery {
  /// Segundos antes de cada reapertura de algo que se estaba viendo. Después
  /// sigue a la última durante [steadyFor], y pasado eso cada [slowWait]: en
  /// una caída larga no se le dan al proveedor miles de aperturas al día.
  static const waits = [2, 4, 8, 15, 30];
  static const steadyFor = Duration(minutes: 5);
  static const slowWait = Duration(minutes: 2);

  /// Cada cuántas aperturas fallidas se pregunta al servidor por qué, tras un
  /// corte: la pregunta es otra petición al proveedor.
  static const askEvery = 3;

  /// Lo que puede faltar al acabar para darlo por terminado sin más. Con más
  /// (un corte cerca del final también «termina»), se comprueba reabriendo en
  /// ese punto antes de pasar al siguiente.
  static const endSlack = Duration(seconds: 5);

  /// Dos finales a menos de esto son el mismo punto.
  static const sameSpot = Duration(seconds: 2);

  /// Reaperturas de algo que aún no ha abierto (1, 2, 4 y 8 s).
  static const openingTries = 4;

  /// Fallos seguidos a partir de los cuales se mira qué contesta el servidor.
  static const failuresToAsk = 2;

  /// Segundos con la imagen parada y sin que entre nada para decirlo, y para
  /// dejar de esperar al motor y reabrir.
  static const freezeNotice = 5;
  static const freezeReopen = 15;

  /// Lo mismo con el motor ya «cargando»: puede ser solo una red lenta.
  static const freezeReopenBuffering = 30;

  /// Reaperturas fallidas tras un corte con solo un aviso discreto; a partir
  /// de ahí (medio minuto), el aviso grande con «Intentar de nuevo».
  static const quietTries = 4;

  /// Reaperturas que, habiendo abierto, vuelven a acabar en el mismo punto
  /// antes de dar por hecho que el archivo termina ahí.
  static const sameSpotCuts = 3;

  /// Espera antes de la reapertura número [tries] + 1 tras un corte.
  static Duration wait(int tries) {
    if (tries < waits.length) return Duration(seconds: waits[tries < 0 ? 0 : tries]);
    final steady = Duration(seconds: waits.last);
    final steadyTries = steadyFor.inSeconds ~/ steady.inSeconds;
    return tries < waits.length + steadyTries ? steady : slowWait;
  }

  /// Reaperturas que se permiten: null, sin límite.
  static int? limit({required bool wasPlaying}) =>
      wasPlaying ? null : openingTries;

  /// Tras [failures] aperturas fallidas seguidas, toca preguntar al servidor
  /// por qué. Al abrir se pregunta una sola vez ([asked]). Tras un corte, de
  /// vez en cuando ([askEvery]): durante una caída larga puede caducar el
  /// permiso, y seguiría reintentándose para siempre algo que ya no va a abrir.
  ///
  /// [confirming]: la última respuesta fue que no; se vuelve a preguntar a la
  /// siguiente para confirmarlo.
  static bool shouldAsk(
      {required bool wasPlaying,
      required int failures,
      required bool asked,
      bool confirming = false}) {
    if (failures < failuresToAsk) return false;
    if (!wasPlaying) return !asked;
    return confirming || (failures - failuresToAsk) % askEvery == 0;
  }

  /// Respuestas seguidas de «no deja» o «no existe» para dejar de insistir.
  /// Tras un corte, dos (de dos reaperturas distintas): el proveedor que aún
  /// cuenta la conexión recién cortada contesta 403 unos segundos, y eso se
  /// pasa solo. Al abrir basta una, ya con dos aperturas fallidas; y también
  /// si lo que contesta es que no existe, que no es cosa de conexiones.
  static int refusalsToStop(OpenFailure failure, {required bool wasPlaying}) =>
      wasPlaying && failure == OpenFailure.refused ? 2 : 1;

  /// ¿Acabó de verdad? [reached]: hasta dónde se vio; [total]: lo que dura
  /// (cero si no se sabe, y entonces no hay cómo dudar).
  static VodEnd endOf(Duration? reached, Duration total) {
    if (reached == null || total <= Duration.zero) return VodEnd.real;
    final left = total - reached;
    // Lejos del final nunca es haber terminado. Sin margen de sobra no: la
    // duración de algunos archivos es aproximada.
    if (reached < total * 0.95 && left > const Duration(seconds: 30)) {
      return VodEnd.cut;
    }
    return left > endSlack ? VodEnd.doubtful : VodEnd.real;
  }

  /// El servidor contesta bien ([status] 2xx) a la pregunta: lo que falla ya
  /// no es él, y no hay por qué esperar para reabrir.
  static bool answersWell(int? status) =>
      status != null && status >= 200 && status < 300;

  /// Con lo que contestó el servidor ([failure]; [OpenFailure.temporary] si
  /// calló, está caído o dio un 5xx).
  static VodStep after(OpenFailure failure) =>
      failure == OpenFailure.temporary ? VodStep.retry : VodStep.stop;
}
