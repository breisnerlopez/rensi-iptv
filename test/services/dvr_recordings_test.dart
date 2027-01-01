// La lista de grabaciones: qué archivos son nuestros, orden y borrado.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Directory usb;
  final dvr = DvrService.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('grab');
    usb = Directory.systemTemp.createTempSync('usb');
    dvr.internalDirectory = () async => dir;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    dvr.internalDirectory = null;
    for (final d in [dir, usb]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  File put(Directory d, String name, int bytes) =>
      File('${d.path}/$name')..writeAsBytesSync(List.filled(bytes, 0));

  test('un nombre de grabación da canal y fecha; lo demás se ignora', () {
    final at = DateTime(2027, 1, 1, 21, 30);
    final r = Recording.fromFile(
        put(dir, 'Canal_24_Horas-${at.millisecondsSinceEpoch}.ts', 10))!;
    expect(r.title, 'Canal 24 Horas');
    expect(r.startedAt, at);
    expect(r.bytes, 10);
    expect(Recording.fromFile(put(dir, 'notas.txt', 1)), isNull);
    expect(Recording.fromFile(put(dir, 'video.ts', 1)), isNull);
  });

  test('lista lo de la app y lo de la carpeta elegida, lo último primero',
      () async {
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    put(dir, 'Uno-1767229200000.ts', 5);
    put(usb, 'Dos-1767232800000.ts', 7);
    put(dir, 'ajeno.mp4', 3);
    final list = await dvr.list();
    expect(list.map((r) => r.title), ['Dos', 'Uno']);
    expect(await dvr.delete(list.first), isTrue);
    expect((await dvr.list()).map((r) => r.title), ['Uno']);
    expect(File('${dir.path}/ajeno.mp4').existsSync(), isTrue);
  });

  test('destino: la carpeta elegida; si no se puede crear, la de la app',
      () async {
    expect((await dvr.target()).$2, isTrue);
    SharedPreferences.setMockInitialValues({'rec_location': '${usb.path}/grab'});
    final (where, internal) = await dvr.target();
    expect(where.path, '${usb.path}/grab');
    expect(internal, isFalse);
    expect(where.existsSync(), isTrue);
    // Una unidad desconectada: la ruta cuelga de un archivo, no se puede crear.
    final file = put(usb, 'tapon', 1);
    SharedPreferences.setMockInitialValues({'rec_location': '${file.path}/x'});
    final (back, isInternal) = await dvr.target();
    expect(back.path, dir.path);
    expect(isInternal, isTrue);
  });

  test('margen libre: 1 GB en la memoria del aparato, 200 MB en una unidad', () {
    expect(dvrReserveFor(internal: true), kLiveShiftReserveBytes);
    expect(dvrReserveFor(internal: false), 200 * 1024 * 1024);
  });
}
