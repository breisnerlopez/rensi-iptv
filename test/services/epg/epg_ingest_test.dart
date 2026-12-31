import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/epg_database.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

import 'epg_test_support.dart';

const _hour = 3600, _day = 86400;

void main() {
  setUpAll(loadTestSqlite);

  late Directory dir;
  late String db;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('epg');
    db = '${dir.path}/epg.db';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<EpgIngestResult> ingest(EpgIngestRequest r) =>
      EpgIngestJob.start(r).result;

  T read<T>(T Function(EpgDatabase) f) {
    final d = EpgDatabase.open(db);
    try {
      return f(d);
    } finally {
      d.close();
    }
  }

  File guide(String name, String body) =>
      File('${dir.path}/$name')..writeAsStringSync('<tv>$body</tv>');

  String prog(String ch, int start, int? stop, String title, {String? desc}) =>
      '<programme channel="$ch" start="${xmltvTime(start)}"'
      '${stop == null ? '' : ' stop="${xmltvTime(stop)}"'}>'
      '<title>$title</title>${desc == null ? '' : '<desc>$desc</desc>'}'
      '</programme>';

  test('guarda solo lo que la lista usa y dentro de la ventana', () async {
    final f = guide('g.xml', [
      '<channel id="canal1.es"><display-name>Uno</display-name></channel>',
      '<channel id="otro.es"><display-name>Otro</display-name></channel>',
      '<channel id="z"><display-name>ES: Canal 2 FHD</display-name></channel>',
      prog('canal1.es', noon - 3 * _day, noon - 3 * _day + 60, 'Viejo'),
      prog('canal1.es', noon - _hour, noon + _hour, 'Ahora', desc: 'Texto'),
      prog('canal1.es', noon + _hour, null, 'Sin final'),
      prog('canal1.es', noon + 2 * _hour, noon + 3 * _hour, 'Luego'),
      prog('canal1.es', noon + 30 * _day, noon + 31 * _day, 'Lejano'),
      prog('otro.es', noon, noon + _hour, 'Ajeno'),
      prog('z', noon, noon + _hour, 'Por nombre'),
    ].join());
    final r = await ingest(ingestRequest(db, f.uri.toString(),
        [channel(1), channel(2, guideId: ''), channel(3)]));
    expect(r.programmes, 4);
    expect(r.channels, 3);
    read((d) {
      final all = d.range('pl', null, 0, noon + 40 * _day);
      expect(all.keys, {'1', '2'}, reason: 'el 3 no tiene guía');
      expect(all['1']!.map((p) => p.title), ['Ahora', 'Sin final', 'Luego']);
      expect(all['1']![1].end, noon + 2 * _hour);
      expect(all['2']!.single.title, 'Por nombre');
      expect(d.body(all['1']!.first.textId!), (null, 'Texto'));
      final s = d.statuses().single;
      expect((s.channels, s.matched, s.programmes), (3, 2, 4));
      expect(s.error, isNull);
      expect(d.guideChannels('otro').single.guideId, 'otro.es',
          reason: 'los no usados siguen ahí para asignarlos a mano');
      expect(d.linkOf('pl', '1')!.$2, EpgMatchKind.id);
      expect(d.linkOf('pl', '2')!.$2, EpgMatchKind.name);
    });
  });

  test('gzip y xz sin que el nombre lo diga; varios miembros gzip', () async {
    final a = '<tv><channel id="canal1.es"/>'
        '${prog('canal1.es', noon, noon + _hour, 'Uno')}';
    final b = '${prog('canal1.es', noon + _hour, noon + 2 * _hour, 'Dos')}</tv>';
    final f = File('${dir.path}/g')
      ..writeAsBytesSync([
        ...gzip.encode(utf8.encode(a)),
        ...gzip.encode(utf8.encode(b)),
      ]);
    expect(
        (await ingest(ingestRequest(db, f.uri.toString(), [channel(1)])))
            .programmes,
        2);
    if (File('/usr/bin/xz').existsSync()) {
      final plain = File('${dir.path}/p')..writeAsStringSync('$a$b');
      Process.runSync('xz', [plain.path]);
      final r = await ingest(ingestRequest(
          db, File('${dir.path}/p.xz').uri.toString(), [channel(1)]));
      expect(r.programmes, 2);
    }
  });

  test('una guía nueva sustituye a la anterior y conserva el pasado que esta '
      'ya no trae (archivo)', () async {
    final ch = [channel(1, archive: 5)];
    final f = guide('a.xml',
        '<channel id="canal1.es"/>'
        '${prog('canal1.es', noon - 2 * _day, noon - 2 * _day + _hour, 'Anteayer')}'
        '${prog('canal1.es', noon + _hour, noon + 2 * _hour, 'Cancelado')}');
    await ingest(ingestRequest(db, f.uri.toString(), ch));
    final g = guide('b.xml',
        '<channel id="canal1.es"/>'
        '${prog('canal1.es', noon + _hour + 600, noon + 2 * _hour, 'Nuevo')}');
    await ingest(ingestRequest(db, g.uri.toString(), ch));
    read((d) {
      final p = d.range('pl', null, 0, noon + _day)['1']!;
      expect(p.map((e) => e.title), ['Anteayer', 'Nuevo']);
      expect(d.search('cancelado', 0, noon + _day), isEmpty);
    });
    // Cinco días después, lo de anteayer ya no se conserva.
    final later = guide('c.xml',
        prog('canal1.es', noon + 5 * _day, noon + 5 * _day + _hour, 'Luego'));
    await ingest(
        ingestRequest(db, later.uri.toString(), ch, now: noon + 5 * _day));
    read((d) => expect(
        d.range('pl', null, 0, noon + 6 * _day)['1']!.map((e) => e.title),
        ['Nuevo', 'Luego']));
  });

  test('un fallo o una descarga cortada dejan la guía anterior', () async {
    final f = guide('a.xml',
        '<channel id="canal1.es"/>${prog('canal1.es', noon, noon + _hour, 'Bueno')}');
    await ingest(ingestRequest(db, f.uri.toString(), [channel(1)]));
    for (final (body, code) in [
      ('<html>Forbidden</html>', 'parse'),
      ('<tv><channel id="canal1.es"/>${prog('canal1.es', noon, noon + 60, 'Roto')}', 'network'),
      ('', 'network'),
    ]) {
      final bad = File('${dir.path}/bad')..writeAsStringSync(body);
      await expectLater(
          ingest(ingestRequest(db, bad.uri.toString(), [channel(1)])),
          throwsA(isA<EpgIngestException>()
              .having((e) => e.code, 'code', code)));
      read((d) {
        expect(d.range('pl', null, 0, noon + _day)['1']!.single.title, 'Bueno');
        expect(d.statuses().single.error, code);
        expect(d.statuses().single.lastSuccess, isNotNull);
      });
    }
  });

  test('cancelar a mitad: termina enseguida y no toca nada', () async {
    final f = guide('a.xml',
        '<channel id="canal1.es"/>${prog('canal1.es', noon, noon + _hour, 'Bueno')}');
    final ch = [for (var i = 1; i <= 400; i++) channel(i)];
    await ingest(ingestRequest(db, f.uri.toString(), ch));
    final big = File('${dir.path}/big.xml');
    writeXmltv(big, channels: 400, from: noon, hours: 7 * 24);
    final job = EpgIngestJob.start(ingestRequest(db, big.uri.toString(), ch));
    await job.progress.first;
    final watch = Stopwatch()..start();
    job.cancel();
    await expectLater(
        job.result,
        throwsA(isA<EpgIngestException>()
            .having((e) => e.code, 'code', 'cancelled')));
    expect(watch.elapsedMilliseconds, lessThan(5000));
    read((d) {
      expect(d.range('pl', null, 0, noon + 9 * _day).keys, {'1'});
      expect(d.range('pl', null, 0, noon + 9 * _day)['1']!.single.title,
          'Bueno');
      expect(d.statuses().single.error, isNull);
      expect(d.guideChannels('').length, 1, reason: 'lo a medias, barrido');
    });
  });

  group('por red', () {
    late HttpServer server;
    late List<HttpHeaders> seen;
    late FutureOr<void> Function(HttpRequest) answer;
    setUp(() async {
      seen = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        seen.add(r.headers);
        await answer(r);
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));
    String url() => 'http://127.0.0.1:${server.port}/xmltv.php?password=s3cr3t';

    test('304: no vuelve a descargar; con otros canales, sí', () async {
      answer = (r) {
        if (r.headers.value('if-none-match') == '"v1"') {
          r.response.statusCode = 304;
          return;
        }
        r.response.headers.set('etag', '"v1"');
        r.response.add(gzip.encode(utf8.encode('<tv><channel id="canal1.es"/>'
            '${prog('canal1.es', noon, noon + _hour, 'Uno')}</tv>')));
      };
      expect((await ingest(ingestRequest(db, url(), [channel(1)]))).unchanged,
          isFalse);
      final again = await ingest(ingestRequest(db, url(), [channel(1)]));
      expect(again.unchanged, isTrue);
      expect(again.programmes, 1);
      final other =
          await ingest(ingestRequest(db, url(), [channel(1), channel(2)]));
      expect(other.unchanged, isFalse,
          reason: 'el filtro cambió: hace falta el archivo entero');
      expect(seen.last.value('if-none-match'), isNull);
      expect(seen.first.value('user-agent'), contains('VLC'));
    });

    test('un rechazo guarda el código y el plazo que pide el panel', () async {
      answer = (r) {
        r.response.statusCode = 429;
        r.response.headers.set('retry-after', '7200');
      };
      await expectLater(
          ingest(ingestRequest(db, url(), [channel(1)])),
          throwsA(isA<EpgIngestException>()
              .having((e) => e.code, 'code', 'http')
              .having((e) => e.detail, 'detail', '429')));
      read((d) {
        final s = d.statuses().single;
        expect(epgSeconds(s.retryAfter!), noon + 7200);
        expect(s.lastSuccess, isNull);
      });
      expect(File(db).readAsStringSync(encoding: latin1),
          isNot(contains('s3cr3t')),
          reason: 'la base no guarda credenciales');
    });
  });

  test('base dañada: se rehace sola', () async {
    File(db).writeAsStringSync('esto no es sqlite' * 100);
    read((d) => expect(d.statuses(), isEmpty));
  });

  test('desfase de la fuente y del canal, sin volver a descargar', () async {
    final f = guide('a.xml',
        '<channel id="canal1.es"/>${prog('canal1.es', noon, noon + _hour, 'P')}');
    await ingest(ingestRequest(db, f.uri.toString(), [channel(1)]));
    read((d) {
      d.relink(
        'pl',
        [
          const EpgChannelRef(
              id: '1', key: '1', name: '', guideId: 'canal1.es',
              shiftSeconds: 3600),
        ],
        sources: const [EpgSourceConfig(id: 'xmltv', shiftMinutes: -120)],
        now: noon,
      );
      final p = d.range('pl', null, 0, noon + _day)['1']!.single;
      expect((p.start, p.end), (noon - _hour, noon));
      expect(d.nowNext('pl', ['1'], noon - 1800)['1']!.now!.title, 'P');
      expect(d.nowNext('pl', ['1'], noon + 60)['1']!.now, isNull);
    });
  });
}
