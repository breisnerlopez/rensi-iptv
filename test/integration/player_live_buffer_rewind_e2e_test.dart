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
// el índice y no rebaja el objetivo, y el colchón se gana hasta los 60 s.
void main() {
  preparaCortes();

  testWidgets('de fábrica con retroceso: 60 s de colchón en disco, sin que el '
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

    await d.hasta(() => lineas('ritmo 0.96').isNotEmpty, 20);
    expect(lineas('bufer objetivo='), isNotEmpty);
    await d.hasta(() => lineas('ritmo 1.00').isNotEmpty, 240);
    final estado = jsonDecode(await texto('demuxer-cache-state')) as Map;
    final colchon = double.parse(await texto('demuxer-cache-duration'));
    debugPrint('BUFER+RETROCESO colchon=${colchon.toStringAsFixed(1)} s '
        'memoria=${estado['fw-bytes']} archivo=${estado['file-cache-bytes']} '
        'tope=${await texto('demuxer-max-bytes')}\n'
        '${[...lineas('bufer objetivo='), ...lineas('ritmo')].join('\n')}');
    expect(lineas('ritmo 1.00').single, contains('motivo=objetivo'));
    expect(colchon, greaterThanOrEqualTo(59.5));
    expect(estado['file-cache-bytes'] as num, greaterThan(0));
    for (final l in lineas('bufer objetivo=')) {
      expect(l, contains('objetivo=60 efectivo=60'), reason: 'sin rebajar');
    }
    expect(lineas('tope_bytes'), isEmpty);
    expect(lineas('sin_avance'), isEmpty);
    expect(lineas('aviso_conexion'), isEmpty);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
