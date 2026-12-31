import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

void main() {
  test('lee y cambia propiedades sin las llamadas síncronas de media_kit',
      () async {
    MediaKit.ensureInitialized();
    final player = Player();
    await MpvProperties.write(player, 'cache-pause', 'no');
    expect(await MpvProperties.read(player, 'cache-pause'), 'no');
    await MpvProperties.write(player, 'cache-pause', 'yes');
    expect(await MpvProperties.read(player, 'cache-pause'), 'yes');
    expect(await MpvProperties.read(player, 'no-existe'), '');

    await player.dispose();
    expect(await MpvProperties.read(player, 'cache-pause'), '');
    await MpvProperties.write(player, 'cache-pause', 'no'); // no lanza
  });

  // Con salida directa, getProperty/setProperty congelan la app al abrir varios
  // títulos seguidos. Solo pasa en Android con decodificador real, así que aquí se
  // vigila que nadie las vuelva a usar.
  test('nadie llama a getProperty/setProperty/observeProperty', () {
    // Antes de abrir nada, cuando aún no hay decodificador, no hay riesgo.
    final allowed = {'_tuneForPerformance'};
    final calls = RegExp(r'\.\s*(getProperty|setProperty|observeProperty)\(');
    final found = <String>[];
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      var source = f.readAsStringSync();
      for (final name in allowed) {
        final start = source.indexOf('Future<void> $name() async {');
        if (start < 0) continue;
        source = source.replaceRange(start, source.indexOf('\n  }\n', start), '');
      }
      if (calls.hasMatch(source)) found.add(f.path);
    }
    expect(found, isEmpty, reason: 'usar MpvProperties');
  });
}
