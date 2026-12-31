import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/epg_database.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

import 'epg_test_support.dart';

const _h = 3600, _day = 86400;

/// Cuándo una guía nueva sustituye a la anterior (revisión, 1, 7, 8 y 9).
void main() {
  setUpAll(loadTestSqlite);

  late Directory dir;
  late String db;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('epg_replace');
    db = '${dir.path}/epg.db';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  T read<T>(T Function(EpgDatabase) f) {
    final d = EpgDatabase.open(db);
    try {
      return f(d);
    } finally {
      d.close();
    }
  }

  String prog(int ch, int s, String t) =>
      '<programme channel="canal$ch.es" start="${xmltvTime(s)}" '
      'stop="${xmltvTime(s + _h)}"><title>$t</title></programme>';

  /// Código del fallo, o null si se sustituyó. Siempre la MISMA dirección, como
  /// un proveedor de verdad.
  Future<String?> serve(String body,
      {int? now, List<EpgChannelRef>? channels, int? free}) async {
    final f = File('${dir.path}/guia.xml')..writeAsBytesSync(utf8.encode(body));
    final r = ingestRequest(db, f.uri.toString(), channels ?? [channel(1)],
        now: now);
    try {
      await EpgIngestJob.start(EpgIngestRequest(
        databasePath: db,
        source: r.source,
        url: r.url,
        sources: r.sources,
        playlists: r.playlists,
        now: r.now,
        setup: r.setup,
        freeBytes: free,
      )).result;
      return null;
    } on EpgIngestException catch (e) {
      return e.code;
    }
  }

  List<String> titles(String key, int now) => read((d) => [
        for (final p in d.range('pl', null, now, now + 9 * _day)[key] ??
            const <EpgProgramme>[])
          p.title,
      ]);

  final good = '<tv><channel id="canal1.es"/>'
      '${prog(1, noon, 'A')}${prog(1, noon + _h, 'B')}</tv>';

  test('un 200 sin nada que emitir no borra la guía buena', () async {
    expect(await serve(good), isNull);
    for (final empty in [
      '<tv></tv>',
      '<?xml version="1.0"?><tv generator-info-name="x"/>',
      '<tv><channel id="canal1.es"/></tv>',
      '<tv>${prog(1, noon - 40 * _h, 'viejo')}</tv>',
      '<tv>${prog(99, noon, 'de otro canal')}</tv>',
    ]) {
      expect(await serve(empty), 'empty', reason: empty);
      expect(titles('1', noon), ['A', 'B'], reason: empty);
    }
    expect(await serve('<html><body>403</body></html>'), 'parse');
    expect(titles('1', noon), ['A', 'B']);
    read((d) {
      final s = d.statuses().single;
      expect(s.error, 'parse');
      expect(s.failures, 6);
      expect(s.programmes, 2, reason: 'sigue siendo la buena');
    });
    expect(await serve(good), isNull);
    expect(read((d) => d.statuses().single.failures), 0);
  });

  test('la primera vez, una guía vacía también se dice', () async {
    expect(await serve('<tv></tv>'), 'empty');
  });

  test('perder de golpe casi toda la guía es un fallo; con el tiempo, no',
      () async {
    final ch = [for (var i = 1; i <= 20; i++) channel(i)];
    String guide(int channels, int hours, int from) => '<tv>${[
          for (var c = 1; c <= channels; c++)
            for (var h = 0; h < hours; h++) prog(c, from + h * _h, 'P$c-$h'),
        ].join()}</tv>';
    expect(await serve(guide(20, 48, noon), channels: ch), isNull);
    expect(await serve(guide(2, 48, noon), channels: ch), 'empty');
    expect(titles('20', noon), hasLength(48));
    // Recorte razonable: se acepta.
    expect(await serve(guide(12, 48, noon), channels: ch), isNull);
    // Y si de verdad ha encogido, se acaba aceptando.
    expect(
        await serve(guide(2, 48, noon + 2 * _day),
            channels: ch, now: noon + 2 * _day),
        isNull);
  });

  test('una fuente que nunca cierra </tv> se renueva, y completa con la '
      'anterior lo que no llegó', () async {
    final ch = [channel(1), channel(2)];
    expect(
        await serve('<tv>${prog(1, noon, 'A')}${prog(2, noon, 'X')}'
            '${prog(2, noon + 30 * _h, 'Y')}',
            channels: ch),
        isNull);
    final tomorrow = noon + _day;
    expect(
        await serve('<tv>${prog(1, tomorrow + 20 * _h, 'NUEVO')}',
            channels: ch, now: tomorrow),
        isNull);
    expect(titles('1', tomorrow), ['NUEVO']);
    expect(titles('2', tomorrow), ['Y']);
    // La misma otra vez no es un fallo (no se vuelve a pedir cada hora).
    expect(
        await serve('<tv>${prog(1, tomorrow + 20 * _h, 'NUEVO')}',
            channels: [channel(1)], now: tomorrow),
        isNull);
  });

  test('sin espacio no empieza, y lo dice', () async {
    expect(await serve(good), isNull);
    expect(await serve(good, free: 10 << 20), 'storage');
    expect(titles('1', noon), ['A', 'B']);
    expect(await serve(good, free: 500 << 20), isNull);
  });

  test('codificaciones de un byte, Latin-1 sin declarar y gzip doble', () async {
    Future<String> title(List<int> bytes, String? encoding,
        {bool twice = false}) async {
      if (File(db).existsSync()) EpgDatabase.deleteFiles(db);
      final around = '<tv>${prog(1, noon, '@')}</tv>'.split('@');
      var body = [
        ...ascii.encode(
            '${encoding == null ? '' : '<?xml version="1.0" encoding="$encoding"?>'}'
            '${around[0]}'),
        ...bytes,
        ...ascii.encode(around[1]),
      ];
      if (twice) body = gzip.encode(gzip.encode(body));
      final f = File('${dir.path}/c')..writeAsBytesSync(body);
      await EpgIngestJob.start(
          ingestRequest(db, f.uri.toString(), [channel(1)])).result;
      return titles('1', noon).single;
    }

    expect(await title([0xCF, 0xE5, 0xF0, 0xE2, 0xFB, 0xE9], 'windows-1251'),
        'Первый');
    expect(await title([0xBF, 0xD5, 0xE0], 'ISO-8859-5'), 'Пер');
    expect(await title([0xDE, 0xFD, 0xF0], 'iso-8859-9'), 'Şığ');
    expect(await title([0xB1, 0xEA], 'iso-8859-2'), 'ąę');
    expect(await title([0x80, 0xF1], 'iso-8859-1'), '€ñ');
    expect(await title(latin1.encode('España'), null), 'España');
    expect(await title(utf8.encode('España 日本'), null), 'España 日本');
    expect(await title(utf8.encode('Ñu'), 'utf-8', twice: true), 'Ñu');
  });

  test('quitar una fuente devuelve el disco, por partes', () async {
    final big = File('${dir.path}/big.xml');
    writeXmltv(big, channels: 300, from: noon, hours: 72);
    await EpgIngestJob.start(ingestRequest(db, big.uri.toString(),
        [for (var i = 1; i <= 300; i++) channel(i)])).result;
    final before = File(db).lengthSync();
    var steps = 0;
    read((d) {
      d.removeSource('xmltv');
      while (d.cleanStep()) {
        steps++;
      }
    });
    expect(steps, greaterThan(2));
    expect(File(db).lengthSync(), lessThan(before ~/ 10));
  });
}
