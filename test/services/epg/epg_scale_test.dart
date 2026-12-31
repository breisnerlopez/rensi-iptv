import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/epg_database.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

import 'epg_test_support.dart';

/// Tamaño real: 2.900 canales × 7 días. Los topes son holgados (la máquina está
/// compartida); lo medido se imprime y va al informe.
void main() {
  setUpAll(loadTestSqlite);

  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('epg_scale'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('2.900 canales × 7 días: ingesta en flujo, memoria y consultas',
      () async {
    final xml = File('${dir.path}/big.xml');
    writeXmltv(xml,
        channels: 2900,
        from: noon - 12 * 3600,
        hours: 7 * 24,
        descriptionLength: 150);
    final mb = xml.lengthSync() / (1 << 20);
    Process.runSync('gzip', ['-1', '-k', xml.path]);
    xml.deleteSync();
    final gz = File('${xml.path}.gz');
    final db = '${dir.path}/epg.db';
    final channels = [for (var i = 1; i <= 2900; i++) channel(i)];

    final before = ProcessInfo.currentRss;
    final r = await EpgIngestJob.start(
            ingestRequest(db, gz.uri.toString(), channels))
        .result;
    final extra = (r.peakRss - before) / (1 << 20);
    // ignore: avoid_print
    print('INGESTA ${mb.round()} MB de XML (${gz.lengthSync() >> 20} MB gzip) · '
        '${r.programmes} programas · ${r.elapsed.inMilliseconds} ms · '
        'memoria extra máx. ${extra.toStringAsFixed(1)} MB · '
        'epg.db ${File(db).lengthSync() >> 20} MB');
    expect(r.programmes, 2900 * 7 * 24);
    expect(extra, lessThan(90),
        reason: 'el archivo entero en memoria serían cientos de MB');
    expect(File(db).lengthSync() >> 20, lessThan(170),
        reason: 'el presupuesto de almacenamiento de la app es de 200 MB');

    final d = EpgDatabase.open(db);
    addTearDown(d.close);
    int us(String name, void Function() f, {int times = 5}) {
      f(); // en caliente
      final w = Stopwatch()..start();
      for (var i = 0; i < times; i++) {
        f();
      }
      final t = w.elapsedMicroseconds ~/ times;
      // ignore: avoid_print
      print('CONSULTA $name: ${(t / 1000).toStringAsFixed(2)} ms');
      return t;
    }

    final rows = [for (var i = 1400; i < 1424; i++) '$i'];
    late Map<String, EpgNowNext> all;
    expect(us('ahora/siguiente de 2.900 canales',
        () => all = d.nowNext('pl', null, noon + 1800)), lessThan(1500000));
    expect(all, hasLength(2900));
    expect(all['2900']!.now!.start, noon);
    expect(all['2900']!.next!.start, noon + 3600);
    expect(us('ahora/siguiente de 10 filas',
        () => d.nowNext('pl', rows.take(10).toList(), noon)), lessThan(50000));
    expect(us('rejilla, 24 filas × 12 h',
            () => d.range('pl', rows, noon, noon + 12 * 3600)),
        lessThan(100000));
    expect(us('búsqueda por título en 7 días',
            () => d.search('programa 7 mas', noon, noon + 7 * 86400)),
        lessThan(5000000));
    us('rehacer la correspondencia', () {
      d.relink('pl', channels,
          sources: const [EpgSourceConfig(id: 'xmltv')], now: noon);
    }, times: 1);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
