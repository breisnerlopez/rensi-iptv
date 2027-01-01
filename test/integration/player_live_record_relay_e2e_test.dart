import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_server.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// «Grabar» de punta a punta con el libmpv de verdad y SIN muxers (como el de
// Android): el reproductor entero viendo un canal por el relevo local, con un
// proveedor que cierra cada 8 s. Se graba mientras se ve, pasan dos cortes, se
// para, y el archivo se abre y dura lo que se grabó.
void main() {
  preparaCortes();

  testWidgets('ver y grabar a la vez con dos cortes del proveedor: el archivo '
      'se abre y dura lo grabado', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_e2e')))!;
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
    expect(state().debugCanRecord, isTrue,
        reason: 'el canal va por el relevo: se ofrece');

    // Empieza (lo mismo que la ficha «Grabar»).
    final cuts = d.peticiones;
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    expect(dvr.engine, DvrEngine.relay);
    final path = dvr.activePath!;
    expect(path, startsWith('${dir.path}/Canal-'));
    final clock = Stopwatch()..start();

    // Dos cortes del proveedor mientras se ve y se graba.
    var before = d.posicion, back = Duration.zero;
    await d.hasta(() {
      final now = d.posicion;
      if (now < before && before - now > back) back = before - now;
      before = now;
      return d.peticiones >= cuts + 2 && clock.elapsed.inSeconds >= 20;
    }, 45);
    expect(d.peticiones, greaterThanOrEqualTo(cuts + 2));
    expect(dvr.isRecording, isTrue, reason: 'un corte no para la grabación');
    // Ni se toma por una pausa: al reconectar el reproductor no «pausa».
    expect(find.textContaining('al pausar el canal'), findsNothing);
    expect(RecordingCard.read(path)!.end, isNull);
    expect(back, Duration.zero, reason: 'la imagen no vuelve atrás');
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('relevo grabación fin'), isEmpty);
    final seen = d.posicion;

    // Para.
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    final recorded = clock.elapsed;
    await t.pump();
    expect(dvr.isRecording, isFalse);
    final file = File(path);
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), greaterThan(100 * 1024));
    expect(file.lengthSync() % 188, 0, reason: 'paquetes TS enteros');
    // El canal sigue viéndose después de parar.
    await d.hasta(() => d.posicion > seen + const Duration(seconds: 2), 10);
    expect(d.posicion, greaterThan(seen + const Duration(seconds: 2)));
    expect(d.error(), isFalse);
    final list = (await t.runAsync(dvr.list))!;
    expect(list.single.title, 'Canal');
    expect(list.single.path, path);

    // El archivo se abre y dura lo que se grabó.
    final (duration, reached, problems) = (await t.runAsync(() async {
      final player = Player(
          configuration:
              const PlayerConfiguration(logLevel: MPVLogLevel.warn));
      final problems = <String>[];
      // Errores del reproductor y cualquier queja del decodificador de vídeo
      // (un principio o un final a medias, un empalme mal cosido).
      player.stream.log.listen((l) {
        if (l.level == 'error' || l.prefix.contains('ffmpeg/')) {
          problems.add('${l.prefix}: ${l.text.trim()}');
        }
      });
      final mpv = player.platform as NativePlayer;
      await mpv.setProperty('ao', 'null');
      await mpv.setProperty('vo', 'null');
      await mpv.setProperty('cache-on-disk', 'no');
      await player.open(Media(path), play: true);
      final wait = Stopwatch()..start();
      while (player.state.duration == Duration.zero &&
          wait.elapsed.inSeconds < 10) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final duration = player.state.duration;
      // De principio a fin, deprisa.
      await player.setRate(8);
      var reached = Duration.zero;
      while (!player.state.completed && wait.elapsed.inSeconds < 25) {
        if (player.state.position > reached) reached = player.state.position;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final completed = player.state.completed;
      await player.dispose();
      return (duration, completed ? duration : reached, problems);
    }))!;
    // ignore: avoid_print
    print('GRABADO ${recorded.inMilliseconds} ms · archivo '
        '${duration.inMilliseconds} ms · ${file.lengthSync()} bytes · '
        'conexiones ${d.peticiones - cuts + 1}');
    expect(duration.inMilliseconds,
        inInclusiveRange(recorded.inMilliseconds - 3000,
            recorded.inMilliseconds + 3000),
        reason: 'dura lo grabado, con dos empalmes dentro');
    expect(reached, duration, reason: 'se reproduce entero');
    expect(problems, isEmpty);

    // Salir grabando no la corta: se para aparte, sin reproductor.
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final second = dvr.activePath!;
    await d.hasta(() => false, 4);
    await disposePlayerCleanly(t);
    expect(dvr.isRecording, isTrue, reason: 'salir ya no cierra la grabación');
    expect(await t.runAsync(() => dvr.stop(null)), second);
    await d.para();
    expect(dvr.isRecording, isFalse);
    expect(File(second).existsSync(), isTrue);
    expect(File(second).lengthSync() % 188, 0);
    final shown = (await t.runAsync(dvr.list))!;
    expect(shown, hasLength(2));
    // «Grabaciones»: cada una con su duración, sin marcas de «grabando».
    expect(shown.last.path, path);
    expect(shown.last.duration, isNotNull);
    expect(
        (shown.last.duration! - duration).inMilliseconds.abs(), lessThan(1500),
        reason: 'la duración de la lista es la del archivo');
    expect(shown.first.duration, isNotNull);
    // (La segunda se está acabando de cerrar: salir no espera más de 3 s.)
    Iterable<FileSystemEntity> markers() =>
        dir.listSync().where((e) => e.path.endsWith(DvrService.markerSuffix));
    final closing = Stopwatch()..start();
    while (markers().isNotEmpty && closing.elapsed.inSeconds < 8) {
      await pumpReal(t, cycles: 1, ms: 100);
    }
    expect(markers(), isEmpty);
    // Y se ve como la abre la app: por el servidor local.
    final served = (await t.runAsync(() async {
      final server = RecordingServer();
      final player = Player();
      try {
        final mpv = player.platform as NativePlayer;
        await mpv.setProperty('ao', 'null');
        await mpv.setProperty('vo', 'null');
        await player.open(Media(await server.serve(path)), play: true);
        final wait = Stopwatch()..start();
        while (player.state.duration == Duration.zero &&
            wait.elapsed.inSeconds < 10) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final total = player.state.duration;
        // Un salto hacia el final: el servidor da trozos.
        await player.seek(total - const Duration(seconds: 3));
        while (!player.state.completed && wait.elapsed.inSeconds < 20) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        return (total, player.state.completed);
      } finally {
        await player.dispose();
        await server.close();
      }
    }))!;
    expect((served.$1 - duration).inMilliseconds.abs(), lessThan(1500));
    expect(served.$2, isTrue, reason: 'llega al final tras el salto');
    await t.pump(const Duration(seconds: 6)); // temporizadores del cierre
  }, timeout: const Timeout(Duration(seconds: 200)));
}
