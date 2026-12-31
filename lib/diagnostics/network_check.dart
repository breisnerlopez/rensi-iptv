import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Qué se puede ver con una velocidad dada.
enum SpeedVerdict { uhd, fullHd, hd, sd, slow }

@immutable
class NetworkCheckResult {
  const NetworkCheckResult({
    this.latencyMs,
    this.jitterMs,
    this.mbps,
    this.bytes = 0,
    this.failure,
  });

  final int? latencyMs, jitterMs;
  final double? mbps;
  final int bytes;

  /// `noNetwork`, `unreachable`, `http 403`… Null si todo salió bien.
  final String? failure;

  SpeedVerdict? get verdict {
    final v = mbps;
    if (v == null) return null;
    if (v >= 25) return SpeedVerdict.uhd;
    if (v >= 10) return SpeedVerdict.fullHd;
    if (v >= 5) return SpeedVerdict.hd;
    if (v >= 2) return SpeedVerdict.sd;
    return SpeedVerdict.slow;
  }
}

/// Mide la conexión con el servidor de la lista, no con un tercero: es lo que
/// decide si una película se para, y así no se avisa a nadie de nada.
///
/// Gasta como mucho [maxBytes] y [maxDuration], y abre UNA conexión: muchas
/// cuentas solo permiten una, por eso no se debe lanzar durante la reproducción.
class NetworkCheck {
  NetworkCheck({
    http.Client Function()? client,
    this.connect = _connect,
    this.maxDuration = const Duration(seconds: 8),
    this.maxBytes = 40 * 1024 * 1024,
  }) : _client = client ?? http.Client.new;

  final http.Client Function() _client;
  final Future<void> Function(String host, int port) connect;
  final Duration maxDuration;
  final int maxBytes;

  static Future<void> _connect(String host, int port) async {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    socket.destroy();
  }

  /// [sample]: algo de la lista que descargar un momento; sin ello solo se mide
  /// la latencia. [onProgress] recibe la velocidad en Mb/s según avanza.
  Future<NetworkCheckResult> run(
    Uri server, {
    Uri? sample,
    void Function(double mbps)? onProgress,
  }) async {
    final port = server.hasPort
        ? server.port
        : (server.scheme == 'https' ? 443 : 80);
    final times = <int>[];
    for (var i = 0; i < 4; i++) {
      final watch = Stopwatch()..start();
      try {
        await connect(server.host, port);
        times.add(watch.elapsedMilliseconds);
      } catch (_) {
        if (times.isEmpty && i == 1) {
          return const NetworkCheckResult(failure: 'unreachable');
        }
      }
    }
    if (times.isEmpty) return const NetworkCheckResult(failure: 'unreachable');
    // La primera incluye la búsqueda del nombre: no cuenta si hay más.
    final kept = times.length > 1 ? times.sublist(1) : times;
    kept.sort();
    final latency = kept[kept.length ~/ 2];
    final jitter = kept.last - kept.first;
    if (sample == null || !sample.hasScheme) {
      return NetworkCheckResult(latencyMs: latency, jitterMs: jitter);
    }

    final client = _client();
    var bytes = 0;
    try {
      final request = http.Request('GET', sample)
        ..headers['Range'] = 'bytes=0-${maxBytes - 1}';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode >= 400) {
        return NetworkCheckResult(
          latencyMs: latency,
          jitterMs: jitter,
          failure: 'http ${response.statusCode}',
        );
      }
      // Desde el primer dato: el tiempo de apertura no es ancho de banda.
      final watch = Stopwatch();
      final done = Completer<void>();
      final timer = Timer(maxDuration, () {
        if (!done.isCompleted) done.complete();
      });
      final sub = response.stream.listen(
        (chunk) {
          if (!watch.isRunning) {
            watch.start();
            return;
          }
          bytes += chunk.length;
          final ms = watch.elapsedMilliseconds;
          if (ms > 0) onProgress?.call(bytes * 8 / ms / 1000);
          if (bytes >= maxBytes && !done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        onError: (Object _) {
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future;
      timer.cancel();
      unawaited(sub.cancel());
      final ms = watch.elapsedMilliseconds;
      if (bytes == 0 || ms == 0) {
        return NetworkCheckResult(
          latencyMs: latency,
          jitterMs: jitter,
          failure: 'empty',
        );
      }
      return NetworkCheckResult(
        latencyMs: latency,
        jitterMs: jitter,
        mbps: bytes * 8 / ms / 1000,
        bytes: bytes,
      );
    } on TimeoutException {
      return NetworkCheckResult(
        latencyMs: latency,
        jitterMs: jitter,
        failure: 'timeout',
      );
    } catch (_) {
      return NetworkCheckResult(
        latencyMs: latency,
        jitterMs: jitter,
        failure: 'download',
      );
    } finally {
      client.close();
    }
  }
}
