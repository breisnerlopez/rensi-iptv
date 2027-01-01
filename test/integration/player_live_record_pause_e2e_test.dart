import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Pausar mientras se graba por el relevo: la grabación NO depende de quien
// mira (`keepAlive`). El reproductor deja de leer, el relevo lo suelta y sigue
// copiando del proveedor por la misma conexión; al seguir, el reproductor se
// reengancha sin abrir otra. Con el libmpv de verdad y el relevo de verdad.
void main() {
  preparaCortes();

  Future<Directory> prepara(WidgetTester t, String name) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync(name)))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    addTearDown(() {
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return dir;
  }

  testWidgets('pausar grabando NO corta la grabación: el archivo sigue '
      'creciendo, con una sola conexión, y al seguir no se abre otra',
      (t) async {
    final dvr = DvrService.instance;
    await prepara(t, 'grabar_pausa');
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    await d.hasta(() => false, 3);

    // Pausa (la ficha «Pausa», o el sistema al pulsar INICIO).
    await t.runAsync(() => state().debugPlayer.pause() as Future<void>);
    await d.hasta(() => false, 2);
    final paused = File(path).lengthSync();
    await d.hasta(() => false, 8);
    expect(dvr.isRecording, isTrue, reason: 'la pausa no la cierra');
    expect(dvr.since.value, isNotNull, reason: 'REC sigue, y es verdad');
    expect(File(path).lengthSync(), greaterThan(paused + 20 * 1024),
        reason: 'en pausa el archivo sigue creciendo');
    expect(find.textContaining('al pausar el canal'), findsNothing);
    expect(d.maxALaVez, 1, reason: 'nunca dos conexiones con el proveedor');

    // Al seguir: se ve, se sigue grabando, y sin conexión nueva de más.
    await t.runAsync(() => state().debugPlayer.play() as Future<void>);
    await d.hasta(() => false, 4);
    expect(dvr.isRecording, isTrue);
    expect(d.maxALaVez, 1);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    final list = (await t.runAsync(dvr.list))!;
    expect(list.single.card.end, RecordingEnd.stopped);
    expect(File(path).lengthSync() % 188, 0);
    // Dura lo grabado, pausa incluida (unos 17 s).
    expect(list.single.duration!.inSeconds, greaterThanOrEqualTo(12));
    expect(d.maxALaVez, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));

  testWidgets('con el canal YA en pausa también se puede grabar: graba el '
      'directo aunque la imagen esté parada', (t) async {
    final dvr = DvrService.instance;
    await prepara(t, 'grabar_pausa2');
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugPlayer.pause() as Future<void>);
    await d.hasta(() => state().debugPlayer.state.playing == false, 5);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    expect(find.text('Para grabar, quita antes la pausa.'), findsNothing);
    final path = dvr.activePath!;
    await d.hasta(() => false, 8);
    expect(File(path).existsSync(), isTrue);
    final size = File(path).lengthSync();
    expect(size, greaterThan(20 * 1024), reason: 'no es un REC en falso');
    await d.hasta(() => false, 3);
    expect(File(path).lengthSync(), greaterThan(size));
    expect(d.maxALaVez, 1);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    expect((await t.runAsync(dvr.list))!.single.card.end, RecordingEnd.stopped);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));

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
