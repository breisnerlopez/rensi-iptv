import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/network_check.dart';

/// Con sockets de verdad contra un servidor local.
void main() {
  late HttpServer server;
  late int status;
  final ranges = <String?>[];

  setUp(() async {
    HttpOverrides.global = null;
    status = 200;
    ranges.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      ranges.add(r.headers.value('range'));
      r.response.statusCode = status;
      try {
        for (var i = 0; i < 40; i++) {
          r.response.add(List.filled(100000, 1));
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await r.response.close();
      } catch (_) {}
    });
  });
  tearDown(() => server.close(force: true));

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test('mide latencia y velocidad con una sola descarga', () async {
    final progress = <double>[];
    final r = await NetworkCheck().run(
      at('/'),
      sample: at('/movie/u/p/1.mkv'),
      onProgress: progress.add,
    );
    expect(r.failure, isNull);
    expect(r.latencyMs, lessThan(1000));
    expect(r.mbps, greaterThan(0));
    expect(progress, isNotEmpty);
    expect(ranges, [startsWith('bytes=0-')]);
  });

  test('no pasa del límite de datos ni de tiempo', () async {
    final r = await NetworkCheck(
      maxBytes: 500000,
    ).run(at('/'), sample: at('/a.ts'));
    expect(r.bytes, lessThan(1500000));
    final watch = Stopwatch()..start();
    await NetworkCheck(
      maxDuration: const Duration(milliseconds: 60),
    ).run(at('/'), sample: at('/a.ts'));
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });

  test('servidor que rechaza y servidor que no está', () async {
    status = 403;
    final refused = await NetworkCheck().run(at('/'), sample: at('/a.ts'));
    expect(refused.failure, 'http 403');
    expect(refused.latencyMs, isNotNull);
    final gone = await NetworkCheck(
      connect: (_, __) async => throw const SocketException('x'),
    ).run(at('/'), sample: at('/a.ts'));
    expect(gone.failure, 'unreachable');
  });

  test('qué se puede ver con cada velocidad', () {
    SpeedVerdict? of(double v) => NetworkCheckResult(mbps: v).verdict;
    expect(of(80), SpeedVerdict.uhd);
    expect(of(12), SpeedVerdict.fullHd);
    expect(of(6), SpeedVerdict.hd);
    expect(of(3), SpeedVerdict.sd);
    expect(of(1), SpeedVerdict.slow);
  });
}
