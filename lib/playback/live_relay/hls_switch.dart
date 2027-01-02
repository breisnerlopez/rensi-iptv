// El interruptor del relevo HLS (`LiveRelay.hls`, R4). Apagado de fábrica.
//
// Es un interruptor de EJECUCIÓN oculto, para validar en aparatos sin otra
// compilación: la preferencia de aparato `qa_relevo_hls=1`, que solo sabe
// escribir la app de pruebas (`--es qa_pref qa_relevo_hls=1`, docs/QA.md). Se
// lee UNA vez, al arrancar: cambiarla exige reiniciar la app. La app real no
// tiene por dónde encenderlo: `main` solo llama a [load] bajo
// `if (kRensiQa)`, constante falsa fuera de la variante QA, así que el
// compilador descarta esta lectura y `LiveRelay.hls` se queda en su `false`.
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

abstract final class HlsRelaySwitch {
  /// Lee el interruptor y lo deja en [LiveRelay.hls]. Solo al arrancar.
  /// [qa]: solo cuenta en la app de pruebas.
  static Future<void> load({bool qa = kRensiQa}) async {
    var on = false;
    try {
      on = qa && await qaRelevoHls.read() == 1;
    } catch (_) {}
    LiveRelay.hls = on;
  }
}
