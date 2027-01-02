import 'dart:async';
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

// «Grabar» y cambiar de canal casi a la vez: mientras la grabación arranca
// (se espera a la guía y al relevo) el canal no se mueve. Si no, se acabaría
// grabando un canal mientras se ve otro, sin haber preguntado.
void main() {
  preparaCortes();

  testWidgets('zapear mientras la grabación arranca: se espera; se graba lo '
      'que se ve y la lleva este reproductor', (t) async {
    final dvr = DvrService.instance;
    await _prepara(t, 'grabar_carrera');
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    // El relevo tarda en contestar al «empieza».
    final go = Completer<void>();
    final realStart = dvr.relayStart;
    dvr.relayStart = (u, p, r) async {
      await go.future;
      return realStart(u, p, r);
    };
    addTearDown(() => dvr.relayStart = realStart);
    // ignore: avoid_dynamic_calls
    var started = false;
    // ignore: avoid_dynamic_calls
    (state().debugToggleRecording() as Future<void>)
        .whenComplete(() => started = true);
    await d.hasta(() => false, 1);
    expect(dvr.isRecording, isFalse, reason: 'aún arrancando');

    EventBus().emit('player_content_item_index_changed', 1);
    final wait = find.text('Espera un momento: la grabación está empezando.');
    await d.hasta(() => wait.evaluate().isNotEmpty, 10);
    expect(wait, findsOneWidget);
    expect(state().contentItem.name, 'Uno');
    expect(d.peticiones, 1);

    go.complete();
    await d.hasta(() => dvr.isRecording && started, 20);
    expect(started, isTrue);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    expect(dvr.recordingChannel, 'Uno');
    expect(dvr.activePath, contains('/Uno-'));
    expect(state().contentItem.name, 'Uno', reason: 'se graba lo que se ve');
    expect(dvr.presenter.value, isNotNull,
        reason: 'la enseña y la para este reproductor');
    expect(RecordingCard.read(dvr.activePath!)!.channel, 'Uno',
        reason: 'la ficha es del canal que se graba');
    expect(d.maxALaVez, 1);

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
