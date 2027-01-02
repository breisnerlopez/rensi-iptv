
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';
import 'record_back_support.dart';

// «Grabar desde hace N min» de punta a punta: el ajuste encendido, el
// reproductor y el relevo de verdad. Tras un minuto viendo el canal, «Grabar»
// pregunta desde cuándo; eligiendo lo ya visto, la grabación dura ese minuto
// más lo que se grabe, con UNA conexión al proveedor.
void main() {
  preparaCortes();

  // (Que el relevo lo apague y lo diga al quedarse sin sitio lo prueba
  // `live_relay_keep_test`; aquí, lo que hace el reproductor con ese aviso.)
  testWidgets('el relevo deja de guardar lo ya visto (`anillo`): el canal se '
      've igual y se dice UNA vez', (t) async {
    await prepara(t, {'rec_back_minutes': 5});
    final d = Proveedor(t, corte: 120, rafaga: 6);
    await d.abre();
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 5});
    final told = find.textContaining('Lo ya visto ha dejado de guardarse');
    await d.hasta(() => d.posicion.inSeconds >= 3, 25);
    expect(told, findsNothing);
    // Como lo manda el relevo al apagar el anillo de ese canal.
    LiveRelay.onEvent!('anillo', const {'motivo': 'espacio'});
    await t.pump();
    expect(told, findsOneWidget);
    expect(lineas('relevo anillo').single, contains('motivo=espacio'));
    await t.pump(const Duration(seconds: 7));
    expect(told, findsNothing);
    // Otra vez (otro canal con el disco igual de lleno): ya está dicho.
    LiveRelay.onEvent!('anillo', const {'motivo': 'espacio'});
    await t.pump();
    expect(told, findsNothing);
    await d.hasta(() => d.posicion.inSeconds >= 5, 25);
    expect(d.error(), isFalse, reason: 'el directo no se entera');
    expect(d.maxALaVez, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
