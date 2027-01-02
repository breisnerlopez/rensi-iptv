import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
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

// Salir del reproductor grabando: la grabación sigue sin él, por la misma
// conexión. Ni se cierra ni se abre otra.
void main() {
  preparaCortes();

  testWidgets('salir del reproductor no corta la grabación: sigue creciendo '
      'con una sola conexión, y se para sin reproductor', (t) async {
    final dvr = DvrService.instance;
    await _prepara(t, 'grabar_salir');
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    await d.hasta(() => false, 3);

    await disposePlayerCleanly(t);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(dvr.isRecording, isTrue, reason: 'salir no la cierra');
    expect(dvr.presenter.value, isNull);
    expect(dvr.since.value, isNotNull, reason: 'la marca global tiene qué pintar');
    final size = File(path).lengthSync();
    await d.hasta(() => false, 6);
    expect(File(path).lengthSync(), greaterThan(size + 20 * 1024),
        reason: 'sin reproductor el archivo sigue creciendo');
    expect(d.aLaVez, 1);
    expect(d.maxALaVez, 1);
    expect(d.peticiones, 1);

    final saved = await t.runAsync(() => dvr.stop(null));
    expect(saved, path);
    await d.hasta(() => d.aLaVez == 0, 10);
    expect(d.aLaVez, 0, reason: 'al parar se suelta la conexión');
    final list = (await t.runAsync(dvr.list))!;
    expect(list.single.card.end, RecordingEnd.stopped);
    expect(File(path).lengthSync() % 188, 0);
    expect(list.single.duration!.inSeconds, greaterThanOrEqualTo(8));
    await d.para();
  }, timeout: const Timeout(Duration(seconds: 150)));
}
