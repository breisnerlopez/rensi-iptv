// Lo que queda de una grabación tras un cierre a la fuerza, y cómo se ve una
// grabación: el archivo recuperado es un TS válido que el libmpv de verdad
// abre por el servidor local (con saltos), y se sabe cuánto dura.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_server.dart';
import 'package:rensi_iptv/services/dvr/ts_info.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const url = 'http://proveedor.example/live/u/p/7.ts';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dvr = DvrService.instance;
  final clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
  late Directory dir;

  setUpAll(() {
    MediaKit.ensureInitialized();
    // El cliente HTTP de verdad: el de las pruebas contesta 400 a todo.
    HttpOverrides.global = null;
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('grab_recupera');
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
  });
  tearDown(() {
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Lo que deja un cierre a la fuerza: el archivo cortado en cualquier byte
  /// (a mitad de un paquete) y su marca de «grabando».
  File killed(String name, int bytes) {
    final f = File('${dir.path}/$name')
      ..writeAsBytesSync(Uint8List.sublistView(clip, 0, bytes));
    File('${f.path}${DvrService.markerSuffix}').writeAsStringSync('');
    return f;
  }

  Future<(Duration, int)> play(String source, {Duration? seek}) async {
    final player = Player();
    final errors = <String>[];
    player.stream.error.listen(errors.add);
    try {
      final mpv = player.platform as NativePlayer;
      await mpv.setProperty('ao', 'null');
      await mpv.setProperty('vo', 'null');
      await mpv.setProperty('vid', 'auto');
      await player.open(Media(source));
      final d = await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
      if (seek != null) {
        await player.seek(seek);
        await player.stream.position
            .firstWhere((p) => p >= seek)
            .timeout(const Duration(seconds: 10));
      }
      expect(errors, isEmpty);
      // Con imagen: el vídeo tiene tamaño.
      final wait = Stopwatch()..start();
      while ((player.state.width ?? 0) == 0 && wait.elapsed.inSeconds < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return (d, player.state.width ?? 0);
    } finally {
      await player.dispose();
    }
  }

  test('la duración sale de los relojes del propio archivo', () async {
    final f = File('${dir.path}/a.ts')..writeAsBytesSync(clip);
    final d = await tsDuration(f.path);
    final (real, _) = await play(f.path);
    expect(d, isNotNull);
    expect((d! - real).inMilliseconds.abs(), lessThan(1500),
        reason: 'reloj $d, reproductor $real');
    // Lo que no es TS, o no tiene relojes: no se sabe.
    final junk = File('${dir.path}/b.ts')..writeAsBytesSync(List.filled(4000, 7));
    expect(await tsDuration(junk.path), isNull);
    expect(await tsDuration('${dir.path}/no_esta.ts'), isNull);
  });

  test('cierre a la fuerza: al volver, el archivo se recorta a paquetes '
      'enteros, se ordena, pierde la marca y sale en la lista con su duración',
      () async {
    final cut = clip.length * 2 ~/ 3 ~/ 188 * 188 + 77; // a mitad de un paquete
    final f = killed('Canal_Uno-20270101-210000.ts', cut);
    // Restos que no son una grabación: vacío, y una marca sin archivo.
    final empty = killed('Canal_Dos-20270101-220000.ts', 0);
    File('${dir.path}/Canal_Tres-20270101-230000.ts${DvrService.markerSuffix}')
        .writeAsStringSync('');
    // Y una grabación que se cerró bien: no se toca.
    final fine = File('${dir.path}/Canal_Cuatro-20270101-200000.ts')
      ..writeAsBytesSync(clip);

    expect(await dvr.recover(), 1);
    expect(f.lengthSync() % 188, 0);
    expect(f.lengthSync(), cut - 77);
    expect(empty.existsSync(), isFalse);
    expect(
        dir.listSync().where((e) => e.path.endsWith(DvrService.markerSuffix)),
        isEmpty);
    expect(fine.readAsBytesSync(), clip);
    // Una segunda pasada no hace nada.
    expect(await dvr.recover(), 0);

    final list = await dvr.list();
    expect(list.map((r) => r.title), ['Canal Uno', 'Canal Cuatro']);
    expect(list.first.duration, isNotNull);
    expect(list.first.duration! > const Duration(seconds: 1), isTrue);
    expect(list.first.duration! < list.last.duration!, isTrue);
    // Queda dicho en su ficha, y la pantalla lo cuenta una vez.
    expect(list.first.card.end, RecordingEnd.killed);
    expect(list.last.card.end, isNull, reason: 'la que no se tocó');
    expect(dvr.recovered.value, 1);
    dvr.recovered.value = 0;

    // Y el reproductor de verdad lo abre, por el servidor local, y salta.
    final server = RecordingServer();
    addTearDown(server.close);
    final address = await server.serve(f.path);
    expect(address, startsWith('http://127.0.0.1:'));
    final (d, width) = await play(address, seek: const Duration(seconds: 1));
    expect(d > const Duration(seconds: 1), isTrue);
    expect(width, greaterThan(0), reason: 'tiene imagen');
  });

  test('dos pasadas a la vez (el arranque y «Grabaciones») ordenan el '
      'archivo UNA vez; y si la marca no se puede borrar, la siguiente no lo '
      'vuelve a recortar', () async {
    final cut = clip.length * 2 ~/ 3 ~/ 188 * 188;
    final f = killed('Canal_Uno-20270101-210000.ts', cut);
    final results = await Future.wait([dvr.recover(), dvr.recover()]);
    expect(results, [1, 1], reason: 'la misma pasada para los dos');
    expect(dvr.recovered.value, 1);
    dvr.recovered.value = 0;
    final once = f.readAsBytesSync();
    // La marca vuelve (como si no se hubiera podido borrar): ya tiene motivo.
    File('${f.path}${DvrService.markerSuffix}').writeAsStringSync('');
    expect(await dvr.recover(), 0);
    expect(f.readAsBytesSync(), once, reason: 'ni un paquete más anulado');
    expect(RecordingCard.read(f.path)!.end, RecordingEnd.killed);
  });

  test('la lista se pinta sin abrir ningún vídeo; las duraciones llegan '
      'después', () async {
    File('${dir.path}/Canal_Uno-20270101-210000.ts').writeAsBytesSync(clip);
    final fast = await dvr.listFast();
    expect(fast.single.duration, isNull);
    final measured = await dvr.measure(fast);
    expect(measured.single.duration, isNotNull);
    // Ya sabida: la siguiente lista rápida la trae.
    expect((await dvr.listFast()).single.duration, measured.single.duration);
  });

  test('la marca dura lo que la grabación: se pone al empezar y se quita al '
      'parar; la que está en marcha no se «recupera»', () async {
    DvrService.canMuxOverride = false;
    addTearDown(() => DvrService.canMuxOverride = null);
    final player = Player();
    addTearDown(player.dispose);
    final realStart = dvr.relayStart, realStop = dvr.relayStop;
    addTearDown(() => dvr
      ..relayStart = realStart
      ..relayStop = realStop);
    late String path;
    dvr
      ..relayStart = (u, p, r) async {
        path = p;
        File(p).writeAsBytesSync(Uint8List.sublistView(clip, 0, 188 * 900));
        return true;
      }
      ..relayStop = (u) async => 188 * 900;
    expect(await dvr.record(player, channelName: 'Canal', relayUrl: url), isNull);
    final marker = File('$path${DvrService.markerSuffix}');
    expect(marker.existsSync(), isTrue);
    expect(await dvr.recover(), 0, reason: 'es la que se está grabando');
    expect(marker.existsSync(), isTrue);
    expect(await dvr.list(), isEmpty, reason: 'aún no está en la lista');
    expect(await dvr.stop(player), path);
    expect(marker.existsSync(), isFalse);
    expect((await dvr.list()).single.path, path);
  });

  test('el servidor local solo da su archivo, y por trozos', () async {
    final f = File('${dir.path}/a.ts')..writeAsBytesSync(clip);
    final server = RecordingServer();
    addTearDown(server.close);
    final address = Uri.parse(await server.serve(f.path));
    final client = HttpClient();
    addTearDown(client.close);
    Future<(int, List<int>, String?)> get(Uri u, [String? range]) async {
      final q = await client.getUrl(u);
      if (range != null) q.headers.set('range', range);
      final a = await q.close();
      final body = await a.fold<List<int>>([], (b, c) => b..addAll(c));
      return (a.statusCode, body, a.headers.value('content-range'));
    }

    final (s1, b1, _) = await get(address);
    expect(s1, 200);
    expect(b1.length, clip.length);
    final (s2, b2, r2) = await get(address, 'bytes=188-375');
    expect(s2, 206);
    expect(b2, clip.sublist(188, 376));
    expect(r2, 'bytes 188-375/${clip.length}');
    final (s3, b3, _) = await get(address, 'bytes=${clip.length - 10}-');
    expect(s3, 206);
    expect(b3, clip.sublist(clip.length - 10));
    final (s4, _, _) = await get(address, 'bytes=${clip.length}-');
    expect(s4, 416);
    // Un número que no cabe en un entero, o un tramo sin números: no existe.
    for (final range in [
      'bytes=99999999999999999999999-',
      'bytes=0-99999999999999999999999',
      'bytes=-',
    ]) {
      final (status, body, _) = await get(address, range);
      expect(status, 416, reason: range);
      expect(body, isEmpty);
    }
    // Otra ruta (sin la clave), u otro archivo: nada.
    final (s5, _, _) = await get(address.replace(path: '/g.ts'));
    expect(s5, 404);
    final (s6, _, _) =
        await get(address.replace(path: '${address.path}/../../etc/passwd'));
    expect(s6, 404);
    await server.close();
    await expectLater(get(address), throwsA(anything));
  });
}
