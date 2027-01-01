// La cola de descargas: cuántas a la vez, cuándo esperar, reintentos con freno,
// sitio, reanudación y qué se borra. Motores falsos; el de verdad en disco se
// prueba en download_direct_engine_test.dart.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/descargas_prefs.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/download_account.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/downloads/download_storage.dart';
import 'package:rensi_iptv/utils/download_policy.dart';

import '../helpers/download_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DownloadHarness h;

  setUp(() => (h = DownloadHarness()).install());
  tearDown(() => h.close());

  Future<int> idOf(String c) async => (await h.row(c)).id;

  group('cola', () {
    test('dos a la vez como mucho y, al acabar una, entra la siguiente',
        () async {
      await h.account('p', 5);
      final batch = await h.service
          .enqueueAll([for (var i = 1; i <= 4; i++) h.movie('$i')]);
      expect(batch.added, 4);
      await h.settle();
      expect(h.engine.started.map((j) => j.title), ['Película 1', 'Película 2']);
      expect(await h.statuses(), {
        '1': 'downloading',
        '2': 'downloading',
        '3': 'queued',
        '4': 'queued',
      });
      await h.engine.finish(await idOf('1'));
      await h.settle();
      expect(h.engine.started, hasLength(3));
      expect((await h.statuses())['1'], 'complete');
      expect((await h.statuses())['3'], 'downloading');
    });

    test('dl_max_parallel manda, dentro de lo que admite la cuenta', () async {
      await h.account('p', 5);
      await dlMaxParallel.write(3);
      await h.service.enqueueAll([for (var i = 1; i <= 6; i++) h.movie('$i')]);
      await h.settle();
      expect(h.engine.running, hasLength(3));
    });

    test('encolar una temporada no consulta nada al proveedor y no repite',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var hits = 0;
      server.listen((r) {
        hits++;
        r.response.close();
      });
      addTearDown(() => server.close(force: true));
      final season = [
        for (var i = 1; i <= 10; i++)
          h.movie('$i',
              url: 'http://127.0.0.1:${server.port}/series/u/p/$i.mkv'),
      ];
      expect((await h.service.enqueueAll(season)).added, 10);
      final again = await h.service.enqueueAll(season);
      expect((again.added, again.alreadyThere), (0, 10));
      await h.settle();
      expect(hits, 0);
    });

    test('una fallida se puede volver a pedir', () async {
      await h.insert(contentId: '1', status: 'failed', error: 'http:404');
      expect((await h.service.enqueueAll([h.movie('1')])).added, 1);
      await h.settle();
      expect((await h.row('1')).status, 'downloading');
    });

    test('la misma película en dos proveedores son dos descargas', () async {
      await h.account('a', 5, host: 'uno');
      await h.account('b', 5, host: 'dos');
      await h.service.enqueueAll([
        h.movie('7', playlist: 'a', host: 'uno'),
        h.movie('7', playlist: 'b', host: 'dos'),
      ]);
      await h.settle();
      expect(await h.service.all(), hasLength(2));
      final b = await h.service.findByContentId('7', playlistId: 'b');
      expect(b!.url, contains('dos'));
      AppState.currentPlaylist = Playlist(
          id: 'c', name: 'C', type: PlaylistType.xtream, createdAt: DateTime(2026));
      expect(await h.service.findByContentId('7'), isNull,
          reason: 'la 7 de otra lista no es esta película');
    });
  });

  group('grupo', () {
    const ids = ['1', '2', '3', '4'];

    test('progreso agregado y cancelar lo que falta', () async {
      await h.account('p', 5);
      await h.service.enqueueAll([for (final i in ids) h.movie(i)]);
      await h.settle();
      await h.engine.finish(await idOf('1'));
      h.engine.progress(await idOf('2'), 0.5, total: 100);
      await h.settle();
      var g = await h.service.groupProgress(ids, playlistId: 'p');
      expect((g.requested, g.complete, g.downloading, g.queued), (4, 1, 2, 1));
      expect(g.fraction, closeTo(1.5 / 4, 0.001));
      expect(g.active, isTrue);

      final starts = h.engine.started.length;
      await h.service.cancelAll(ids, playlistId: 'p');
      await h.settle();
      expect(await h.statuses(), {'1': 'complete'});
      expect(h.engine.started, hasLength(starts),
          reason: 'cancelar todo no debe ir arrancando las siguientes');
      g = await h.service.groupProgress(ids, playlistId: 'p');
      expect((g.complete, g.pending), (1, 0));
    });

    test('pausar y reanudar todas', () async {
      await h.account('p', 5);
      await h.service.enqueueAll([for (final i in ids) h.movie(i)]);
      await h.settle();
      await h.service.pauseAll(ids);
      await h.settle();
      expect((await h.statuses()).values.toSet(), {'paused'});
      expect(h.engine.running, isEmpty);
      await h.service.resumeAll(ids);
      await h.settle();
      expect(h.engine.running, hasLength(2));
    });
  });

  group('conexiones de la cuenta', () {
    test('se deja una libre para ver', () {
      expect(downloadSlots(limit: 1, playing: false), 1);
      expect(downloadSlots(limit: 1, playing: true), 0);
      expect(downloadSlots(limit: 2, playing: false), 1);
      expect(downloadSlots(limit: 2, playing: true), 1);
      expect(downloadSlots(limit: 4, playing: true), 3);
    });

    test('grabando por detrás, una menos: ver + grabar + descargas nunca '
        'pasan del tope', () {
      // Cuenta de 3: ver (1) + grabar (1) + 1 descarga.
      expect(downloadSlots(limit: 3, playing: true, recording: true), 1);
      expect(downloadSlots(limit: 3, playing: false, recording: true), 1);
      // Cuenta de 2: ver + grabar la llenan.
      expect(downloadSlots(limit: 2, playing: true, recording: true), 0);
      // Cuenta de 1: la grabación es la conexión.
      expect(downloadSlots(limit: 1, playing: false, recording: true), 0);
      for (var limit = 1; limit <= 6; limit++) {
        final slots =
            downloadSlots(limit: limit, playing: true, recording: true);
        expect(slots, greaterThanOrEqualTo(0));
        if (limit >= 2) expect(slots + 2, lessThanOrEqualTo(limit));
      }
    });

    test('cuenta desconocida: de una en una', () async {
      await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
      await h.settle();
      expect(h.engine.running, hasLength(1));
    });

    test('con una conexión, ver un canal aparta la descarga y luego sigue',
        () async {
      await h.account('p', 1);
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect((await h.row('1')).status, 'downloading');

      h.watching = [
        const ActivePlayback(contentId: 'canal', url: 'http://panel/u/p/99'),
      ];
      await h.service.tick();
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.playing});
      expect(h.engine.running, isEmpty);
      await h.service.tick();
      expect(h.engine.started, hasLength(1));

      h.watching = [];
      await h.service.tick();
      await h.settle();
      expect(await h.statuses(), {'1': 'downloading'});
      expect(h.engine.started, hasLength(2));
    });

    test('ver algo descargado, o de otra cuenta, no estorba', () async {
      await h.account('p', 1);
      await h.service.enqueueAll([h.movie('1')]);
      h.watching = [
        const ActivePlayback(contentId: 'x', localPath: '/x.mkv'),
        const ActivePlayback(contentId: 'y', url: 'http://otro/movie/z/z/1.mp4'),
      ];
      await h.settle();
      expect(await h.statuses(), {'1': 'downloading'});
    });

    test('enviar a la TV de la misma lista también ocupa la conexión', () async {
      await h.account('p', 1);
      h.watching = [const ActivePlayback(contentId: 'x', playlistId: 'p')];
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.playing});
      expect(h.engine.started, isEmpty);
    });

    test('yieldTo suelta la conexión antes de abrir el vídeo', () async {
      await h.account('p', 1);
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      await h.service.yieldTo('http://panel/movie/u/p/5.mkv');
      await h.settle();
      expect(h.engine.running, isEmpty,
          reason: 'la cola no recupera el hueco antes de que abra el vídeo');
      // El vídeo no llegó a abrirse: la descarga no se queda parada.
      h.now = h.now.add(const Duration(seconds: 16));
      await h.settle();
      expect(h.engine.running, hasLength(1));
    });

    test('yieldTo espera a que el servidor suelte, aunque la cola se adelante',
        () async {
      DownloadService.providerRelease = const Duration(milliseconds: 300);
      await h.account('p', 1);
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      h.watching = [
        const ActivePlayback(contentId: '5', url: 'http://panel/movie/u/p/5.mkv'),
      ];
      await h.service.tick();
      await h.settle();
      expect(h.engine.running, isEmpty);
      final clock = Stopwatch()..start();
      await h.service.yieldTo('http://panel/movie/u/p/5.mkv');
      expect(clock.elapsedMilliseconds, greaterThan(150));
      clock.reset();
      await h.service.yieldTo('http://panel/movie/u/p/5.mkv');
      await h.service.yieldTo('http://otro/movie/u/p/5.mkv');
      await h.service.yieldTo('/data/x.mkv');
      expect(clock.elapsedMilliseconds, lessThan(100), reason: 'solo una vez');
    });

    test('la cuenta sale de la dirección, sin la contraseña', () {
      expect(accountKeyOf('http://H.com:80/movie/ana/secreta/1.mkv'), 'h.com|ana');
      expect(accountKeyOf('http://h.com/ana/secreta/9.ts'), 'h.com|ana');
      expect(accountKeyOf('http://h.com/get.php?username=ana&password=x'),
          'h.com|ana');
      expect(accountKeyOf('http://h.com/cine/uno.mp4'), 'h.com');
      expect(accountKeyOf('/data/x.mkv'), isNull);
      expect(sameAccount('h.com|ana', 'h.com|leo'), isFalse);
      expect(sameAccount('h.com|ana', 'h.com'), isTrue);
    });
  });

  group('red', () {
    test('solo Wi-Fi: con datos espera; al volver el Wi-Fi, sigue', () async {
      h.net = DownloadNetwork.mobile;
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.wifi});
      expect(h.engine.started, isEmpty);
      h.net = DownloadNetwork.wifi;
      await h.settle();
      expect(await h.statuses(), {'1': 'downloading'});
      expect(h.engine.started.single.wifiOnly, isTrue);
    });

    test('perder el Wi-Fi a mitad la aparta', () async {
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      h.net = DownloadNetwork.mobile;
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.wifi});
      expect(h.engine.running, isEmpty);
    });

    test('permiso para una sola, o ajuste apagado: usa datos', () async {
      h.net = DownloadNetwork.mobile;
      await h.service.enqueueAll([h.movie('1')], anyNetwork: true);
      await h.settle();
      expect(h.engine.started.single.wifiOnly, isFalse);
      await h.engine.finish(await idOf('1'));
      await h.settle();
      await h.service.enqueueAll([h.movie('2')]);
      await h.settle();
      expect((await h.statuses())['2'], DownloadWait.wifi);
      await dlWifiOnly.write(false);
      await h.settle();
      expect((await h.statuses())['2'], 'downloading');
    });

    test('en la TV el ajuste no se aplica', () async {
      h
        ..tv = true
        ..net = DownloadNetwork.mobile;
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect(h.engine.running, hasLength(1));
    });

    test('un corte se reintenta con pausa y se rinde al cuarto', () async {
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      final id = await idOf('1');
      for (var i = 1; i <= 3; i++) {
        h.engine.fail(id);
        await h.settle();
        expect(await h.statuses(), {'1': DownloadWait.retry});
        expect(h.engine.started, hasLength(i), reason: 'no insiste enseguida');
        h.now = h.now.add(const Duration(minutes: 6));
        await h.settle();
        expect(h.engine.started, hasLength(i + 1));
      }
      h.engine.fail(id);
      await h.settle();
      h.now = h.now.add(const Duration(days: 1));
      await h.settle();
      expect((await h.row('1')).status, 'failed');
      expect(h.engine.started, hasLength(4));
    });

    test('quedarse sin red no gasta intentos', () async {
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      for (var i = 0; i < 6; i++) {
        h.net = DownloadNetwork.offline;
        h.engine.fail(await idOf('1'));
        await h.settle();
        expect(await h.statuses(), {'1': DownloadWait.network});
        h.net = DownloadNetwork.wifi;
        await h.settle();
      }
      expect(await h.statuses(), {'1': 'downloading'});
    });
  });

  group('el proveedor se queja', () {
    test('un 403 hace descansar a toda la cuenta', () async {
      await h.account('p', 5);
      await h.service.enqueueAll([for (var i = 1; i <= 5; i++) h.movie('$i')]);
      await h.settle();
      h.engine.fail(await idOf('1'), http: 403);
      await h.settle();
      expect((await h.statuses())['1'], DownloadWait.provider);
      expect((await h.statuses())['3'], DownloadWait.provider);
      expect(h.engine.started, hasLength(2));
      h.now = h.now.add(const Duration(minutes: 6));
      await h.settle();
      expect(h.engine.started, hasLength(3));
    });

    test('tras tres rechazos se da por fallida; reintentar a mano la repite',
        () async {
      await h.service.enqueueAll([h.movie('1')]);
      for (var i = 0; i < 3; i++) {
        await h.settle();
        h.engine.fail(await idOf('1'), http: 429);
        await h.settle();
        h.now = h.now.add(const Duration(hours: 2));
      }
      await h.settle();
      expect((await h.row('1')).error, 'http:429');
      expect(h.engine.started, hasLength(3));
      await h.service.retry(await idOf('1'));
      await h.settle();
      expect((await h.row('1')).status, 'downloading');
    });

    test('404 en Xtream prueba otra extensión; en M3U, no', () async {
      await h.service.enqueueAll([
        h.movie('1'),
        h.movie('2', url: 'http://lista/cine/dos.mkv'),
      ]);
      await h.settle();
      h.engine.fail(await idOf('1'), http: 404);
      await h.settle();
      expect((await h.row('1')).url, endsWith('/1.avi'));
      expect(h.engine.started.last.url, endsWith('/1.avi'));
      h.engine.fail(await idOf('2'), http: 404);
      await h.settle();
      expect((await h.row('2')).error, 'http:404');
    });

    test('una página de error no se da por descargada', () async {
      await h.service
          .enqueueAll([h.movie('2', url: 'http://lista/cine/dos.mkv')]);
      await h.settle();
      final f = await h.engine
          .finish(await idOf('2'), bytes: '<html>caducada'.codeUnits);
      await h.settle();
      expect((await h.row('2')).error, 'server_error_page');
      expect(f.existsSync(), isFalse);
    });
  });

  group('M3U', () {
    Future<void> series() async {
      await h.db.into(h.db.m3uSeries).insert(M3uSeriesCompanion.insert(
          playlistId: 'm', seriesId: 's', name: 'La costa'));
      for (var e = 1; e <= 3; e++) {
        final url = 'http://lista/costa/$e.mp4';
        await h.db.into(h.db.m3uItems).insert(M3uItemsCompanion.insert(
            id: 'item$e', playlistId: 'm', url: url, contentType: 2));
        await h.db.into(h.db.m3uEpisodes).insert(M3uEpisodesCompanion.insert(
            playlistId: 'm',
            seriesId: 's',
            seasonNumber: 1,
            episodeNumber: e,
            name: 'Capítulo $e',
            url: url));
      }
    }

    test('se encuentra por entrada o por dirección, y saca la extensión',
        () async {
      await h.service.enqueueAll([
        h.movie('item1', playlist: 'm', url: 'http://lista/cine/uno.mp4?t=1'),
      ]);
      await h.settle();
      final byUrl =
          await h.service.findByContentId('http://lista/cine/uno.mp4?t=1');
      expect(byUrl!.contentId, 'item1');
      expect(byUrl.ext, 'mp4');
      expect(h.engine.started.single.fileName, endsWith('.mp4'));
    });

    test('pedida por su dirección, se guarda con el número de su entrada',
        () async {
      await series();
      const url = 'http://lista/costa/1.mp4';
      await h.service.enqueueAll([h.movie(url, playlist: 'm', url: url)]);
      expect((await h.service.all()).single.contentId, 'item1');
      final again =
          await h.service.enqueueAll([h.movie(url, playlist: 'm', url: url)]);
      expect(again.alreadyThere, 1);
    });

    test('una emisión por fragmentos se rechaza, se anuncie o no', () async {
      final batch = await h.service.enqueueAll([
        h.movie('1', url: 'http://lista/cine/uno.m3u8'),
        h.movie('2', url: 'http://lista/ver/dos'),
      ]);
      expect((batch.added, batch.unsupported), (1, 1));
      await h.settle();
      await h.engine.finish(await idOf('2'), bytes: '#EXTM3U\n#EXT-X'.codeUnits);
      await h.settle();
      expect((await h.row('2')).error, 'unsupported');
    });

    test('descargas inteligentes: al ver un episodio entra el siguiente',
        () async {
      await series();
      await dlSmart.write(true);
      final f = h.file('e1.mp4');
      await h.insert(
          contentId: 'item1',
          playlist: 'm',
          type: 'series',
          path: f.path,
          url: 'http://lista/costa/1.mp4');
      for (var i = 0; i < 3; i++) {
        await h.service.markWatchedAndMaybeDelete(
            'item1', const Duration(minutes: 96), const Duration(minutes: 100));
      }
      await h.settle();
      final next = await h.row('item2');
      expect(next.url, 'http://lista/costa/2.mp4');
      expect(next.title, contains('La costa'));
      expect(next.title, contains('Capítulo 2'));
      expect(await h.service.all(), hasLength(2), reason: 'solo una vez');
      expect(f.existsSync(), isTrue, reason: 'borrar es otro ajuste');
    });
  });

  test('descargas inteligentes en Xtream: siguiente temporada incluida',
      () async {
    await dlSmart.write(true);
    for (final (id, s, e) in [('10', 1, 1), ('11', 1, 2), ('20', 2, 1)]) {
      await h.db.into(h.db.episodes).insert(EpisodesCompanion.insert(
            seriesId: 's',
            episodeId: id,
            episodeNum: e,
            title: 'Capítulo $id',
            season: s,
            playlistId: 'p',
            containerExtension: const Value('mp4'),
          ));
    }
    await h.insert(
        contentId: '11',
        type: 'series',
        path: h.file('11.mp4').path,
        url: 'http://panel/series/u/p/11.mp4');
    await h.service.markWatchedAndMaybeDelete(
        '11', const Duration(minutes: 99), const Duration(minutes: 100));
    expect((await h.row('20')).url, 'http://panel/series/u/p/20.mp4');
    // La última no tiene siguiente.
    await (h.db.update(h.db.downloads)..where((d) => d.contentId.equals('20')))
        .write(const DownloadsCompanion(status: Value('complete')));
    await h.service.markWatchedAndMaybeDelete(
        '20', const Duration(minutes: 99), const Duration(minutes: 100));
    expect(await h.service.all(), hasLength(2));
  });

  group('sitio', () {
    test('cuenta el espacio libre real y deja una reserva', () {
      DownloadFit fit({int need = 0, int used = 0, int quota = 0, int? free}) =>
          downloadFits(
              needBytes: need, usedBytes: used, quotaBytes: quota, freeBytes: free);
      expect(fit(need: 4 * gb, free: 6 * gb), DownloadFit.ok);
      expect(fit(need: 4 * gb, free: 4 * gb), DownloadFit.space);
      expect(fit(need: 4 * gb, used: 8 * gb, quota: 10 * gb, free: 99 * gb),
          DownloadFit.quota);
      expect(fit(need: 4 * gb), DownloadFit.ok, reason: 'no se pudo saber');
    });

    test('el tamaño se conoce al empezar: si pasa del tope, espera', () async {
      await dlQuotaGb.write(5);
      await h.insert(contentId: 'vieja', bytes: 3 * gb, path: '/x');
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      h.engine.progress(await idOf('1'), 0.01, total: 4 * gb);
      await h.settle();
      expect((await h.statuses())['1'], DownloadWait.quota);
      await h.settle();
      expect(h.engine.started, hasLength(1),
          reason: 'ya se sabe lo que ocupa: no se vuelve a conectar');
      expect((await h.statuses())['vieja'], 'complete',
          reason: 'lo no visto no se borra para hacer sitio');
      await dlQuotaGb.write(20);
      await h.settle();
      expect((await h.statuses())['1'], 'downloading');
    });

    test('sin sitio en el disco espera, y sigue al liberarse', () async {
      h.storage.free = 3 * gb;
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      h.engine.progress(await idOf('1'), 0.01, total: 4 * gb);
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.space});
      h.storage.free = 9 * gb;
      await h.settle();
      expect(await h.statuses(), {'1': 'downloading'});
    });

    test('dos a la vez no se reparten el mismo hueco', () async {
      await h.account('p', 5);
      h.storage.free = 6 * gb;
      await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
      await h.settle();
      h.engine.progress(await idOf('1'), 0, total: 4 * gb);
      await h.settle();
      h.engine.progress(await idOf('2'), 0, total: 4 * gb);
      await h.settle();
      expect(await h.statuses(),
          {'1': 'downloading', '2': DownloadWait.space});
    });

    test('con «borrar al terminar», lo visto deja sitio; lo que suena, no',
        () async {
      await dlQuotaGb.write(10);
      await dlDeleteWatched.write(true);
      final suena = h.file('a.mkv'), vista = h.file('b.mkv');
      await h.insert(
          contentId: 'suena',
          bytes: 4 * gb,
          watched: true,
          path: suena.path,
          addedAt: 1);
      await h.insert(
          contentId: 'vista',
          bytes: 4 * gb,
          watched: true,
          path: vista.path,
          addedAt: 2);
      h.watching = [
        ActivePlayback(contentId: 'suena', localPath: suena.path),
      ];
      await h.insert(
          contentId: '1', status: 'queued', total: 4 * gb, addedAt: 3);
      await h.settle();
      expect(await h.statuses(), {'suena': 'complete', '1': 'downloading'});
      expect(suena.existsSync(), isTrue);
      expect(vista.existsSync(), isFalse);
    });

    test('lee df aunque el nombre del dispositivo sea largo', () {
      expect(
          DownloadStorage.parseDf('Filesystem 1K-blocks Used Available Use% '
              'Mounted on\n/dev/block/dm-42 100 60 40 60% /data'),
          40 * 1024);
      expect(DownloadStorage.parseDf('df: /x: No such file'), isNull);
    });
  });

  group('unidades', () {
    test('en la TV, al USB se escribe directamente', () async {
      h.tv = true;
      h.storage.units['1A2B-3C4D'] = 50 * gb;
      await dlLocation.write('1A2B-3C4D');
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect(h.engine.started, isEmpty);
      expect(h.direct.started.single.path, contains('1A2B-3C4D'));
      expect((await h.row('1')).filePath, endsWith('.part'));
    });

    test('sin la unidad elegida espera; no llena la memoria interna', () async {
      await dlLocation.write('1A2B-3C4D');
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.storage});
      expect(h.engine.started, isEmpty);
    });

    test('la unidad sale de la ruta', () {
      expect(DownloadStorage.volumeIdOf('/storage/1A2B-3C4D/Android/data/x'),
          '1A2B-3C4D');
      expect(DownloadStorage.volumeIdOf('/storage/emulated/0/Android'), isNull);
      expect(DownloadStorage.volumeIdOf('/data/user/0/x'), isNull);
    });
  });

  group('reanudar', () {
    test('pausar conserva lo bajado y reanudar respeta la cola', () async {
      await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
      await h.settle();
      final id = await idOf('1');
      h.engine.progress(id, 0.4, total: 1000);
      await h.settle();
      await h.service.pause(id);
      await h.settle();
      final row = await h.row('1');
      expect((row.status, row.bytesDownloaded), ('paused', 400));
      expect((await h.statuses())['2'], 'downloading');
      await h.service.resume(id);
      await h.settle();
      expect((await h.statuses())['1'], 'queued', reason: 'cuenta de una');
      await h.engine.finish(await idOf('2'));
      await h.settle();
      expect((await h.statuses())['1'], 'downloading');
      expect((await h.row('1')).bytesDownloaded, 400);
    });

    test('si el servidor no sabe continuar, empezará de cero', () async {
      h.engine.canResume = false;
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      h.engine.progress(await idOf('1'), 0.4, total: 1000);
      await h.settle();
      await h.service.pause(await idOf('1'));
      await h.settle();
      final row = await h.row('1');
      expect((row.status, row.bytesDownloaded), ('paused', 0));
    });

    test('tras cerrarse la app, lo interrumpido vuelve solo a la cola',
        () async {
      await h.account('p', 5);
      await h.insert(
          contentId: 'muerta',
          status: 'downloading',
          bytes: 300,
          total: 1000,
          taskId: 'dl_1',
          addedAt: 1);
      final viva = await h.insert(
          contentId: 'viva', status: 'downloading', taskId: 'dl_2', addedAt: 2);
      await h.insert(contentId: 'pausada', status: 'paused', addedAt: 3);
      h.engine.survivors = {viva};
      h.service.ensureListening();
      await h.settle();
      expect(await h.statuses(), {
        'muerta': 'downloading',
        'viva': 'downloading',
        'pausada': 'paused',
      });
      expect(h.engine.started.single.title, 'Fila muerta');
    });

    test('la que iba al USB sigue en su archivo aunque cambie el ajuste',
        () async {
      h.storage.units['USB'] = 50 * gb;
      final half = '${h.dir.path}/USB/Película (1).mkv.part';
      await h.insert(
          contentId: '1',
          status: 'downloading',
          bytes: 300,
          total: 1000,
          taskId: 'df_1',
          path: half);
      h.service.ensureListening();
      await h.settle();
      expect(h.direct.started.single.path,
          half.replaceFirst('.part', ''));
    });

    test('con la unidad desconectada, lo que iba a medias la espera', () async {
      await h.insert(
          contentId: '1',
          status: 'queued',
          taskId: 'df_1',
          path: '/storage/1A2B-3C4D/x/Película (1).mkv.part');
      await h.settle();
      expect(await h.statuses(), {'1': DownloadWait.storage});
      expect(h.direct.started, isEmpty);
    });

    test('un motor que no confirma no bloquea la cola', () async {
      h.engine.confirmStops = false;
      await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
      await h.settle();
      await h.service.pause(await idOf('1'));
      await h.settle();
      expect((await h.statuses())['2'], 'queued');
      h.now = h.now.add(const Duration(seconds: 11));
      await h.settle();
      expect((await h.statuses())['2'], 'downloading');
    });

    test('una pausa del sistema no cuenta como del usuario', () async {
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      await h.engine.pause(await idOf('1'));
      await h.settle();
      expect((await h.row('1')).status, 'downloading');
    });
  });

  group('borrar', () {
    Future<File> seen(String id) async {
      final f = h.file('$id.mkv');
      await h.insert(contentId: id, bytes: 10, path: f.path);
      return f;
    }

    Future<void> watch(String id) => h.service.markWatchedAndMaybeDelete(
        id, const Duration(minutes: 96), const Duration(minutes: 100));

    test('por defecto, ver no borra', () async {
      final f = await seen('1');
      await watch('1');
      expect(f.existsSync(), isTrue);
      expect((await h.row('1')).watched, isTrue);
    });

    test('«borrar al terminar» nunca borra lo que se está reproduciendo',
        () async {
      await dlDeleteWatched.write(true);
      final f = await seen('1');
      h.watching = [ActivePlayback(contentId: '1', localPath: f.path)];
      await watch('1');
      await h.service.tick();
      expect(f.existsSync(), isTrue);
      expect(await dlPendingDelete.read(), hasLength(1));
      h.watching = [];
      await h.service.tick();
      expect(f.existsSync(), isFalse);
      expect(await h.service.all(), isEmpty);
      expect(await dlPendingDelete.read(), isEmpty);
    });

    test('si la app se cierra viéndolo, se borra al volver a abrir', () async {
      await dlDeleteWatched.write(true);
      final f = await seen('1');
      h.watching = [ActivePlayback(contentId: '1', localPath: f.path)];
      await watch('1');
      await h.service.disposeForTesting();
      h.watching = [];
      final again = h.build()..ensureListening();
      addTearDown(again.disposeForTesting);
      await again.settle();
      expect(f.existsSync(), isFalse);
    });

    test('encender el ajuste no borra lo visto antes', () async {
      final f = await seen('1');
      await watch('1');
      await dlDeleteWatched.write(true);
      h.service.ensureListening();
      await h.settle();
      expect(f.existsSync(), isTrue);
    });

    test('a mano tampoco, ni enviándolo a la TV: espera', () async {
      final f = await seen('1');
      h.watching = [const ActivePlayback(contentId: '1', localPath: '')];
      expect(await h.service.delete(await idOf('1')), isFalse);
      expect(f.existsSync(), isTrue);
      h.watching = [];
      await h.service.tick();
      expect(f.existsSync(), isFalse);
    });

    test('la que baja: se para el motor y no deja archivo', () async {
      await h.service.enqueueAll([h.movie('1')]);
      await h.settle();
      final id = await idOf('1');
      expect(await h.service.delete(id), isTrue);
      expect(h.engine.canceled, [id]);
      // Terminó justo a la vez.
      final f = await h.engine.finish(id);
      await h.settle();
      expect(f.existsSync(), isFalse);
      expect(await h.service.all(), isEmpty);
    });
  });

  test('en la TV solo se ofrece con la vista previa y 2 GB libres', () async {
    expect(await h.service.isOffered(), isTrue, reason: 'móvil');
    h.tv = true;
    expect(await h.service.isOffered(), isFalse);
    await h.service.enablePreview();
    expect(await h.service.isOffered(), isTrue);
    h.storage.free = gb;
    expect(await h.service.isOffered(), isFalse);
  });

  test('sin red solo se abre en Descargas si hay algo que ver', () async {
    h.net = DownloadNetwork.offline;
    expect(await h.service.shouldOpenOffline(), isFalse);
    await h.insert(contentId: '1');
    expect(await h.service.shouldOpenOffline(), isTrue);
    expect(h.service.offline.value, isTrue);
    h.net = DownloadNetwork.wifi;
    expect(await h.service.shouldOpenOffline(), isFalse);
  });
}
