import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('con la pantalla de error delante nada reabre ni suena por '
      'detrás', (t) async {
    final d = SeCorta(t, luego: HttpStatus.forbidden);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    await d.hasta(() => d.error(), 60);
    expect(d.error(), isTrue);
    await d.hasta(() => false, 3);
    final antes = d.peticiones;
    final parado = d.posicion;
    // Lo que hacía la vuelta de la red con el reproductor parado.
    // ignore: avoid_dynamic_calls
    await t.runAsync(() async =>
        (t.state(find.byType(PlayerWidget)) as dynamic).debugReopen());
    await d.hasta(() => false, 6);
    expect(d.peticiones, antes);
    expect(d.error(), isTrue);
    expect(d.posicion, parado, reason: 'nada avanza por detrás');
    expect(lineas('reapertura descartada'), isNotEmpty);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
