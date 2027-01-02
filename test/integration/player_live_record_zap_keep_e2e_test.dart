import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends Proveedor {
  _DosCanales(super.tester) : super(corte: 120, rafaga: 6);

  @override
  ContentItem contenido(String base) => liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      [item, liveItem('$base/u/p/2', 'Dos'), liveItem('$base/u/p/3', 'Tres')];
}

Future<Directory> _prepara(WidgetTester t, String name) async {
  final dvr = DvrService.instance;
  final dir =
      (await t.runAsync(() async => Directory.systemTemp.createTempSync(name)))!;
  DvrService.canMuxOverride = false;
  dvr
    ..internalDirectory = (() async => dir)
    ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
  final realMax = RecordingSwitchPlan.maxOf;
  addTearDown(() {
    RecordingSwitchPlan.maxOf = realMax;
    DvrService.canMuxOverride = null;
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

// «Seguir grabando» al zapear, con una cuenta de 3 conexiones: el canal que se
// graba sigue por su conexión y el nuevo abre la segunda. Nunca una tercera.
// Al volver al canal que se graba no se abre ninguna: el relevo lo da.
void main() {
  preparaCortes();

  testWidgets('seguir grabando y cambiar: 2 conexiones y ni una más; la '
      'grabación no se corta; volver a su canal no abre otra', (t) async {
    final dvr = DvrService.instance;
    await _prepara(t, 'grabar_zap_sigue');
    RecordingSwitchPlan.maxOf = (_) async => 3;
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    expect(dvr.presenter.value, isNotNull, reason: 'la enseña el reproductor');
    final path = dvr.activePath!;
    await d.hasta(() => false, 3);

    final question = find.text('Estás grabando Uno.');
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => question.evaluate().isNotEmpty, 10);
    final keep = find.text('Seguir grabando (usa 2 de tus 3 conexiones)');
    expect(keep, findsOneWidget);
    expect(d.peticiones, 1, reason: 'la segunda no se abre sin preguntar');
    await t.tap(keep);
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 1, 25);
    expect(d.peticiones, 2);
    expect(dvr.isRecording, isTrue, reason: 'sigue grabando Uno');
    expect(dvr.activePath, path);
    expect(dvr.presenter.value, isNull,
        reason: 'ya no es lo que se ve: la enseña la marca global');
    final size = File(path).lengthSync();
    await d.hasta(() => false, 5);
    expect(File(path).lengthSync(), greaterThan(size + 20 * 1024),
        reason: 'el archivo sigue creciendo viendo el otro canal');
    expect(d.maxALaVez, 2, reason: 'ver + grabar: dos, y ni una más');

    // A un tercer canal: sustituye la conexión de ver, no añade ninguna. Ya
    // se contestó «Seguir grabando»: no vuelve a preguntar.
    EventBus().emit('player_content_item_index_changed', 2);
    await d.hasta(() => d.peticiones >= 3 && d.posicion.inSeconds >= 1, 25);
    expect(question, findsNothing, reason: 'no añade conexión: no pregunta');
    expect(d.peticiones, 3);
    expect(dvr.isRecording, isTrue);
    await d.hasta(() => false, 3);
    expect(d.maxALaVez, 2, reason: 'siguen siendo dos');

    // Pero si el hueco cambia (una descarga más), sí se pregunta otra vez.
    final realOthers = RecordingSwitchPlan.others;
    RecordingSwitchPlan.others = () async => 1;
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => question.evaluate().isNotEmpty, 10);
    expect(find.text('Seguir grabando (usa 3 de tus 3 conexiones)'),
        findsOneWidget);
    await t.tap(find.text('Quedarme aquí'));
    await d.hasta(() => question.evaluate().isEmpty, 5);
    RecordingSwitchPlan.others = realOthers;
    expect(d.peticiones, 3);

    // De vuelta al canal que se graba: no pregunta (no hay conexión nueva).
    EventBus().emit('player_content_item_index_changed', 0);
    await d.hasta(() => dvr.presenter.value != null, 10);
    expect(question, findsNothing);
    await d.hasta(() => d.aLaVez == 1, 15);
    await d.hasta(() => false, 4);
    expect(d.peticiones, 3, reason: 'volver no abre otra conexión');
    expect(d.maxALaVez, 2);
    expect(dvr.isRecording, isTrue);

    // Y se para desde aquí, como siempre.
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    final list = (await t.runAsync(dvr.list))!;
    expect(list.single.title, 'Uno');
    expect(list.single.card.end, RecordingEnd.stopped);
    expect(File(path).lengthSync() % 188, 0);
    expect(list.single.duration!.inSeconds, greaterThanOrEqualTo(12),
        reason: 'de una pieza: lo grabado viendo el otro canal está');
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 180)));
}
