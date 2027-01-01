import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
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

  testWidgets('con el canal YA en pausa no se empieza a grabar (se dice por '
      'qué); y si se pausa mientras arranca, se cierra igual que al pausar',
      (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_pausa2')))!;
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

    // Pausa → Grabar: no arranca, no crea nada y lo dice.
    await t.runAsync(() => state().debugPlayer.pause() as Future<void>);
    await d.hasta(() => state().debugPlayer.state.playing == false, 5);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isFalse);
    expect(dvr.since.value, isNull, reason: 'sin REC');
    expect(find.text('Para grabar, quita antes la pausa.'), findsOneWidget);
    expect(dir.listSync(), isEmpty);
    await d.hasta(() => false, 6); // el aviso se va

    // Se pausa mientras la grabación arranca.
    await t.runAsync(() => state().debugPlayer.play() as Future<void>);
    await d.hasta(() => state().debugPlayer.state.playing == true, 5);
    await d.hasta(() => false, 2);
    final starting = t.runAsync(() async {
      final toggle = state().debugToggleRecording() as Future<void>;
      await state().debugPlayer.pause();
      await toggle;
    });
    await starting;
    // Se dice una de las dos cosas (cuando el archivo ya está cerrado).
    bool told() =>
        find.textContaining('al pausar el canal').evaluate().isNotEmpty ||
        find.text('Para grabar, quita antes la pausa.').evaluate().isNotEmpty;
    await d.hasta(() => !dvr.isRecording && told(), 15);
    expect(dvr.isRecording, isFalse, reason: 'no queda un REC en falso');
    expect(dvr.since.value, isNull);
    expect(find.text('No se pudo grabar este canal'), findsNothing);
    // O no llegó a empezar (ya en pausa), o empezó y se cerró con su motivo.
    final files = dir.listSync().whereType<File>().toList();
    expect(files.where((f) => f.path.endsWith(DvrService.markerSuffix)), isEmpty);
    for (final f in files.where((f) => f.path.endsWith('.ts'))) {
      expect(RecordingCard.read(f.path)!.end, RecordingEnd.paused);
    }
    expect(told(), isTrue,
        reason: 'se dice una de las dos cosas; en pantalla: '
            '${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).toList()} '
            'archivos: ${files.map((f) => f.path.split('/').last).toList()}');
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('parar a mano justo cuando ya se para sola (sin sitio): un solo '
      'aviso, el suyo; nunca «no se pudo grabar»', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_carrera')))!;
    var free = 20 * 1024 * 1024 * 1024;
    DvrService.canMuxOverride = false;
    final every = dvr.watchEvery;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => free)
      ..watchEvery = const Duration(milliseconds: 200);
    addTearDown(() {
      DvrService.canMuxOverride = null;
      dvr
        ..internalDirectory = null
        ..watchEvery = every;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue,
        reason: 'en pantalla: '
            '${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).toList()} '
            'playing=${state().debugPlayer.state.playing}');
    await d.hasta(() => false, 3);

    // Se acaba el sitio; mientras el servicio está cerrando el archivo (el
    // relevo tarda en soltarlo), el usuario pulsa «Parar».
    final gate = Completer<void>();
    final realStop = dvr.relayStop;
    addTearDown(() => dvr.relayStop = realStop);
    dvr.relayStop = (u) async {
      await gate.future;
      return realStop(u);
    };
    free = 500 * 1024 * 1024;
    await d.hasta(() => !dvr.isRecording, 10);
    expect(dvr.isRecording, isFalse, reason: 'ya está parando sola');
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => false, 1);
    expect(find.text('No se pudo grabar este canal'), findsNothing);
    expect(find.text('No hay espacio para grabar.'), findsNothing,
        reason: 'no intenta empezar otra');
    gate.complete();
    final space = find.textContaining('queda poco espacio');
    await d.hasta(() => space.evaluate().isNotEmpty, 10);
    expect(space, findsOneWidget);
    expect(find.text('No se pudo grabar este canal'), findsNothing);
    expect(dvr.isRecording, isFalse);
    expect((await t.runAsync(dvr.list))!.single.card.end, RecordingEnd.space);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
