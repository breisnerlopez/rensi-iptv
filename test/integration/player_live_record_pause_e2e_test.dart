import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Pausar mientras se graba por el relevo: el reproductor deja de leer y el
// relevo dejaría de copiar sin decir nada (REC contando en falso, un hueco en
// el archivo). La grabación se cierra en ese momento: guardada, con su aviso y
// con el motivo en su ficha. Con el libmpv de verdad y el relevo de verdad.
void main() {
  preparaCortes();

  testWidgets('pausar grabando cierra la grabación, la guarda y lo dice; '
      'al seguir, se puede grabar otra', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_pausa')))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    addTearDown(() {
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final first = dvr.activePath!;
    await d.hasta(() => false, 4);

    // Pausa (la ficha «Pausa», o el sistema al pulsar INICIO).
    await t.runAsync(() => state().debugPlayer.pause() as Future<void>);
    await d.hasta(() => !dvr.isRecording, 10);
    expect(dvr.isRecording, isFalse, reason: 'no queda un REC en falso');
    expect(dvr.since.value, isNull);
    final notice = find.textContaining('se paró al pausar el canal');
    await d.hasta(() => notice.evaluate().isNotEmpty, 10);
    expect(notice, findsOneWidget);
    final size = File(first).lengthSync();
    expect(size, greaterThan(20 * 1024));
    expect(size % 188, 0);
    expect(RecordingCard.read(first)!.end, RecordingEnd.paused);
    expect(File('$first${DvrService.markerSuffix}').existsSync(), isFalse);

    // En pausa el archivo ya no crece; al seguir, se graba otro.
    await d.hasta(() => false, 3);
    expect(File(first).lengthSync(), size);
    await t.runAsync(() => state().debugPlayer.play() as Future<void>);
    await d.hasta(() => false, 2);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    expect(dvr.activePath, isNot(first));
    await d.hasta(() => false, 3);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    final list = (await t.runAsync(dvr.list))!;
    expect(list, hasLength(2));
    expect(list.first.card.end, RecordingEnd.stopped);
    expect(list.last.card.end, RecordingEnd.paused);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
