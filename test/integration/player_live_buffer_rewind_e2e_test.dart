import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// El colchón de fábrica (60 s, sin tocar el ajuste) con el retroceso en directo
// encendido: lo guardado va al archivo en disco, el tope de memoria solo cuenta
// el índice, y el directo va a 1,00× con el colchón que dejó la ráfaga (56 s).
void main() {
  preparaCortes();

  testWidgets('de fábrica con retroceso: la ráfaga entera en disco, a 1,00×, sin que el '
      'tope de memoria lo limite', (t) async {
    final root = await t.runAsync(
        () async => Directory.systemTemp.createTempSync('bufer_retroceso'));
    LiveShiftSession.directoryOverride = () async => root!;
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      if (root!.existsSync()) root.deleteSync(recursive: true);
    });
    await liveShiftLevel.write(1);
    expect(await liveBufferSeconds.readOrNull(), isNull, reason: 'de fábrica');
    final d = ConRafaga(t, rafaga: 56);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final mpv = d.sonido.motor!.platform;
    Future<String> texto(String p) async =>
        // ignore: avoid_dynamic_calls
        await t.runAsync(() async => '${await (mpv as dynamic).getProperty(p)}') ??
        '';
    expect(await texto('cache-on-disk'), 'yes');
    expect(await texto('cache-pause'), 'yes');

    await d.hasta(() => lineas('bufer tope=60').isNotEmpty, 20);
    // Un rato en directo: a 1,00×, con el colchón que dejó la ráfaga.
    final ritmos = <String>{};
    for (var i = 0; i < 10; i++) {
      await d.hasta(() => false, 2);
      ritmos.add(await texto('speed'));
    }
    expect(ritmos, {'1.000000'}, reason: 'nadie toca `speed` en directo');
    final estado = jsonDecode(await texto('demuxer-cache-state')) as Map;
    final colchon = double.parse(await texto('demuxer-cache-duration'));
    debugPrint('BUFER+RETROCESO colchon=${colchon.toStringAsFixed(1)} s '
        'memoria=${estado['fw-bytes']} archivo=${estado['file-cache-bytes']} '
        'tope=${await texto('demuxer-max-bytes')}\n'
        '${[...lineas('bufer tope='), ...lineas('bufer nivel')].join('\n')}');
    expect(lineas('ritmo '), isEmpty, reason: 'no hay control de ritmo');
    expect(colchon, inInclusiveRange(53, 57), reason: 'el de la ráfaga');
    expect(estado['file-cache-bytes'] as num, greaterThan(0));
    for (final l in lineas('bufer tope=')) {
      expect(l, contains('tope=60 ritmo=1.00'));
    }
    expect(lineas('aviso_conexion'), isEmpty);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
