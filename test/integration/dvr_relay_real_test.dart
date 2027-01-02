// Grabar con el relevo local como motor: lo que hace DvrService, con un
// reproductor de verdad (libmpv) y un relevo de mentira.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gb = 1024 * 1024 * 1024;
const mb = 1024 * 1024;
const url = 'http://proveedor.example/live/u/p/7.ts';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dvr = DvrService.instance;
  late Directory dir;
  late Player player;
  int? free;
  final started = <(String, String, int)>[];
  final stopped = <String>[];
  final told = <(DvrProblem, String?)>[];
  var relayAccepts = true;
  var relayWrites = 1000;

  setUpAll(MediaKit.ensureInitialized);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('grabar_relevo');
    player = Player();
    free = 20 * gb;
    started.clear();
    stopped.clear();
    told.clear();
    relayAccepts = true;
    relayWrites = 1000;
    DvrService.canMuxOverride = false; // como el libmpv de Android
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => free)
      ..watchEvery = const Duration(milliseconds: 50)
      ..onStopped = ((p, s) => told.add((p, s)))
      ..relayStart = (u, path, reserve) async {
        started.add((u, path, reserve));
        if (relayAccepts) File(path).writeAsBytesSync(const []);
        return relayAccepts;
      }
      ..relayStop = (u) async {
        stopped.add(u);
        final path = started.last.$2;
        if (relayWrites > 0) {
          File(path).writeAsBytesSync(List.filled(relayWrites, 0x47));
        }
        return relayWrites;
      };
  });
  tearDown(() async {
    if (dvr.isRecording) await dvr.stop(player);
    DvrService.canMuxOverride = null;
    dvr
      ..internalDirectory = null
      ..onStopped = null;
    await player.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> wait(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('sin motor que escriba y sin relevo: no se puede', () async {
    expect(await dvr.record(player, channelName: 'Canal'), DvrProblem.failed);
    expect(started, isEmpty);
    expect(dvr.isRecording, isFalse);
  });

  test('por el relevo: archivo con canal y hora, margen de 1 GB, duración '
      'en marcha; parar cierra y guarda', () async {
    final before = DateTime.now();
    expect(
        await dvr.record(player, channelName: 'La 1 HD', relayUrl: url), isNull);
    expect(dvr.isRecording, isTrue);
    expect(dvr.engine, DvrEngine.relay);
    final (u, path, reserve) = started.single;
    expect(u, url, reason: 'la dirección de verdad del canal');
    expect(reserve, gb);
    expect(path, startsWith('${dir.path}/La_1_HD-'));
    expect(RegExp(r'/La_1_HD-\d{8}-\d{6}\.ts$').hasMatch(path), isTrue);
    expect(dvr.since.value!.difference(before).inSeconds.abs(), lessThan(2));
    // Mientras graba no sale en «Grabaciones».
    expect(await dvr.list(), isEmpty);
    // Otra a la vez, no.
    expect(await dvr.record(player, channelName: 'Otro', relayUrl: url),
        DvrProblem.failed);

    expect(await dvr.stop(player), path);
    expect(stopped, [url]);
    expect(dvr.isRecording, isFalse);
    expect(dvr.since.value, isNull);
    final list = await dvr.list();
    expect(list.single.title, 'La 1 HD');
    expect(list.single.bytes, 1000);
    expect(told, isEmpty, reason: 'parar a mano no es un aviso');
  });

  test('en una unidad externa el margen es de 200 MB', () async {
    final usb = Directory('${dir.path}/usb/recordings');
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    expect(await dvr.record(player, channelName: 'C', relayUrl: url), isNull);
    expect(started.single.$2, startsWith(usb.path));
    expect(started.single.$3, 200 * mb);
    await dvr.stop(player);
  });

  test('el relevo no puede (canal que no va por él, archivo que no se crea): '
      'se dice y no queda grabando', () async {
    relayAccepts = false;
    expect(await dvr.record(player, channelName: 'C', relayUrl: url),
        DvrProblem.failed);
    expect(dvr.isRecording, isFalse);
    expect(dvr.since.value, isNull);
  });

  test('sin margen libre no se empieza, y ni se le pide al relevo', () async {
    free = gb - 1;
    expect(await dvr.record(player, channelName: 'C', relayUrl: url),
        DvrProblem.noSpace);
    expect(started, isEmpty);
  });

  test('parar sin nada escrito: no deja un archivo vacío', () async {
    relayWrites = 0;
    await dvr.record(player, channelName: 'C', relayUrl: url);
    expect(await dvr.stop(player), isNull);
    expect(dir.listSync(), isEmpty);
  });

  for (final (reason, problem) in [
    ('espacio', DvrProblem.noSpace),
    ('lento', DvrProblem.slow),
    ('error', DvrProblem.failed),
    ('canal', DvrProblem.channelClosed),
  ]) {
    test('el relevo para solo por «$reason»: se avisa con lo guardado',
        () async {
      await dvr.record(player, channelName: 'C', relayUrl: url);
      final path = started.single.$2;
      File(path).writeAsBytesSync(List.filled(500, 0x47));
      // Lo de otros no cuenta.
      dvr.relayEvent('empalme', {'ms': 3});
      expect(dvr.isRecording, isTrue);
      dvr.relayEvent(
          'grabación fin', {'motivo': reason, 'bytes': 500, 'ms': 4000});
      expect(dvr.isRecording, isFalse);
      expect(dvr.since.value, isNull);
      await wait(100); // se ordena el principio del archivo y se avisa
      expect(told, [(problem, path)]);
      expect(stopped, isEmpty, reason: 'el relevo ya cerró el archivo');
      // Se puede volver a grabar.
      await wait(1100);
      expect(await dvr.record(player, channelName: 'C', relayUrl: url), isNull);
    });
  }

  test('un aviso del relevo después de parar a mano no cuenta', () async {
    await dvr.record(player, channelName: 'C', relayUrl: url);
    await dvr.stop(player);
    dvr.relayEvent('grabación fin', {'motivo': 'canal', 'bytes': 0, 'ms': 1});
    expect(told, isEmpty);
  });

  test('la app vigila el sitio por su cuenta: al bajar del margen, para y avisa',
      () async {
    await dvr.record(player, channelName: 'C', relayUrl: url);
    final path = started.single.$2;
    free = gb - 1;
    await wait(300);
    expect(dvr.isRecording, isFalse);
    expect(stopped, [url]);
    expect(told, [(DvrProblem.noSpace, path)]);
  });

  test('si el motor sabe escribir pero el canal va por el relevo, graba el '
      'relevo', () async {
    DvrService.canMuxOverride = true;
    expect(await dvr.record(player, channelName: 'C', relayUrl: url), isNull);
    expect(dvr.engine, DvrEngine.relay);
    await dvr.stop(player);
  });

  test('duración máxima (Ajustes): al llegar se para sola, queda guardada y '
      'se dice; sin límite, sigue', () async {
    SharedPreferences.setMockInitialValues({'rec_max_minutes': 60});
    var now = DateTime(2027, 1, 1, 21);
    dvr.clock = () => now;
    addTearDown(() => dvr.clock = DateTime.now);
    expect(await dvr.record(player, channelName: 'Canal', relayUrl: url), isNull);
    now = now.add(const Duration(minutes: 59));
    await wait(200);
    expect(dvr.isRecording, isTrue);
    expect(told, isEmpty);
    now = now.add(const Duration(minutes: 1));
    await wait(300);
    expect(dvr.isRecording, isFalse);
    expect(told.single.$1, DvrProblem.maxDuration);
    expect(File(told.single.$2!).lengthSync(), 1000);

    told.clear();
    SharedPreferences.setMockInitialValues({'rec_max_minutes': 0});
    expect(await dvr.record(player, channelName: 'Canal', relayUrl: url), isNull);
    now = now.add(const Duration(hours: 30));
    await wait(200);
    expect(dvr.isRecording, isTrue);
    expect(told, isEmpty);
  });

  test('la ficha: canal y programa al empezar; al acabar, por qué (parada a '
      'mano, zapear, duración máxima, espacio, lo que diga el relevo)',
      () async {
    RecordingCard card(String path) => RecordingCard.read(path)!;

    // A mano.
    expect(
        await dvr.record(player,
            channelName: 'La 1 HD', programName: ' Telediario ', relayUrl: url),
        isNull);
    var path = dvr.activePath!;
    expect(card(path).channel, 'La 1 HD');
    expect(card(path).program, 'Telediario');
    expect(card(path).end, isNull, reason: 'grabando');
    await dvr.stop(player);
    expect(card(path).end, RecordingEnd.stopped);
    var list = await dvr.list();
    expect(list.single.name, 'Telediario');
    expect(list.single.channel, 'La 1 HD');
    await dvr.delete(list.single);
    expect(File('$path.json').existsSync(), isFalse, reason: 'se va con ella');

    // Zapear o salir.
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    path = dvr.activePath!;
    await dvr.stop(player, why: DvrProblem.channelClosed);
    expect(card(path).end, RecordingEnd.channel);
    expect((await dvr.list()).single.name, 'Canal', reason: 'sin guía: el canal');
    await dvr.delete((await dvr.list()).single);

    // Sin sitio (lo ve la app).
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    path = dvr.activePath!;
    free = 900 * mb;
    await wait(300);
    expect(told.single.$1, DvrProblem.noSpace);
    expect(card(path).end, RecordingEnd.space);
    await dvr.delete((await dvr.list()).single);
    free = 20 * gb;
    told.clear();

    // Lo que diga el relevo al parar solo.
    for (final (why, end) in [
      ('lento', RecordingEnd.slow),
      ('error', RecordingEnd.error),
      ('canal', RecordingEnd.channel),
      ('espacio', RecordingEnd.space),
    ]) {
      await dvr.record(player, channelName: 'Canal', relayUrl: url);
      path = dvr.activePath!;
      File(path).writeAsBytesSync(List.filled(1000, 0x47));
      dvr.relayEvent('grabación fin', {'motivo': why});
      await wait(100);
      expect(card(path).end, end, reason: why);
      await dvr.delete((await dvr.list()).single);
      told.clear();
    }

    // Una que no llegó a guardar nada no deja ficha suelta.
    relayWrites = 0;
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    path = dvr.activePath!;
    expect(await dvr.stop(player), isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('el aviso de fin de OTRA grabación (un canal anterior que se cierra '
      'tarde) no cierra esta', () async {
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    final path = dvr.activePath!;
    dvr.relayEvent('grabación fin', {'motivo': 'canal', 'path': '/otra.ts'});
    dvr.relayEvent('grabación fin',
        {'motivo': 'canal', 'url': 'http://proveedor.example/live/u/p/8.ts'});
    await wait(100);
    expect(dvr.isRecording, isTrue);
    expect(told, isEmpty);
    // El suyo (con su ruta y su dirección), sí.
    File(path).writeAsBytesSync(List.filled(1000, 0x47));
    dvr.relayEvent(
        'grabación fin', {'motivo': 'canal', 'path': path, 'url': url});
    await wait(100);
    expect(dvr.isRecording, isFalse);
    expect(told.single.$1, DvrProblem.channelClosed);
  });

  test('un intento que falla no deja un archivo vacío, y uno vacío que '
      'hubiera no sale en la lista', () async {
    relayAccepts = false;
    dvr.relayStart = (u, path, reserve) async {
      File(path).writeAsBytesSync(const []); // lo creó y luego falló
      return false;
    };
    expect(await dvr.record(player, channelName: 'Canal', relayUrl: url),
        DvrProblem.failed);
    expect(dir.listSync(), isEmpty);
    File('${dir.path}/Canal-20270101-210000.ts').writeAsBytesSync(const []);
    expect(await dvr.list(), isEmpty);
    expect(await dvr.listFast(), isEmpty);
  });

  test('en FAT32 la escritura falla al llegar al tope del archivo: se dice '
      'eso, no «fallo al escribir»', () async {
    dvr.fileLimit = 2 * mb;
    addTearDown(() => dvr.fileLimit = DvrService.fatFileLimit);
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    var path = dvr.activePath!;
    File(path).writeAsBytesSync(List.filled(2 * mb - 4096, 0x47));
    dvr.relayEvent('grabación fin', {'motivo': 'error'});
    await wait(150);
    expect(told.single.$1, DvrProblem.fileTooBig);
    expect(RecordingCard.read(path)!.end, RecordingEnd.fileLimit);
    told.clear();
    // Un fallo lejos del tope sigue siendo un fallo.
    await dvr.record(player, channelName: 'Canal 2', relayUrl: url);
    path = dvr.activePath!;
    File(path).writeAsBytesSync(List.filled(5000, 0x47));
    dvr.relayEvent('grabación fin', {'motivo': 'error'});
    await wait(150);
    expect(told.single.$1, DvrProblem.failed);
  });

  test('pausa: se apunta como tal', () async {
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    final path = dvr.activePath!;
    expect(await dvr.stop(player, why: DvrProblem.paused), path);
    expect(RecordingCard.read(path)!.end, RecordingEnd.paused);
  });

  test('privacidad: ni el usuario ni la clave del proveedor acaban en un '
      'nombre de archivo, una ficha o una marca', () async {
    const secret = 'http://proveedor.example:8080/live/USUARIO_SECRETO/'
        'CLAVE_SECRETA/7.ts?token=TOKEN_SECRETO';
    expect(
        await dvr.record(player,
            channelName: 'Canal', programName: 'Programa', relayUrl: secret),
        isNull);
    expect(started.single.$1, secret, reason: 'al relevo sí: es su canal');
    void scan(String when) {
      for (final f in dir.listSync(recursive: true).whereType<File>()) {
        final all = '${f.path}\n${String.fromCharCodes(f.readAsBytesSync())}';
        for (final bad in [
          'USUARIO_SECRETO',
          'CLAVE_SECRETA',
          'TOKEN_SECRETO',
          'proveedor.example',
        ]) {
          expect(all, isNot(contains(bad)), reason: '$when: ${f.path}');
        }
      }
    }

    scan('grabando');
    expect(
        dir.listSync().map((f) => f.path.split('/').last).toSet(),
        hasLength(3),
        reason: 'el vídeo, su ficha y la marca de «grabando»');
    await dvr.stop(player);
    scan('parada');
    final list = await dvr.list();
    expect('${list.single.path} ${list.single.name} ${list.single.channel}',
        isNot(contains('SECRET')));
  });

  test('«Guardando…»: parar tarda lo que el relevo tarde en soltar; un 0 con '
      'el relevo aún ocupado no es «nada que guardar»; mientras, no se empieza '
      'otra', () async {
    var busy = false;
    final realBusy = dvr.relayBusy, realPoll = dvr.savingPoll;
    addTearDown(() => dvr
      ..relayBusy = realBusy
      ..savingPoll = realPoll);
    dvr
      ..savingPoll = const Duration(milliseconds: 20)
      ..relayBusy = ((_) => busy)
      // No contesta a tiempo: devuelve 0 y sigue cerrando.
      ..relayStop = (u) async {
        stopped.add(u);
        busy = true;
        return 0;
      };
    expect(await dvr.record(player, channelName: 'Canal', relayUrl: url), isNull);
    final path = dvr.activePath!;
    final seen = <bool>[];
    dvr.saving.addListener(() => seen.add(dvr.saving.value));
    final stopping = dvr.stop(null);
    await wait(80);
    expect(dvr.saving.value, isTrue);
    expect(dvr.isRecording, isFalse);
    expect(await dvr.record(player, channelName: 'Otro', relayUrl: url),
        DvrProblem.saving);
    expect(started, hasLength(1), reason: 'ni lo intenta');
    // El relevo acaba de escribir y suelta.
    File(path).writeAsBytesSync(List.filled(1880, 0x47));
    busy = false;
    expect(await stopping, path, reason: 'guardada, no «nada que guardar»');
    expect(dvr.saving.value, isFalse);
    expect(seen, [true, false]);
    expect((await dvr.list()).single.bytes, 1880);
    expect(RecordingCard.read(path)!.end, RecordingEnd.stopped);
    // Ya libre: se puede grabar otra.
    dvr.relayStop = (u) async => 0;
    expect(await dvr.record(player, channelName: 'Otro', relayUrl: url), isNull);
    await dvr.stop(null);
  });

  test('el proveedor deja de dar el canal: se reintenta (se enseña) y, si no '
      'vuelve, se cierra guardada con ese motivo', () async {
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    final path = dvr.activePath!;
    File(path).writeAsBytesSync(List.filled(1880, 0x47));
    dvr.relayEvent('grabación espera', {'ms': 4000, 'url': url, 'path': path});
    expect(dvr.retrying.value, isTrue);
    dvr.relayEvent('grabación vuelve', {'url': url, 'path': path});
    expect(dvr.retrying.value, isFalse);
    dvr.relayEvent('grabación espera', {'ms': 4000, 'url': 'http://otro/9.ts'});
    expect(dvr.retrying.value, isFalse, reason: 'no es de esta');
    dvr.relayEvent('grabación espera', {'ms': 4000, 'url': url, 'path': path});
    dvr.relayEvent('grabación fin',
        {'motivo': 'proveedor', 'url': url, 'path': path, 'bytes': 1880});
    await wait(100);
    expect(dvr.isRecording, isFalse);
    expect(dvr.retrying.value, isFalse);
    expect(told.single.$1, DvrProblem.provider);
    expect(told.single.$2, path);
    expect(RecordingCard.read(path)!.end, RecordingEnd.provider);
  });

  test('con el relevo se puede parar sin reproductor (ya no hay quien mire)',
      () async {
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    final path = dvr.activePath!;
    expect(await dvr.stop(null, why: DvrProblem.channelClosed), path);
    expect(stopped, [url]);
    expect(RecordingCard.read(path)!.end, RecordingEnd.channel);
  });

  test('«Guardando…» cuenta como conexión ocupada: para abrir otra cosa, para '
      'la vista previa y para las descargas', () async {
    var busy = false;
    final realBusy = dvr.relayBusy, realPoll = dvr.savingPoll;
    addTearDown(() => dvr
      ..relayBusy = realBusy
      ..savingPoll = realPoll);
    dvr
      ..savingPoll = const Duration(milliseconds: 20)
      ..relayBusy = ((_) => busy)
      ..relayStop = (u) async {
        busy = true;
        return 0;
      };
    await dvr.record(player, channelName: 'Canal', relayUrl: url);
    final someone = Object();
    dvr.presenter.value = someone;
    expect(dvr.holdsConnection, isFalse, reason: 'va por la del reproductor');
    expect(LiveConnections.recording(), isTrue);
    final path = dvr.activePath!;
    final stopping = dvr.stop(null);
    await wait(60);
    // Ya no «se graba», pero el relevo retiene la conexión.
    expect(dvr.isRecording, isFalse);
    expect(dvr.saving.value, isTrue);
    expect(dvr.holdsConnection, isTrue);
    expect(LiveConnections.recording(), isTrue, reason: 'sin vista previa');
    File(path).writeAsBytesSync(List.filled(1880, 0x47));
    busy = false;
    await stopping;
    expect(dvr.holdsConnection, isFalse);
    expect(LiveConnections.recording(), isFalse);
  });

  test('USB retirado: con la carpeta desaparecida se para con su motivo, no '
      '«sin espacio»', () async {
    final usb = Directory('${dir.path}/usb/recordings');
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    await dvr.record(player, channelName: 'C', relayUrl: url);
    final path = dvr.activePath!;
    expect(path, startsWith(usb.path));
    // La unidad se va: ni carpeta ni forma de medir lo libre.
    usb.parent.deleteSync(recursive: true);
    free = null;
    await wait(300);
    expect(dvr.isRecording, isFalse);
    expect(told.single.$1, DvrProblem.storageGone);
  });

  test('espacio desconocido con la carpeta en su sitio: no se para (no es '
      '«sin espacio»)', () async {
    await dvr.record(player, channelName: 'C', relayUrl: url);
    free = null;
    await wait(300);
    expect(dvr.isRecording, isTrue);
    expect(told, isEmpty);
    await dvr.stop(null);
  });

  test('sin poder medir lo libre no se empieza, y se dice eso (no «sin '
      'espacio»)', () async {
    free = null;
    expect(await dvr.record(player, channelName: 'C', relayUrl: url),
        DvrProblem.spaceUnknown);
    expect(started, isEmpty);
  });

  test('el relevo falla al escribir y la carpeta ya no está: es la unidad',
      () async {
    final usb = Directory('${dir.path}/usb/recordings');
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    await dvr.record(player, channelName: 'C', relayUrl: url);
    final path = dvr.activePath!;
    usb.parent.deleteSync(recursive: true);
    dvr.relayEvent('grabación fin',
        {'motivo': 'error', 'url': url, 'path': path, 'bytes': 0});
    await wait(100);
    expect(told.single.$1, DvrProblem.storageGone);
  });
}
