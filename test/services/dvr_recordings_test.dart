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

  test('el archivo se llama como el canal y la hora, sin caracteres raros',
      () {
    final at = DateTime(2027, 1, 5, 21, 30, 7);
    expect(Recording.fileName('La 1 HD', at), 'La_1_HD-20270105-213007.ts');
    expect(Recording.fileName('Televisión Española: «24h» / FHD?', at),
        'Television_Espanola_24h_FHD-20270105-213007.ts');
    expect(Recording.fileName('../../etc/passwd', at),
        'etc_passwd-20270105-213007.ts');
    // Otro alfabeto o vacío: un nombre genérico, nunca uno sin letras.
    expect(Recording.fileName('قناة الجزيرة', at), 'canal-20270105-213007.ts');
    expect(Recording.fileName('  ', at), 'canal-20270105-213007.ts');
    expect(Recording.fileName('Kanal D \u015eov \u0130zle', at),
        'Kanal_D_Sov_Izle-20270105-213007.ts');
    expect(Recording.fileName('x' * 90, at).length, 40 + 19);
    for (final name in ['La 1 HD', 'Ñandú|*<>"\\:', 'DE: Das Erste ᴴᴰ']) {
      final file = Recording.fileName(name, at);
      expect(RegExp(r'^[A-Za-z0-9_-]+\.ts$').hasMatch(file), isTrue,
          reason: file);
      // Y se vuelve a leer: canal y hora.
      final r = Recording.fromFile(put(dir, file, 3))!;
      expect(r.startedAt, at);
      expect(r.title, isNotEmpty);
    }
    expect(Recording.fromFile(put(dir, 'La_1_HD-20270105-213007.ts', 1))!.title,
        'La 1 HD');
  });

  test('una carpeta vale si es una ruta normal y deja escribir', () {
    expect(DvrService.usableFolder('${dir.path}/nueva/recordings'), isTrue);
    expect(Directory('${dir.path}/nueva/recordings').listSync(), isEmpty,
        reason: 'la prueba de escritura no deja nada');
    expect(DvrService.usableFolder('content://com.android.externalstorage/x'),
        isFalse);
    expect(DvrService.usableFolder('relativa/recordings'), isFalse);
    expect(DvrService.usableFolder(''), isFalse);
    // Solo lectura (o unidad que ya no está).
    expect(DvrService.usableFolder('/proc/rensi/recordings'), isFalse);
  });

  test('se ofrece grabar si el motor sabe escribir o el canal va por el relevo',
      () {
    addTearDown(() {
      DvrService.canMuxOverride = null;
      DvrService.relayOffered = null;
    });
    DvrService.canMuxOverride = false; // el libmpv de Android
    expect(dvr.canRecord(), isFalse, reason: 'HLS u otro flujo: oculto');
    expect(dvr.canRecord(relayUrl: 'http://p/1.ts'), isTrue);
    expect(dvr.offered, isFalse, reason: 'en pruebas no hay relevo');
    DvrService.relayOffered = true;
    expect(dvr.offered, isTrue);
    DvrService.canMuxOverride = true;
    expect(dvr.canRecord(), isTrue);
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

  test('«caben unas…»: lo libre menos el margen, a lo que ocupa un canal '
      'corriente, sin pasar de la duración máxima', () async {
    const gb = 1024 * 1024 * 1024;
    final real = dvr.freeSpace;
    addTearDown(() => dvr.freeSpace = real);
    int? free = 1 * gb + 90 * 45 * 1024 * 1024; // margen + 90 min
    dvr.freeSpace = (_) async => free;
    expect(await dvr.fits(), const Duration(minutes: 90));
    free = 200 * gb;
    expect(await dvr.fits(), const Duration(minutes: 180), reason: '3 h de fábrica');
    SharedPreferences.setMockInitialValues({'rec_max_minutes': 0});
    expect((await dvr.fits())!.inHours, greaterThan(50), reason: 'sin límite');
    free = 500 * 1024 * 1024;
    expect(await dvr.fits(), Duration.zero, reason: 'por debajo del margen');
    // El caudal de verdad del canal manda: un 4K (20 Mb/s) ocupa el triple.
    free = 1 * gb + 90 * 45 * 1024 * 1024;
    expect(await dvr.fits(bytesPerSecond: 2500000),
        Duration(minutes: 90 * 45 * 1024 * 1024 ~/ (2500000 * 60)));
    // En una unidad externa un archivo no pasa de 4 GB (FAT32). Si graba el
    // propio motor en un solo archivo, ahí se acaba; con el relevo sigue en
    // otra parte, y cabe lo que quepa en la unidad.
    SharedPreferences.setMockInitialValues(
        {'rec_location': usb.path, 'rec_max_minutes': 0});
    free = 200 * gb;
    final before = DvrService.canMuxOverride;
    DvrService.canMuxOverride = true;
    expect(await dvr.fits(),
        Duration(minutes: DvrService.fatFileLimit ~/ (45 * 1024 * 1024)),
        reason: 'unos 91 min, no las horas que caben en la unidad');
    DvrService.canMuxOverride = false;
    expect((await dvr.fits())!.inHours, greaterThan(50));
    DvrService.canMuxOverride = before;
    free = null;
    expect(await dvr.fits(), isNull, reason: 'no se sabe: no se dice');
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
