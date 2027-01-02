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
      [item, liveItem('$base/u/p/2', 'Dos')];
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

// «Guardando…»: tras «Parar», el relevo retiene la conexión de la grabación
// hasta soltar el archivo (hasta un minuto). En ese rato «ya no se graba»,
// pero abrir otro canal sería una segunda conexión sin haber preguntado.
void main() {
  preparaCortes();

  testWidgets('mientras se guarda no se abre otro canal: ni una conexión más '
      'hasta que el relevo suelta', (t) async {
    final dvr = DvrService.instance;
    await _prepara(t, 'grabar_guardando');
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    await d.hasta(() => false, 3);

    // El relevo tarda en soltar (lo dice `isRecording(url)`).
    var busy = true;
    final realBusy = dvr.relayBusy;
    dvr.relayBusy = (_) => busy;
    addTearDown(() => dvr.relayBusy = realBusy);
    // ignore: avoid_dynamic_calls
    var stopped = false;
    // ignore: avoid_dynamic_calls
    (state().debugToggleRecording() as Future<void>)
        .whenComplete(() => stopped = true);
    await d.hasta(() => dvr.saving.value, 10);
    expect(dvr.saving.value, isTrue);
    expect(dvr.isRecording, isFalse, reason: 'ya no «se graba»…');
    expect(dvr.holdsConnection, isTrue, reason: '…pero la conexión sigue');

    EventBus().emit('player_content_item_index_changed', 1);
    final wait = find.text(
        'Espera un momento: se está guardando la grabación anterior.');
    await d.hasta(() => wait.evaluate().isNotEmpty, 10);
    expect(wait, findsOneWidget);
    await d.hasta(() => false, 3);
    expect(d.peticiones, 1, reason: 'guardando, ni una conexión más');
    expect(d.maxALaVez, 1);
    expect(state().contentItem.name, 'Uno', reason: 'sigue en su canal');

    // El relevo suelta: ya se puede cambiar, y sigue siendo una a la vez.
    busy = false;
    await d.hasta(() => !dvr.saving.value && stopped, 20);
    expect(stopped, isTrue);
    await t.pump();
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 1, 25);
    expect(d.peticiones, 2);
    expect(d.maxALaVez, 1);
    expect(File(path).lengthSync() % 188, 0);
    expect(RecordingCard.read(path)!.end, RecordingEnd.stopped);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
