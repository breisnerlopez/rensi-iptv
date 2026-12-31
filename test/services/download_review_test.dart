// Defectos hallados al revisar la primera entrega (D1–D12): lo que no debe
// volver a pasar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/descargas_prefs.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

import '../helpers/download_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DownloadHarness h;
  setUp(() => (h = DownloadHarness()).install());
  tearDown(() => h.close());
  Future<int> idOf(String c) async => (await h.row(c)).id;

  test('D1 USB lleno + cambiar a interna: no insiste sin pausa', () async {
    h.tv = true;
    await h.account('p', 1);
    h.storage.units['USB'] = 4 * gb;
    await dlLocation.write('USB');
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    h.direct.progress(await idOf('1'), 0.001, total: 8 * gb);
    await h.settle();
    expect(await h.statuses(), {'1': 'wait_space'});
    final half = File((await h.row('1')).filePath!)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    await dlLocation.write('internal');
    await h.service.pump();
    await h.settle();
    expect(half.existsSync(), isFalse);
    expect(h.engine.started.single.path, contains('/dentro/'));
    final before = h.direct.started.length;
    for (var i = 0; i < 20 && h.direct.running.isNotEmpty; i++) {
      h.direct.fail(await idOf('1'), noSpace: true);
      await h.settle();
    }
    expect(h.direct.started.length - before, lessThanOrEqualTo(3));
  });

  test('D2 servidor sin Range y no cabe: no repite la petición', () async {
    await h.account('p', 1);
    h.engine.canResume = false;
    h.storage.free = 3 * gb;
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    for (var i = 0; i < 20 && h.engine.running.isNotEmpty; i++) {
      h.engine.progress(await idOf('1'), 0.001, total: 8 * gb);
      await h.settle();
    }
    expect(h.engine.started.length, lessThanOrEqualTo(3));
  });

  test('D3 cancelar desde la notificación cancela', () async {
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    await h.engine.cancel(await idOf('1')); // lo que emite el botón del aviso
    await h.settle();
    h.now = h.now.add(const Duration(seconds: 11));
    await h.settle();
    expect(h.engine.started, hasLength(1));
  });

  test('D4 pausar desde la notificación no bloquea la cola', () async {
    await h.account('p', 1);
    await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
    await h.settle();
    await h.engine.pause(await idOf('1'));
    await h.settle();
    h.now = h.now.add(const Duration(hours: 2));
    await h.settle();
    expect((await h.statuses())['1'], 'paused');
  });

  test('D5 el proveedor contesta 200 con HTML a todo: hay freno', () async {
    await h.account('p', 1);
    await h.service.enqueueAll([for (var i = 1; i <= 10; i++) h.movie('$i')]);
    await h.settle();
    for (var i = 0; i < 60 && h.engine.running.isNotEmpty; i++) {
      await h.engine.finish(h.engine.running.first, bytes: '<html>'.codeUnits);
      await h.settle();
    }
    expect(h.engine.started.length, lessThanOrEqualTo(3));
  });

  test('D1 la unidad se llena una y otra vez: espera creciente y se rinde',
      () async {
    await h.account('p', 1);
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    final id = await idOf('1');
    h.engine.progress(id, 0.001, total: 8 * gb);
    await h.settle();
    h.engine.fail(id, noSpace: true);
    await h.settle();
    expect(h.engine.started, hasLength(2));
    h.engine.fail(id, noSpace: true);
    await h.settle();
    expect(h.engine.started, hasLength(2));
    expect(await h.statuses(), {'1': DownloadWait.space});
    for (var i = 0; i < 10; i++) {
      h.now = h.now.add(const Duration(hours: 2));
      await h.settle();
      if (h.engine.running.isNotEmpty) h.engine.fail(id, noSpace: true);
      await h.settle();
    }
    expect(h.engine.started, hasLength(4));
    expect((await h.row('1')).error, 'no_space');
  });

  test('D1 a medias en una unidad: el sitio se mira allí', () async {
    h.tv = true;
    h.storage.units['USB'] = 50 * gb;
    await h.insert(
        contentId: '1',
        status: 'queued',
        taskId: 'df_1',
        total: 8 * gb,
        path: '${h.dir.path}/USB/uno (1).mkv.part');
    h.storage.free = 2 * gb;
    await h.settle();
    expect(h.direct.started.single.path, endsWith('/USB/uno (1).mkv'));
  });

  test('D2 el servidor anuncia un tamaño distinto cada vez: hay tope',
      () async {
    h.engine.canResume = false;
    h.storage.free = 3 * gb;
    await h.insert(contentId: '1', status: 'queued');
    await h.settle();
    for (var i = 0; i < 20; i++) {
      if (h.engine.running.isNotEmpty) {
        h.engine.progress(await idOf('1'), 0.001, total: (8 + i) * gb);
        await h.settle();
      }
      // Alguien hace sitio y otro lo ocupa.
      h.storage.free = 90 * gb;
      h.now = h.now.add(const Duration(hours: 2));
      await h.service.pump();
      h.storage.free = 3 * gb;
      await h.settle();
    }
    expect(h.engine.started.length, lessThanOrEqualTo(4));
    expect((await h.row('1')).error, 'no_space');
  });

  test('D3 y D4 desde el aviso con la app cerrada', () async {
    await h.insert(contentId: '1', status: 'downloading', taskId: 'dl_1');
    h.service.ensureListening();
    await h.engine.pause(1);
    await h.settle();
    expect(await h.statuses(), {'1': 'paused'});
    expect(h.engine.started, isEmpty);
  });

  test('D4 la pausa del sistema sigue sola, y «Reanudar» en el aviso cuenta',
      () async {
    await h.account('p', 1);
    await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
    await h.settle();
    final id = await idOf('1');
    await h.engine.pause(id);
    await h.settle();
    h.engine.resumed(id);
    await h.settle();
    h.now = h.now.add(const Duration(minutes: 5));
    await h.settle();
    expect((await h.statuses())['1'], 'downloading');

    await h.engine.pause(id);
    await h.settle();
    h.now = h.now.add(const Duration(seconds: 31));
    await h.settle();
    expect(await h.statuses(), {'1': 'paused', '2': 'downloading'});
    h.engine.resumed(id);
    await h.settle();
    expect(h.engine.running, hasLength(1), reason: 'la cuenta admite una');
  });

  test('D4 pausada en el aviso y después en la app: conserva lo bajado',
      () async {
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    final id = await idOf('1');
    h.engine.progress(id, 0.5, total: 1000);
    await h.settle();
    await h.engine.pause(id);
    await h.settle();
    h.engine.confirmStops = false; // el motor no repite la confirmación
    await h.service.pause(id);
    h.now = h.now.add(const Duration(seconds: 11));
    await h.settle();
    expect((await h.row('1')).bytesDownloaded, 500);
    expect(h.engine.canceled, isEmpty);
  });

  test('D5 pasado el descanso vuelve a la extensión original', () async {
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    for (var i = 0; i < 2; i++) {
      await h.engine.finish(await idOf('1'), bytes: '<html>'.codeUnits);
      await h.settle();
    }
    expect(await h.statuses(), {'1': DownloadWait.provider});
    h.now = h.now.add(const Duration(minutes: 6));
    await h.settle();
    expect(h.engine.started.last.url, endsWith('/1.mkv'));
    await h.engine.finish(await idOf('1'));
    await h.settle();
    expect((await h.row('1')).status, 'complete');
  });

  test('D6 archivo demasiado grande para la unidad: definitivo y sin restos',
      () async {
    h.tv = true;
    h.storage.units['USB'] = 50 * gb;
    await dlLocation.write('USB');
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    final part = File((await h.row('1')).filePath!)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    h.direct.fail(await idOf('1'), tooBig: true);
    await h.settle();
    h.now = h.now.add(const Duration(days: 1));
    await h.settle();
    expect((await h.row('1')).error, 'too_big');
    expect(part.existsSync(), isFalse);
    expect(h.direct.started, hasLength(1));
  });

  test('D7 sin tamaño anunciado: para al llenarse la unidad o el tope',
      () async {
    await h.account('p', 5);
    await dlQuotaGb.write(5);
    await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
    await h.settle();
    h.engine.progress(await idOf('1'), 0, received: 2 * gb);
    await h.settle();
    expect((await h.statuses())['1'], 'downloading');
    h.engine.progress(await idOf('1'), 0, received: 6 * gb);
    await h.settle();
    expect((await h.row('1')).error, 'no_space');
    expect((await h.statuses())['2'], 'downloading');
    // El motor del sistema no cuenta los bytes: queda el espacio libre.
    h.engine.progress(await idOf('2'), 0);
    h.storage.free = gb ~/ 2;
    await h.settle();
    expect((await h.row('2')).error, 'no_space');
    expect(h.engine.started, hasLength(2));
  });

  test('D8 la vista previa de la guía cuenta como conexión', () {
    sideConnections['x'] = 'http://panel/u/p/9';
    addTearDown(sideConnections.clear);
    expect(readActivePlayback().single.usesProvider, isTrue);
  });

  test('D10 borrada con la unidad fuera: el archivo se borra al volver',
      () async {
    final f = File('${h.dir.path}/desconectada/a.mkv')
      ..parent.createSync(recursive: true);
    await h.insert(contentId: '1', path: f.path, bytes: 1);
    await h.service.delete(await idOf('1'));
    f.writeAsBytesSync([1]); // con la unidad fuera no se pudo borrar
    await h.settle();
    expect(f.existsSync(), isTrue);
    h.storage.plugged = true;
    await h.settle();
    expect(f.existsSync(), isFalse);
    expect(await dlLeftovers.read(), isEmpty);
  });

  test('D11 los cortes solo cuentan si no avanza', () async {
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    final id = await idOf('1');
    for (var i = 1; i <= 8; i++) {
      h.engine.progress(id, i / 100, total: 4 * gb);
      await h.settle();
      h.engine.fail(id);
      await h.settle();
      h.now = h.now.add(const Duration(minutes: 6));
      await h.settle();
    }
    expect((await h.row('1')).status, 'downloading');
    // Ahora corta siempre en el mismo punto.
    for (var i = 0; i < 4; i++) {
      h.engine.progress(id, 8 / 100, total: 4 * gb);
      await h.settle();
      h.engine.fail(id);
      await h.settle();
      h.now = h.now.add(const Duration(minutes: 6));
      await h.settle();
    }
    expect((await h.row('1')).status, 'failed');
  });

  test('D11 cerrar la app no levanta el descanso, ni guarda la cuenta legible',
      () async {
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    h.engine.fail(await idOf('1'), http: 403);
    await h.settle();
    expect((await dlCooldowns.read()).single, isNot(contains('panel')));
    await h.service.disposeForTesting();
    h.service = h.build();
    await h.settle();
    expect(h.engine.started, hasLength(1));
    expect(await h.statuses(), {'1': DownloadWait.provider});
    h.now = h.now.add(const Duration(minutes: 6));
    await h.settle();
    expect(h.engine.started, hasLength(2));
  });

  test('D12 al cerrar el vídeo espera a que el proveedor suelte', () async {
    DownloadService.providerRelease = const Duration(seconds: 2);
    await h.account('p', 1);
    h.watching = [
      const ActivePlayback(contentId: '5', url: 'http://panel/movie/u/p/5.mkv'),
    ];
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    h.watching = [];
    await h.service.tick();
    await h.settle();
    expect(h.engine.started, isEmpty);
    h.now = h.now.add(const Duration(seconds: 3));
    await h.service.tick();
    await h.settle();
    expect(h.engine.started, hasLength(1));
  });

  test('el reproductor cede por su gancho antes de abrir', () async {
    await h.account('p', 1);
    await h.service.enqueueAll([h.movie('1')]);
    await h.settle();
    expect(h.engine.running, hasLength(1));
    await PlayerLinks.beforeOpen!('http://panel/movie/u/p/5.mkv');
    await h.settle();
    expect(h.engine.running, isEmpty);
    await h.service.disposeForTesting();
    expect(PlayerLinks.beforeOpen, isNull);
  });
}
