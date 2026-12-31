import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../utils/credential_scrubber.dart';
import 'download_engine.dart';

/// Escribe directamente en la unidad de destino (`<archivo>.part`), sin pasar
/// por la memoria interna: una película de 4 GB cabe en un USB aunque la TV
/// tenga 1 GB libre. Vive mientras viva la app; al volver a abrirla continúa.
class DirectDownloadEngine implements DownloadEngine {
  DirectDownloadEngine({HttpClient Function()? client})
      : _client = client ?? HttpClient.new;

  static const partSuffix = '.part';

  /// ENOSPC y EFBIG: no caben más bytes, o no en un solo archivo.
  @visibleForTesting
  static DownloadFailed failureOf(int rowId, Object e) {
    final os = e is FileSystemException ? e.osError?.errorCode : null;
    return DownloadFailed(
      rowId,
      noSpace: os == 28,
      tooBig: os == 27,
      detail: scrubCredentials(e),
    );
  }

  final HttpClient Function() _client;
  final _events = StreamController<DownloadEvent>.broadcast();
  final _running = <int, _Transfer>{};

  @override
  Stream<DownloadEvent> get events => _events.stream;

  @override
  Future<void> restore() async {}

  @override
  Future<bool> start(DownloadJob job) async {
    if (_running.containsKey(job.rowId)) return false;
    final transfer = _Transfer(job, _client());
    _running[job.rowId] = transfer;
    unawaited(transfer.run(_events.add).then((last) {
      if (identical(_running[job.rowId], transfer)) _running.remove(job.rowId);
      _events.add(transfer.discard ? DownloadCanceled(job.rowId) : last);
    }));
    return true;
  }

  @override
  Future<void> pause(int rowId) async => _running[rowId]?.stop();

  @override
  Future<void> cancel(int rowId) async {
    final transfer = _running.remove(rowId);
    if (transfer == null) return;
    transfer.discard = true;
    await transfer.stop();
    await transfer.done.future;
  }

  @override
  Future<Set<int>> alive() async => _running.keys.toSet();
}

class _Transfer {
  _Transfer(this.job, this.client);

  final DownloadJob job;
  final HttpClient client;
  final done = Completer<void>();
  bool discard = false;
  bool _stopped = false;
  StreamSubscription<List<int>>? _body;
  Completer<void>? _bodyDone;

  File get _part => File('${job.path}${DirectDownloadEngine.partSuffix}');

  Future<void> stop() async {
    _stopped = true;
    client.close(force: true);
    await _body?.cancel();
    if (_bodyDone case final c? when !c.isCompleted) c.complete();
  }

  /// Devuelve cómo acabó.
  Future<DownloadEvent> run(void Function(DownloadEvent) emit) async {
    try {
      return await _run(emit);
    } catch (e) {
      if (_stopped) return DownloadPaused(job.rowId);
      return DirectDownloadEngine.failureOf(job.rowId, e);
    } finally {
      client.close(force: true);
      if (discard) {
        try {
          await _part.delete();
        } on FileSystemException {/* no llegó a crearse */}
      }
      done.complete();
    }
  }

  Future<DownloadEvent> _run(void Function(DownloadEvent) emit) async {
    client
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 15);
    await job.directory.create(recursive: true);
    var have = await _part.exists() ? await _part.length() : 0;

    final request = await client.getUrl(Uri.parse(job.url));
    job.headers.forEach(request.headers.set);
    // El tamaño que se anuncia tiene que ser el que se escribe.
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (have > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    final response =
        await request.close().timeout(const Duration(seconds: 30));

    if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
      // Lo que hay no encaja con lo que ofrece el servidor: de cero, una vez.
      await _part.delete();
      return DownloadFailed(job.rowId, detail: 'range');
    }
    if (response.statusCode >= 400) {
      return DownloadFailed(job.rowId, httpCode: response.statusCode);
    }
    if (have > 0 && _rangeStart(response) != have) have = 0;

    final length = response.contentLength;
    final total = length > 0 ? have + length : null;
    emit(DownloadRunning(job.rowId));

    final sink = _part.openWrite(
        mode: have > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly);
    var written = have;
    try {
      var last = DateTime.fromMillisecondsSinceEpoch(0);
      final bodyDone = _bodyDone = Completer<void>();
      Object? broken;
      _body = response
          .timeout(const Duration(seconds: 60))
          .listen((chunk) {
        sink.add(chunk);
        written += chunk.length;
        final now = DateTime.now();
        if (now.difference(last) < const Duration(milliseconds: 500)) return;
        last = now;
        emit(DownloadProgressed(job.rowId,
            fraction: total == null ? 0 : written / total,
            total: total,
            received: written));
        // Sin esto, un USB lento acumularía la película en memoria.
        _body!.pause(sink.flush().catchError((Object e) {
          broken = e;
          if (!bodyDone.isCompleted) bodyDone.complete();
        }));
      }, onError: (Object e) {
        broken = e;
        if (!bodyDone.isCompleted) bodyDone.complete();
      }, onDone: () {
        if (!bodyDone.isCompleted) bodyDone.complete();
      }, cancelOnError: true);
      await bodyDone.future;
      if (broken != null) throw broken!;
      await sink.flush();
    } finally {
      try {
        await sink.close();
      } catch (_) {/* el error que importa ya va en camino */}
    }
    if (_stopped) return DownloadPaused(job.rowId);
    if (total != null && written < total) {
      return DownloadFailed(job.rowId, detail: 'short');
    }
    await _part.rename(job.path);
    return DownloadFinished(
      job.rowId,
      path: job.path,
      mimeType: response.headers.contentType?.mimeType,
    );
  }

  /// Desde qué byte contesta, o null si manda el archivo entero.
  static int? _rangeStart(HttpClientResponse response) {
    if (response.statusCode != HttpStatus.partialContent) return null;
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = RegExp(r'bytes (\d+)-').firstMatch(range ?? '');
    return match == null ? null : int.parse(match.group(1)!);
  }
}
