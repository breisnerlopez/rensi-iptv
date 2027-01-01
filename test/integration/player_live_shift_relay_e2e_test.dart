import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// El retroceso en directo, el relevo local y el colchón de 30 s juntos, en el
// reproductor entero: mpv abre la dirección del relevo (127.0.0.1), guarda en
// disco, los cortes del proveedor se empalman sin recargar y se puede volver
// atrás dentro de lo guardado.
void main() {
  preparaCortes();

  testWidgets('retroceso + relevo + colchón de 30 s: guarda en disco, los '
      'cortes no recargan y se salta atrás', (t) async {
    final root = await t.runAsync(
        () async => Directory.systemTemp.createTempSync('retroceso_relevo'));
    LiveShiftSession.directoryOverride = () async => root!;
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      if (root!.existsSync()) root.deleteSync(recursive: true);
    });
    await liveShiftLevel.write(1);
    await liveBufferSeconds.write(30);
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final mpv = d.sonido.motor!.platform as NativePlayer;
    Future<String> texto(String p) async =>
        await t.runAsync(() => mpv.getProperty(p)) ?? '';
    Future<double> lee(String p) async =>
        double.tryParse(await texto(p)) ?? -1;

    // Lo que ve mpv es el relevo, no el proveedor.
    final path = await texto('path');
    expect(path, startsWith('http://127.0.0.1:'));
    expect(LiveRelay.original(path), isNot(path));
    // La caché es la del retroceso, decidida por LiveBuffer; lo demás, lo del
    // colchón de 30 s.
    expect(await texto('cache-on-disk'), 'yes');
    expect(await texto('demuxer-cache-dir'), startsWith(root!.path));
    expect(await texto('demuxer-seekable-cache'), 'yes');
    expect(await texto('cache-pause'), 'yes');

    // Unos cuantos cortes del proveedor (cierra cada 8 s).
    await d.hasta(() => d.peticiones >= 4, 40);
    expect(d.peticiones, greaterThanOrEqualTo(4));
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    final files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.lengthSync() > 0);
    expect(files, hasLength(1), reason: 'un archivo de caché, con datos');

    // El colchón sigue a lo suyo, y nadie toca el ritmo.
    await d.hasta(() => lineas('bufer tope=').isNotEmpty, 20);
    expect(lineas('bufer tope=').first, contains('ritmo=1.00'));
    expect(lineas('ritmo '), isEmpty);

    // Atrás dentro de lo guardado, a través de los empalmes.
    final antes = await lee('time-pos');
    await t.runAsync(
        () => mpv.command(['seek', '${antes - 12}', 'absolute']));
    await d.hasta(() => false, 3);
    final despues = await lee('time-pos');
    expect(despues, inInclusiveRange(antes - 13, antes - 5));
    expect(lineas('reapertura n='), isEmpty);
    expect(d.error(), isFalse);
    await d.hasta(() => false, 4);
    expect(await lee('demuxer-cache-duration'), greaterThan(8));

    await d.para();
    await disposePlayerCleanly(t);
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)));
    expect(root.listSync(), isEmpty, reason: 'al cerrar no queda nada');
  }, timeout: const Timeout(Duration(seconds: 150)));
}
