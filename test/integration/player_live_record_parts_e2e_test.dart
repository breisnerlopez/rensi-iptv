import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_server.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Grabar en una unidad externa con el relevo de verdad y un tope por archivo
// pequeño (en la TV es 3,9 GB): la grabación sale en varias partes, es UNA en
// «Grabaciones», y se ve de un tirón.
void main() {
  preparaCortes();

  testWidgets('una grabación larga en una unidad externa: varias partes, una '
      'sola grabación, y se reproduce entera sin salto', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_partes')))!;
    final usb = Directory('${dir.path}/usb/recordings');
    DvrService.canMuxOverride = false;
    final realPart = dvr.partBytes, realMin = LiveRelay.minPartBytes;
    const tope = 100000;
    LiveRelay.minPartBytes = tope;
    dvr
      ..partBytes = tope
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    addTearDown(() {
      LiveRelay.minPartBytes = realMin;
      DvrService.canMuxOverride = null;
      dvr
        ..partBytes = realPart
        ..internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = Proveedor(t, corte: 120, rafaga: 6);
    await d.abre();
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    await d.hasta(() => d.posicion.inSeconds >= 2, 25);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    expect(path, startsWith(usb.path));
    expect(dvr.relayPartBytes, tope);
    final clock = Stopwatch()..start();
    await d.hasta(() => Recording.partsOf(path).length >= 2, 50);
    expect(Recording.partsOf(path).length, greaterThanOrEqualTo(2),
        reason: 'ha seguido en otros archivos');
    expect(dvr.isRecording, isTrue, reason: 'cambiar de archivo no la corta');
    expect(find.textContaining('tamaño máximo'), findsNothing);
    await d.hasta(() => false, 3);
    final recorded = clock.elapsed;
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();

    final r = (await t.runAsync(dvr.list))!.single;
    expect(r.parts.length, greaterThanOrEqualTo(2));
    expect(r.card.end, RecordingEnd.stopped);
    var total = 0;
    for (final f in r.files) {
      final length = File(f).lengthSync();
      expect(length % 188, 0, reason: f);
      expect(length, lessThanOrEqualTo(tope), reason: 'ninguna pasa del tope');
      expect(length, greaterThan(0));
      total += length;
    }
    expect(r.bytes, total);
    // Dura lo grabado (lo de todas las partes), no lo de la primera.
    expect((r.duration! - recorded).inSeconds.abs(), lessThanOrEqualTo(8),
        reason: 'grabado ${recorded.inSeconds} s, dice ${r.duration}');
    expect(d.maxALaVez, 1, reason: 'cambiar de archivo no abre otra conexión');
    // El registro cuenta el cambio de archivo, sin la ruta de ninguno.
    final logged = lineas('relevo grabación parte');
    expect(logged, isNotEmpty);
    for (final line in logged) {
      expect(line, isNot(contains(usb.path)), reason: line);
      expect(line, isNot(contains('siguiente')), reason: line);
      expect(line, isNot(contains('.ts')), reason: line);
    }
    await d.para();
    await disposePlayerCleanly(t);

    // Se ve como la abre la app: todas las partes seguidas por el servidor.
    final served = (await t.runAsync(() async {
      final server = RecordingServer();
      final player = Player();
      try {
        final mpv = player.platform as NativePlayer;
        await mpv.setProperty('ao', 'null');
        await mpv.setProperty('vo', 'null');
        await player.open(Media(await server.serveAll(r.files)), play: true);
        final wait = Stopwatch()..start();
        while (player.state.duration == Duration.zero &&
            wait.elapsed.inSeconds < 10) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final whole = player.state.duration;
        // Se deja correr por el cambio de la primera parte a la segunda.
        var last = Duration.zero, stuck = 0, back = false;
        while (!player.state.completed && wait.elapsed.inSeconds < 90) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          final now = player.state.position;
          if (now + const Duration(seconds: 1) < last) back = true;
          stuck = now == last ? stuck + 1 : 0;
          if (stuck > 24) break; // 6 s parado: un salto que no se pasa
          last = now;
        }
        return (whole, player.state.completed, last, back);
      } finally {
        await player.dispose();
        await server.close();
      }
    }))!;
    expect((served.$1 - r.duration!).inMilliseconds.abs(), lessThan(2000),
        reason: 'el reproductor ve un solo vídeo de la duración entera');
    expect(served.$2, isTrue, reason: 'llega al final pasando por las uniones');
    expect(served.$4, isFalse, reason: 'el reloj no vuelve atrás en la unión');
    await t.pump(const Duration(seconds: 6));
  }, timeout: const Timeout(Duration(seconds: 240)));
}
