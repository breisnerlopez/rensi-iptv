// Una grabación larga en una unidad FAT32 va en varios archivos (`a.ts`,
// `a.part002.ts`…): en «Grabaciones» es UNA fila, se borra entera, se recupera
// entera y se sirve al reproductor como un solo vídeo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_server.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final dvr = DvrService.instance;
  late Directory dir;
  const first = 'La_1-20270101-210000.ts';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('partes');
    dvr.internalDirectory = () async => dir;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File put(String name, int bytes, [int fill = 0x47]) =>
      File('${dir.path}/$name')..writeAsBytesSync(List.filled(bytes, fill));

  test('los nombres: qué es una parte y de quién', () {
    expect(Recording.firstOf('/x/a.part002.ts'), '/x/a.ts');
    expect(Recording.firstOf('/x/a.part017.ts'), '/x/a.ts');
    expect(Recording.firstOf('/x/a.ts'), isNull);
    expect(Recording.firstOf('/x/a.part2.ts'), isNull);
    expect(Recording.firstOf('/x/departamento.ts'), isNull);
  });

  test('tres archivos, una fila: el tamaño es el de todos, en orden; las '
      'partes no salen sueltas', () async {
    put(first, 188 * 10);
    put('La_1-20270101-210000.part003.ts', 188 * 30);
    put('La_1-20270101-210000.part002.ts', 188 * 20);
    put('Otro-20270101-200000.ts', 188 * 5);
    final list = await dvr.listFast();
    expect(list.map((r) => r.title), ['La 1', 'Otro']);
    final r = list.first;
    expect(r.bytes, 188 * 60);
    expect(r.parts.map((p) => p.split('/').last), [
      'La_1-20270101-210000.part002.ts',
      'La_1-20270101-210000.part003.ts',
    ]);
    expect(r.files.first, endsWith(first));
    expect(list.last.parts, isEmpty);
  });

  test('un hueco en la numeración corta la cadena: lo de después no sigue a '
      'lo anterior', () async {
    put(first, 188 * 10);
    put('La_1-20270101-210000.part003.ts', 188 * 30);
    final r = (await dvr.listFast()).single;
    expect(r.parts, isEmpty);
    expect(r.bytes, 188 * 10);
  });

  test('borrar la grabación borra todas sus partes y su ficha', () async {
    final f = put(first, 188 * 10);
    put('La_1-20270101-210000.part002.ts', 188 * 20);
    put('La_1-20270101-210000.part003.ts', 188 * 30);
    const RecordingCard(channel: 'La 1').write(f.path);
    put('Otro-20270101-200000.ts', 188 * 5);
    final r = (await dvr.listFast()).first;
    expect(await dvr.delete(r), isTrue);
    expect(dir.listSync().map((e) => e.path.split('/').last),
        ['Otro-20270101-200000.ts']);
  });

  test('tras un cierre a la fuerza: la última parte se recorta a paquetes '
      'enteros, una parte vacía se quita, y sigue siendo una grabación',
      () async {
    final f = put(first, 188 * 100);
    put('La_1-20270101-210000.part002.ts', 188 * 50);
    final last = put('La_1-20270101-210000.part003.ts', 188 * 40 + 77);
    final empty = put('La_1-20270101-210000.part004.ts', 100);
    File('${f.path}${DvrService.markerSuffix}').writeAsStringSync('');
    expect(await dvr.recover(), 1);
    expect(empty.existsSync(), isFalse);
    expect(last.lengthSync(), 188 * 40);
    final r = (await dvr.listFast()).single;
    expect(r.parts, hasLength(2));
    expect(r.card.end, RecordingEnd.killed);
    expect(r.bytes % 188, 0);
    expect(File('${f.path}${DvrService.markerSuffix}').existsSync(), isFalse);
  });

  group('con el relevo', () {
    late Player player;
    const url = 'http://proveedor.example/live/u/p/7.ts';
    final realStart = dvr.relayStart, realStop = dvr.relayStop;
    final realBusy = dvr.relayBusy, realFree = dvr.freeSpace;
    final told = <(DvrProblem, String?)>[];
    setUpAll(MediaKit.ensureInitialized);
    setUp(() {
      player = Player();
      told.clear();
      DvrService.canMuxOverride = false;
      dvr
        ..freeSpace = ((_) async => 50 * 1024 * 1024 * 1024)
        ..relayStart = ((u, p, r) async {
          File(p).writeAsBytesSync(List.filled(188 * 10, 0x47));
          return true;
        })
        ..relayStop = ((_) async => 188 * 10)
        ..relayBusy = ((_) => false)
        ..onStopped = ((p, s) => told.add((p, s)));
    });
    tearDown(() async {
      if (dvr.isRecording) await dvr.stop(null);
      DvrService.canMuxOverride = null;
      dvr
        ..relayStart = realStart
        ..relayStop = realStop
        ..relayBusy = realBusy
        ..freeSpace = realFree
        ..onStopped = null;
      await player.dispose();
    });

    test('en la memoria del aparato no se parte; en una unidad externa se '
        'pide al relevo un tope por debajo de 4 GB', () async {
      expect(await dvr.record(player, channelName: 'C', relayUrl: url), isNull);
      expect(dvr.relayPartBytes, 0);
      await dvr.stop(null);
      final usb = Directory('${dir.path}/usb/recordings');
      SharedPreferences.setMockInitialValues({'rec_location': usb.path});
      expect(await dvr.record(player, channelName: 'C', relayUrl: url), isNull);
      expect(dvr.relayPartBytes, greaterThan(3 * 1024 * 1024 * 1024));
      expect(dvr.relayPartBytes, lessThan(DvrService.fatFileLimit));
      await dvr.stop(null);
    });

    test('«caben unas»: en una unidad externa ya no se acota a 4 GB (sigue en '
        'otra parte)', () async {
      final usb = Directory('${dir.path}/usb/recordings');
      SharedPreferences.setMockInitialValues(
          {'rec_location': usb.path, 'rec_max_minutes': 0});
      final fits = await dvr.fits(bytesPerSecond: 1024 * 1024);
      // 50 GB libres a 1 MB/s: más de 13 h; con el tope de 4 GB serían 68 min.
      expect(fits!.inMinutes, greaterThan(600));
    });

    test('mientras se graba, lo que ocupa cuenta todas las partes; y la fila '
        'no sale en la lista hasta que acaba', () async {
      await dvr.record(player, channelName: 'Canal', relayUrl: url);
      final path = dvr.activePath!;
      final dot = path.lastIndexOf('.');
      File('${path.substring(0, dot)}.part002.ts')
          .writeAsBytesSync(List.filled(188 * 20, 0x47));
      expect(dvr.activeBytes, 188 * 30);
      expect(await dvr.listFast(), isEmpty);
      await dvr.stop(null);
      final r = (await dvr.listFast()).single;
      expect(r.parts, hasLength(1));
      expect(r.bytes, 188 * 30);
    });

    test('el relevo avisa del fin nombrando la parte por la que iba: es de '
        'esta grabación; una parte abierta y vacía no cuenta', () async {
      await dvr.record(player, channelName: 'Canal', relayUrl: url);
      final path = dvr.activePath!;
      final dot = path.lastIndexOf('.');
      final second = '${path.substring(0, dot)}.part002.ts';
      final third = File('${path.substring(0, dot)}.part003.ts')
        ..writeAsBytesSync(const []);
      File(second).writeAsBytesSync(List.filled(188 * 20, 0x47));
      // De otra grabación: no es de esta.
      dvr.relayEvent('grabación fin', {
        'motivo': 'proveedor',
        'url': url,
        'path': '${dir.path}/Otra-20270101-100000.part002.ts',
      });
      expect(dvr.isRecording, isTrue);
      dvr.relayEvent('grabación fin',
          {'motivo': 'proveedor', 'url': url, 'path': second, 'bytes': 0});
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(dvr.isRecording, isFalse);
      expect(told.single, (DvrProblem.provider, path));
      expect(third.existsSync(), isFalse);
      final r = (await dvr.listFast()).single;
      expect(r.parts, [second]);
      expect(r.card.end, RecordingEnd.provider);
    });
  });

  group('servidor', () {
    late HttpClient http;
    setUp(() => http = HttpClient());
    tearDown(() => http.close(force: true));

    Future<(int, List<int>, String?)> get(String url, [String? range]) async {
      final req = await http.getUrl(Uri.parse(url));
      if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
      final res = await req.close();
      final body = <int>[];
      await for (final chunk in res) {
        body.addAll(chunk);
      }
      return (
        res.statusCode,
        body,
        res.headers.value(HttpHeaders.contentRangeHeader)
      );
    }

    test('las partes se sirven seguidas, como un solo vídeo, con saltos que '
        'cruzan de una a otra', () async {
      final a = put('a.ts', 1000, 1), b = put('a.part002.ts', 500, 2);
      final c = put('a.part003.ts', 300, 3);
      final server = RecordingServer();
      addTearDown(server.close);
      final url = await server.serveAll([a.path, b.path, c.path]);

      final all = await get(url);
      expect(all.$1, 200);
      expect(all.$2, [
        ...List.filled(1000, 1),
        ...List.filled(500, 2),
        ...List.filled(300, 3),
      ]);

      // Cruza de la primera a la segunda.
      final cross = await get(url, 'bytes=990-1009');
      expect(cross.$1, 206);
      expect(cross.$3, 'bytes 990-1009/1800');
      expect(cross.$2, [...List.filled(10, 1), ...List.filled(10, 2)]);

      // Cruza las tres.
      final three = await get(url, 'bytes=999-1500');
      expect(three.$2.length, 502);
      expect(three.$2.first, 1);
      expect(three.$2[1], 2);
      expect(three.$2.last, 3);

      // Solo la última, y el final pedido por la cola.
      expect((await get(url, 'bytes=1600-')).$2, List.filled(200, 3));
      final tail = await get(url, 'bytes=-400');
      expect(tail.$3, 'bytes 1400-1799/1800');
      expect(tail.$2, [...List.filled(100, 2), ...List.filled(300, 3)]);

      // Fuera del conjunto.
      expect((await get(url, 'bytes=1800-')).$1, 416);
    });
  });
}
