import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// De fábrica (retroceso de 15 min + colchón de 60 s) en un aparato SIN SITIO
// en el almacenamiento: el retroceso se queda en memoria, nada va a disco, y
// el colchón se gana igual hasta los 60 s con los topes de memoria de siempre
// (lo de delante) más 16 MiB de lo ya visto.
void main() {
  preparaCortes();

  testWidgets('de fábrica sin sitio: 60 s de colchón en memoria, nada a disco '
      'y lo ya visto con su tope', (t) async {
    final root = await t.runAsync(
        () async => Directory.systemTemp.createTempSync('bufer_memoria'));
    LiveShiftSession.directoryOverride = () async => root!;
    LiveShiftSession.freeSpaceOverride = (_) async => 1024 * 1024 * 1024;
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      LiveShiftSession.freeSpaceOverride = null;
      liveShiftLimit.value = null;
      if (root!.existsSync()) root.deleteSync(recursive: true);
    });
    expect(await liveShiftLevel.readOrNull(), isNull, reason: 'de fábrica');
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
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    expect(await texto('cache-on-disk'), 'no');
    expect(await texto('cache-pause'), 'yes');
    expect(await texto('demuxer-max-back-bytes'), '${16 * 1024 * 1024}');
    expect(await texto('demuxer-donate-buffer'), 'no');
    expect(await texto('cache-secs'), '155.000000');

    await d.hasta(() => lineas('ritmo 0.96').isNotEmpty, 20);
    await d.hasta(() => lineas('ritmo 1.00').isNotEmpty, 240);
    final estado = jsonDecode(await texto('demuxer-cache-state')) as Map;
    final colchon = double.parse(await texto('demuxer-cache-duration'));
    final delante = estado['fw-bytes'] as num;
    final total = estado['total-bytes'] as num;
    debugPrint('BUFER+MEMORIA colchon=${colchon.toStringAsFixed(1)} s '
        'delante=$delante total=$total archivo=${estado['file-cache-bytes']} '
        'tope=${await texto('demuxer-max-bytes')}\n'
        '${[...lineas('bufer objetivo='), ...lineas('ritmo')].join('\n')}');
    expect(lineas('ritmo 1.00').single, contains('motivo=objetivo'));
    // `cache-secs` (155) no estira el colchón: en directo no hay más que lo
    // que se va por detrás, y el objetivo sigue siendo 60.
    expect(colchon, inInclusiveRange(59.5, 63));
    for (final l in lineas('bufer objetivo=')) {
      expect(l, contains('objetivo=60 efectivo=60'), reason: 'sin rebajar');
    }
    expect(total - delante, lessThanOrEqualTo(16 * 1024 * 1024 + 512 * 1024),
        reason: 'lo ya visto, con su tope');
    expect(
        await t.runAsync(() async =>
            root!.listSync(recursive: true).whereType<File>().toList()),
        isEmpty,
        reason: 'nada a disco');
    expect(lineas('tope_bytes'), isEmpty);
    expect(lineas('sin_avance'), isEmpty);
    expect(lineas('sin_progreso'), isEmpty);
    expect(lineas('aviso_conexion'), isEmpty);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
