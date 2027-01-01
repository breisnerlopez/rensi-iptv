import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends ConRafaga {
  _DosCanales(super.tester) : super(rafaga: 12);

  @override
  ContentItem contenido(String base) => liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      [item, liveItem('$base/u/p/2', 'Dos')];
}

// «Empezar cuando haya 8 s» (de fábrica) al ZAPEAR: también se pide en el canal
// siguiente. Este segundo canal no trae ráfaga (va a tiempo real): se espera
// como mucho 6 s, con el indicador de carga a la vista, y se arranca con lo
// que haya llegado.
void main() {
  preparaCortes();

  testWidgets('zapeo a un canal sin ráfaga: espera con «cargando» a la vista, '
      'como mucho 6 s, y arranca con ese colchón', (t) async {
    final d = _DosCanales(t);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    expect(lineas('precarga n=8'), hasLength(1));

    EventBus().emit('player_content_item_index_changed', 1);
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.peticiones > 1, 15);
    var cargando = 0, miradas = 0;
    await d.hasta(() {
      miradas++;
      if (find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
          find.byType(LinearProgressIndicator).evaluate().isNotEmpty ||
          find.textContaining('Preparando').evaluate().isNotEmpty ||
          find.textContaining('Cargando').evaluate().isNotEmpty) {
        cargando++;
      }
      return lineas('precarga n=8').length > 1;
    }, 20);
    final tardo = reloj.elapsedMilliseconds;
    final segunda = lineas('precarga n=8').last;
    await d.hasta(() => false, 3);
    final colchon = await d.lee('demuxer-cache-duration');
    debugPrint('PRECARGA+ZAPEO tardo_ms=$tardo cargando=$cargando/$miradas '
        'colchon=${colchon.toStringAsFixed(1)}\n$segunda');
    expect(lineas('precarga n=8'), hasLength(2), reason: 'una por apertura');
    // Por el plazo o, si en ese rato llegaron, con los 8 s.
    expect(segunda, anyOf(contains('motivo=plazo'), contains('motivo=listo')));
    expect(tardo, lessThan(10000));
    expect(colchon, greaterThan(4.5));
    expect(cargando, greaterThan(miradas ~/ 2),
        reason: 'mientras espera se ve que está cargando');
    expect(await d.lee('speed'), 1.0);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
