import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';
import 'record_back_support.dart';

// «Grabar desde hace N min» de punta a punta: el ajuste encendido, el
// reproductor y el relevo de verdad. Tras un rato viendo el canal, «Grabar»
// pregunta desde cuándo; eligiendo lo ya visto, la grabación dura ese rato
// más lo que se grabe, con UNA conexión al proveedor.
void main() {
  preparaCortes();
  final dvr = DvrService.instance;

  testWidgets('tras un rato viendo el canal, «Grabar» pregunta desde '
      'cuándo; «desde hace 1 min» deja una grabación con lo ya visto, sin otra '
      'conexión', (t) async {
    // El canal de la prueba dura un minuto: se pregunta con 12 s guardados
    // (en la app, con un minuto).
    DvrService.backOffer = const Duration(seconds: 12);
    addTearDown(() => DvrService.backOffer = const Duration(minutes: 1));
    await prepara(t, {'rec_back_minutes': 5});
    final d = Proveedor(t, corte: 120, rafaga: 6);
    await d.abre();
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 5});
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;
    var kept = Duration.zero;
    await d.hasta(() => d.posicion.inSeconds >= 2, 25);

    // Con menos de lo mínimo guardado no se preguntaría.
    kept = (await t.runAsync(
      () => dvr.keptBack((state().contentItem.url as String)),
    ))!;
    expect(DvrService.offersBack(kept), isFalse);

    var seen = false;
    Future<void> look() async {
      final k = await LiveRelay.kept((state().contentItem.url as String));
      kept = k;
      seen = true;
    }

    // Hasta que haya de sobra de lo ya visto.
    final wait = Stopwatch()..start();
    while (kept.inSeconds < 14 && wait.elapsed.inSeconds < 45) {
      await d.hasta(() => false, 2);
      seen = false;
      // Sin esperarlo aquí: contesta mientras `hasta` deja correr el reloj.
      unawaited(look());
      await d.hasta(() => seen, 5);
    }
    expect(
      kept.inSeconds,
      greaterThanOrEqualTo(14),
      reason: 'lo ya visto se guarda mientras se ve',
    );
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1, reason: 'guardarlo no abre otra conexión');

    var done = false;
    // ignore: avoid_dynamic_calls
    (state().debugToggleRecording() as Future<void>).whenComplete(
      () => done = true,
    );
    final ask = find.text('¿Desde cuándo grabar?');
    await d.hasta(() => ask.evaluate().isNotEmpty, 10);
    expect(ask, findsOneWidget);
    expect(find.text('Grabar desde ahora'), findsOneWidget);
    expect(dvr.isRecording, isFalse, reason: 'aún no se ha elegido');
    final back = find.text('Grabar desde hace 1 min');
    expect(back, findsOneWidget);
    await t.tap(back);
    await d.hasta(() => done, 15);
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    // La marca REC cuenta desde lo ya visto.
    expect(
      DateTime.now().difference(dvr.since.value!).inSeconds,
      greaterThanOrEqualTo(12),
    );
    final clock = Stopwatch()..start();
    await d.hasta(() => false, 6);
    final recorded = clock.elapsed;
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();

    final r = (await t.runAsync(dvr.list))!.single;
    expect(r.path, path);
    final card = RecordingCard.read(path)!;
    // ignore: avoid_print
    print(
      'DESDE_HACE guardado_s=${kept.inSeconds} grabado_s='
      '${recorded.inSeconds} dura=${r.duration} bytes=${r.bytes}'
      ' salto=${card.gap} incompleta=${card.partial}'
      ' peticiones=${d.peticiones} max=${d.maxALaVez}',
    );
    expect(
      r.duration!.inSeconds,
      greaterThanOrEqualTo(10 + recorded.inSeconds),
      reason: 'lleva lo ya visto: ${r.duration}',
    );
    expect(r.bytes % 188, 0);
    expect(
      (card.gap, card.partial),
      (false, false),
      reason: 'entró entero: la fila no dice que falte nada',
    );
    expect(find.textContaining('falta un trozo'), findsNothing);
    expect(d.error(), isFalse);
    expect(d.peticiones, 1, reason: 'ni una conexión más');
    expect(d.maxALaVez, 1);
    // Lo ya visto vive en la caché, no entre las grabaciones.
    expect(Directory('${dir.path}/cache/visto').existsSync(), isTrue);
    expect(
      Directory('${dir.path}/recordings')
          .listSync()
          .whereType<Directory>()
          .map((e) => e.path.split('/').last)
          .where((n) => n == 'visto'),
      isEmpty,
    );
    // El registro no lleva rutas.
    for (final line in lineas('relevo')) {
      expect(line, isNot(contains(dir.path)), reason: line);
    }
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
