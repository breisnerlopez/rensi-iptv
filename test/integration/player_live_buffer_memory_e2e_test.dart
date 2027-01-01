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
// el directo va a 1,00× con la ráfaga (56 s) y los topes de memoria de siempre
// (lo de delante) más 16 MiB de lo ya visto.
void main() {
  preparaCortes();

  testWidgets('de fábrica sin sitio: la ráfaga en memoria a 1,00×, nada a disco '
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
    final delante = estado['fw-bytes'] as num;
    final total = estado['total-bytes'] as num;
    debugPrint('BUFER+MEMORIA colchon=${colchon.toStringAsFixed(1)} s '
        'delante=$delante total=$total archivo=${estado['file-cache-bytes']} '
        'tope=${await texto('demuxer-max-bytes')}\n'
        '${[...lineas('bufer tope='), ...lineas('bufer nivel')].join('\n')}');
    expect(lineas('ritmo '), isEmpty, reason: 'no hay control de ritmo');
    // `cache-secs` (155) no estira el colchón: en directo no hay más que lo
    // que se va por detrás.
    expect(colchon, inInclusiveRange(53, 57), reason: 'el de la ráfaga');
    for (final l in lineas('bufer tope=')) {
      expect(l, contains('tope=60 ritmo=1.00'));
    }
    expect(total - delante, lessThanOrEqualTo(16 * 1024 * 1024 + 512 * 1024),
        reason: 'lo ya visto, con su tope');
    expect(
        await t.runAsync(() async =>
            root!.listSync(recursive: true).whereType<File>().toList()),
        isEmpty,
        reason: 'nada a disco');
    expect(lineas('aviso_conexion'), isEmpty);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
