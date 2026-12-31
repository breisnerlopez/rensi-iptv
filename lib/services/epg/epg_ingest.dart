import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:rensi_iptv/services/epg/epg_database.dart';
import 'package:rensi_iptv/services/epg/epg_matcher.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/xz_decoder.dart';
import 'package:rensi_iptv/services/xmltv_parser.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

/// Una lista a la que sirve la fuente: con sus canales se decide qué programas
/// merece la pena guardar.
class EpgIngestPlaylist {
  const EpgIngestPlaylist(this.id, this.channels, this.manual);
  final String id;
  final List<EpgChannelRef> channels;

  /// Asignaciones a mano: clave de canal → identificador de la guía.
  final Map<String, String> manual;
}

class EpgIngestRequest {
  const EpgIngestRequest({
    required this.databasePath,
    required this.source,
    required this.url,
    required this.sources,
    required this.playlists,
    this.retentionDays = 1,
    this.futureDays = 7,
    this.language,
    this.now,
    this.freeBytes,
    this.setup,
  });

  final String databasePath;
  final EpgSourceConfig source;

  /// `http(s)://…` o `file://…`. Puede llevar credenciales: no se guarda ni se
  /// escribe en ningún registro.
  final String url;

  /// Todas las fuentes, en orden de prioridad (para la correspondencia).
  final List<EpgSourceConfig> sources;
  final List<EpgIngestPlaylist> playlists;
  final int retentionDays, futureDays;
  final String? language;

  /// Reloj (segundos UTC); null = el del sistema.
  final int? now;

  /// Espacio libre en disco; null = el que diga el sistema.
  final int? freeBytes;

  /// Preparación del isolate (los tests cargan aquí su libsqlite3).
  final void Function()? setup;
}

class EpgIngestProgress {
  const EpgIngestProgress(this.bytes, this.totalBytes, this.programmes);

  /// Bytes descargados; [totalBytes] es −1 si el servidor no lo dice.
  final int bytes, totalBytes;
  final int programmes;

  double? get fraction =>
      totalBytes > 0 ? (bytes / totalBytes).clamp(0.0, 1.0) : null;
}

class EpgIngestResult {
  const EpgIngestResult({
    required this.programmes,
    this.channels = 0,
    this.unchanged = false,
    this.elapsed = Duration.zero,
    this.peakRss = 0,
  });
  final int programmes, channels;

  /// El servidor respondió «sin cambios»: no se descargó nada.
  final bool unchanged;
  final Duration elapsed;

  /// Memoria residente máxima del proceso durante la ingesta, en bytes.
  final int peakRss;
}

/// Fallo con código estable: lo traduce la interfaz. [detail] nunca lleva la
/// URL.
class EpgIngestException implements Exception {
  const EpgIngestException(this.code, [this.detail, this.retryAfter]);
  /// no_url · http · network · parse · too_large · empty · storage · cancelled
  final String code;
  final String? detail;
  final int? retryAfter;
  @override
  String toString() => 'EpgIngestException($code)';
}

/// Ingesta en marcha, en su propio isolate.
class EpgIngestJob {
  EpgIngestJob._(this.progress, this._result);

  final Stream<EpgIngestProgress> progress;
  final Completer<EpgIngestResult> _result;
  Future<EpgIngestResult> get result => _result.future;

  SendPort? _control;
  Isolate? _isolate;
  bool _cancelled = false;

  /// Detiene la descarga. La guía anterior queda como estaba.
  void cancel() {
    if (_cancelled || _result.isCompleted) return;
    _cancelled = true;
    _control?.send(null);
    // Red de seguridad: si el isolate está atascado, se corta. Lo que dejó a
    // medias pertenece a una generación inactiva y lo barre la siguiente.
    Timer(const Duration(seconds: 5), () {
      if (_result.isCompleted) return;
      _isolate?.kill(priority: Isolate.immediate);
      _result.completeError(const EpgIngestException('cancelled'));
    });
  }

  static EpgIngestJob start(EpgIngestRequest request) {
    final progress = StreamController<EpgIngestProgress>.broadcast();
    final result = Completer<EpgIngestResult>();
    final job = EpgIngestJob._(progress.stream, result);
    final port = ReceivePort();

    void finish(void Function() complete) {
      port.close();
      progress.close();
      if (!result.isCompleted) complete();
    }

    port.listen((message) {
      switch (message) {
        case SendPort():
          job._control = message;
          if (job._cancelled) message.send(null);
        case EpgIngestProgress():
          if (!progress.isClosed) progress.add(message);
        case EpgIngestResult():
          finish(() => result.complete(message));
        case EpgIngestException():
          finish(() => result.completeError(message));
        case null: // salió sin decir nada
          finish(() =>
              result.completeError(const EpgIngestException('cancelled')));
        case List(): // error no capturado: [texto, traza]
          finish(() =>
              result.completeError(const EpgIngestException('parse')));
      }
    });
    Isolate.spawn(
      _main,
      (port.sendPort, request),
      onExit: port.sendPort,
      onError: port.sendPort,
      debugName: 'epg-ingest',
    ).then((i) => job._isolate = i, onError: (Object e) {
      finish(() => result.completeError(const EpgIngestException('network')));
    });
    return job;
  }

  static Future<void> _main((SendPort, EpgIngestRequest) args) async {
    final (out, request) = args;
    final control = ReceivePort();
    out.send(control.sendPort);
    final ingest = _Ingest(request, out.send);
    control.listen((_) => ingest.cancel());
    try {
      out.send(await ingest.run());
    } on EpgIngestException catch (e) {
      out.send(e);
    } catch (e) {
      out.send(EpgIngestException('parse', e.runtimeType.toString()));
    } finally {
      control.close();
    }
  }
}

/// Huella de la dirección de una guía: dice si dos descargas son de la misma, sin
/// guardar la dirección (puede llevar la contraseña).
String epgAddress(String url) {
  var h = 7;
  for (final c in url.trim().codeUnits) {
    h = 0x1FFFFFFF & (h * 33 ^ c);
  }
  return '$h';
}

class _Ingest {
  _Ingest(this.request, this.report);

  final EpgIngestRequest request;
  final void Function(Object) report;

  static const int _batch = 3000;

  /// Tope de lo descomprimido. No protege la memoria (nada se acumula), sino
  /// el tiempo y el disco frente a una bomba de compresión.
  static const int _maxInflated = 1536 * 1024 * 1024;
  static const Duration _stall = Duration(seconds: 60);

  HttpClient? _client;
  bool _cancelled = false;

  late EpgDatabase _db;
  late int _src, _gen, _now;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  void _check() {
    if (_cancelled) throw const EpgIngestException('cancelled');
  }

  Future<EpgIngestResult> run() async {
    final watch = Stopwatch()..start();
    request.setup?.call();
    _now = request.now ?? epgSeconds(DateTime.now());
    _db = EpgDatabase.open(request.databasePath);
    try {
      _src = _db.sourceRow(request.source.id);
      _db.markAttempt(_src, _now);
      try {
        final r = await _run();
        return EpgIngestResult(
          programmes: r.programmes,
          channels: r.channels,
          unchanged: r.unchanged,
          elapsed: watch.elapsed,
          peakRss: _peak,
        );
      } on EpgIngestException catch (e) {
        _discard(e);
        rethrow;
      } on SqliteException catch (e) {
        // SQLITE_FULL: no es la red, y decirlo ahorra buscar donde no es.
        final failure = EpgIngestException(
            e.resultCode == 13 ? 'storage' : 'parse', 'sqlite ${e.resultCode}');
        _discard(failure);
        throw failure;
      }
    } finally {
      _db.close();
    }
  }

  /// Borra lo escrito a medias y apunta el fallo.
  void _discard(EpgIngestException e) {
    try {
      _abandon();
      _db.sweep(); // antes de apuntar: con el disco lleno, deja sitio
      if (e.code == 'cancelled') {
        _db.markCancelled(_src);
      } else {
        _db.markFailure(_src, e.code, retryAfter: e.retryAfter);
      }
    } on SqliteException {
      // Lo barrerá la próxima ingesta.
    }
  }

  /// Mientras se sustituye conviven la guía vieja y la nueva. Mejor no empezar
  /// que llenar el disco de la TV.
  Future<void> _checkSpace() async {
    final free = request.freeBytes ?? await _freeBytes(request.databasePath);
    if (free == null) return;
    final file = File(request.databasePath);
    final size = file.existsSync() ? file.lengthSync() : 0;
    if (free < math.max(60 << 20, size + (size >> 2))) {
      throw const EpgIngestException('storage');
    }
  }

  static Future<int?> _freeBytes(String path) async {
    try {
      final r = await Process.run('df', ['-Pk', File(path).parent.path])
          .timeout(const Duration(seconds: 5));
      final m = RegExp(r'\s\d+\s+\d+\s+(\d+)\s+\d+%')
          .firstMatch('${r.stdout}');
      return m == null ? null : int.parse(m[1]!) * 1024;
    } catch (_) {
      return null; // sin el dato se sigue; si se llena, SQLite lo dirá
    }
  }

  // --- Filtro de canales --------------------------------------------------------

  /// Canales declarados por la guía → fila en `channels`, o −1 si no los usa
  /// ninguna lista.
  final Map<String, int> _rows = {};
  final List<XmltvChannel> _declared = [];
  final Set<String> _declaredIds = {};
  int _channels = 0;
  bool _resolved = false;

  /// Segundos de pasado que necesita cada canal de la guía.
  final Map<String, int> _keep = {};
  late final Set<String> _wantedIds;

  /// `dirección.filtro`: la primera mitad dice si es la misma guía; la segunda,
  /// si se filtró para los mismos canales.
  String get _signature {
    var h = 0;
    void mix(String s) {
      for (var i = 0; i < s.length; i++) {
        h = 0x1FFFFFFF & (h * 33 ^ s.codeUnitAt(i));
      }
    }

    h = request.futureDays * 31 + request.retentionDays;
    for (final p in request.playlists) {
      mix(p.id);
      for (final c in p.channels) {
        mix(c.key);
        mix(c.guideId);
        mix(c.name);
        h = 0x1FFFFFFF & (h * 33 ^ c.archiveDays);
      }
      final manual = p.manual.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      for (final e in manual) {
        mix(e.key);
        mix(e.value);
      }
    }
    return '${epgAddress(request.url)}.$h';
  }

  /// La guía trae algo por emitir, le sirva o no a esta lista.
  bool _seenFuture = false;

  int _keepFor(int archiveDays) =>
      math.max(request.retentionDays, math.min(archiveDays, 7)) * 86400;

  void _want(String guideId, int archiveDays) {
    final id = guideId.toLowerCase();
    _keep[id] = math.max(_keep[id] ?? 0, _keepFor(archiveDays));
  }

  void _prepareWanted() {
    _wantedIds = {
      for (final p in request.playlists) ...[
        for (final c in p.channels)
          if (c.guideId.isNotEmpty) c.guideId.trim().toLowerCase(),
        for (final id in p.manual.values)
          if (id.isNotEmpty) id.trim().toLowerCase(),
      ],
    };
    for (final p in request.playlists) {
      for (final c in p.channels) {
        final id = p.manual[c.key] ?? c.guideId;
        if (id.isNotEmpty) _want(id.trim(), c.archiveDays);
      }
    }
  }

  /// Los canales van antes que los programas: con el primero de estos ya se
  /// sabe cuáles interesan. Una guía mundial trae 15.000 canales y la lista usa
  /// 2.000; guardar el resto multiplicaría tiempo y disco para nada.
  void _resolve() {
    _resolved = true;
    final guide = [
      for (final (i, c) in _declared.indexed)
        EpgGuideChannel(rowId: i, guideId: c.id, name: c.names.join('\n')),
    ];
    final matcher = EpgMatcher(guide);
    final used = <int>{};
    for (final p in request.playlists) {
      final manual = p.manual;
      for (final c in p.channels) {
        for (final (g, _)
            in matcher.candidates(c, manual: manual[c.key]).take(3)) {
          used.add(g.rowId);
          _want(g.guideId, c.archiveDays);
        }
      }
    }
    _db.transaction(() {
      for (final (i, c) in _declared.indexed) {
        final row = _db.addChannel(_src, _gen, c.id, c.names);
        _rows[c.id] = used.contains(i) ? row : -1;
      }
    });
    _channels = _declared.length;
    _db.shareBodies(used.isEmpty ? _wantedIds.length : used.length);
    _declared.clear();
    _declaredIds.clear();
  }

  int _rowOf(String id) {
    final known = _rows[id];
    if (known != null) return known;
    // Guías que no declaran sus canales: vale el identificador.
    final wanted = _wantedIds.contains(id.trim().toLowerCase());
    _flush();
    final row = _db.addChannel(_src, _gen, id, const []);
    _channels++;
    return _rows[id] = wanted ? row : -1;
  }

  // --- Escritura por lotes ------------------------------------------------------

  int _written = 0, _inBatch = 0;
  bool _open = false, _openEnds = false;

  void _begin() {
    if (!_open) {
      _db.beginBatch();
      _open = true;
    }
  }

  void _flush() {
    if (!_open) return;
    _db.commitBatch();
    _open = false;
    _inBatch = 0;
  }

  int _peak = 0;

  Future<({int programmes, int channels, bool unchanged})> _run() async {
    final state = _db.sourceState(_src);
    _gen = state.gen + 1;
    _db.sweep();
    _prepareWanted();
    await _checkSpace();
    final signature = _signature;
    final conditional = state.gen > 0 &&
        state.programmes > 0 &&
        state.signature == signature;

    final input = await _openInput(
        conditional ? state.etag : null, conditional ? state.modified : null);
    if (input == null) {
      _db
        ..markUnchanged(_src, _now)
        ..purge(_src, _now, keepSeconds: _keepSecondsOf());
      return (programmes: state.programmes, channels: 0, unchanged: true);
    }

    final horizon = _now + request.futureDays * 86400;
    final slack = request.source.shiftMinutes.abs() * 60;
    final keepById = <String, int>{};
    int keepOf(String id) => keepById[id] ??=
        _keep[id.trim().toLowerCase()] ?? request.retentionDays * 86400;

    final parser = XmltvStreamParser(
      language: request.language,
      onChannel: (c) {
        if (_resolved) {
          // Declarado tarde, tras los primeros programas.
          if (_rows.containsKey(c.id)) return;
          _flush();
          final row = _db.addChannel(_src, _gen, c.id, c.names);
          _channels++;
          _rows[c.id] = _wantedIds.contains(c.id.toLowerCase()) ? row : -1;
        } else if (_declared.length < 200000 && _declaredIds.add(c.id)) {
          _declared.add(c);
        }
      },
      accept: (id, start, stop) {
        if (!_resolved) _resolve(); // antes de keepOf: fija la retención
        if (start > horizon + slack) return false;
        final end = stop == 0 ? start + 21600 : stop;
        if (end + slack > _now) _seenFuture = true;
        if (end < _now - keepOf(id) - slack) return false;
        return _rowOf(id) >= 0;
      },
      onProgramme: (id, start, stop, title, subtitle, desc) {
        _begin();
        if (stop == 0) _openEnds = true;
        _db.addProgramme(_rows[id]!, start, stop, title, subtitle, desc);
        _written++;
        if (++_inBatch >= _batch) _flush();
      },
    );

    try {
      await _pump(input, parser);
      parser.close();
      _flush();
    } on FormatException {
      _abandon();
      throw const EpgIngestException('parse');
    } catch (_) {
      _abandon();
      rethrow;
    }
    if (!parser.isXmltv) throw const EpgIngestException('parse', 'not xmltv');
    if (!_resolved) _resolve();
    _check();
    if (_openEnds) {
      _db.transaction(() => _db.closeOpenEnds(_src, _gen));
    }
    _judge(state.gen, state.signature, signature, horizon,
        complete: parser.isComplete);
    if (!parser.isComplete) {
      _db.transaction(() => _db.carryMissing(_src, state.gen, _gen, _now));
    }
    _db.transaction(
        () => _db.carryPast(_src, state.gen, _gen, _now, keepOf));
    _check();
    final total = _db.countProgrammes(_src, _gen);
    _db.transaction(() {
      _db.activate(_src, _gen,
          at: _now,
          channels: _channels,
          programmes: total,
          signature: signature,
          etag: input.etag,
          modified: input.modified);
      for (final p in request.playlists) {
        _db.relink(p.id, p.channels,
            sources: request.sources, manual: p.manual, now: _now);
      }
      for (final s in request.sources) {
        _db.setMatched(s.id);
      }
    });
    _db
      ..sweep()
      ..purge(_src, _now, keepSeconds: _keepSecondsOf());
    _sample();
    return (programmes: _written, channels: _channels, unchanged: false);
  }

  /// ¿Merece la guía recién bajada sustituir a la que hay? Un 200 no basta: hay
  /// paneles que lo dan con la guía vacía o a medio regenerar.
  void _judge(int oldGen, String oldSignature, String signature, int horizon,
      {required bool complete}) {
    if (!_seenFuture) throw const EpgIngestException('empty');
    final linked = <int>{
      for (final p in request.playlists)
        ..._db.linkedRows(p.id, {for (final c in p.channels) c.key}),
    };
    final fresh = _db.reach(_src, _gen, _now, horizon);
    final before = _db.reach(_src, oldGen, _now, horizon,
        used: (row, id) =>
            linked.contains(row) || _keep.containsKey(id.trim().toLowerCase()));
    if (before.count == 0) return;
    final sameGuide = oldSignature.split('.').first == signature.split('.').first;
    // Con otra dirección, lo que traiga es lo que el usuario ha pedido. Con la
    // misma, perder de golpe tres cuartas partes es un fallo del servidor; si no
    // lo fuera, la vieja se va gastando sola y en unos días deja de pesar.
    if (sameGuide &&
        (fresh.count == 0 ||
            (before.count >= 40 && fresh.count * 4 < before.count))) {
      throw const EpgIngestException('empty', 'shrunk');
    }
    // Sin `</tv>`: puede ser un corte o una fuente que nunca lo cierra. Solo
    // vale si aporta algo; lo que no trajo se completa con la anterior.
    if (!complete &&
        fresh.end <= before.end &&
        !(fresh.end == before.end && fresh.count * 10 >= before.count * 9)) {
      throw const EpgIngestException('network', 'truncated');
    }
  }

  void _abandon() {
    if (!_open) return;
    _db.rollbackBatch();
    _open = false;
  }

  /// Retención por fila de canal; las de otras fuentes, con lo que se sabe.
  int Function(int) _keepSecondsOf() {
    final byRow = _db.guideIds();
    return (row) => math.max(request.retentionDays * 86400,
        _keep[byRow[row]?.trim().toLowerCase() ?? ''] ?? 0);
  }

  void _sample() => _peak = math.max(_peak, ProcessInfo.currentRss);

  // --- Entrada --------------------------------------------------------------------

  Future<_Input?> _openInput(String? etag, String? modified) async {
    final uri = Uri.tryParse(request.url.trim());
    if (uri == null) throw const EpgIngestException('no_url');
    if (uri.scheme == 'file') {
      final file = File.fromUri(uri);
      if (!file.existsSync()) throw const EpgIngestException('no_url');
      return _Input(file.openRead(), file.lengthSync());
    }
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw const EpgIngestException('no_url', 'invalid URL');
    }
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      // Se detecta la compresión por la firma del archivo: hay servidores que
      // mandan un .gz sin decirlo y otros que lo dicen sin que lo sea.
      ..autoUncompress = false
      // Varios paneles rechazan el agente por defecto de Dart.
      ..userAgent = 'VLC/3.0.20 LibVLC/3.0.20';
    _check();
    try {
      final req = await client.getUrl(uri).timeout(_stall);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
      if (etag != null) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      if (modified != null) {
        req.headers.set(HttpHeaders.ifModifiedSinceHeader, modified);
      }
      // Un panel tarda en generar la guía completa.
      final res = await req.close().timeout(const Duration(minutes: 3));
      if (res.statusCode == HttpStatus.notModified) {
        client.close(force: true);
        return null;
      }
      if (res.statusCode != HttpStatus.ok) {
        final wait = int.tryParse(
            res.headers.value(HttpHeaders.retryAfterHeader)?.trim() ?? '');
        client.close(force: true);
        throw EpgIngestException('http', '${res.statusCode}',
            wait == null ? null : _now + wait.clamp(0, 86400));
      }
      return _Input(res, res.contentLength,
          etag: res.headers.value(HttpHeaders.etagHeader),
          modified: res.headers.value(HttpHeaders.lastModifiedHeader));
    } on EpgIngestException {
      rethrow;
    } catch (e) {
      client.close(force: true);
      _check();
      throw EpgIngestException('network', e.runtimeType.toString());
    }
  }

  Future<void> _pump(_Input input, XmltvStreamParser parser) async {
    var inflated = 0;
    void feed(List<int> data) {
      inflated += data.length;
      if (inflated > _maxInflated) throw const EpgIngestException('too_large');
      parser.add(data);
    }

    // Dos vueltas: hay servidores que comprimen al vuelo un .gz.
    final unpack = _Unpack(feed, 2);
    var received = 0, sinceReport = 0, sinceSample = 0;

    try {
      // `await for` detiene la descarga mientras se analiza cada trozo: la red
      // nunca adelanta al disco y no se acumula nada.
      await for (final chunk in input.stream.timeout(_stall)) {
        _check();
        received += chunk.length;
        unpack.add(chunk);
        sinceReport += chunk.length;
        sinceSample += chunk.length;
        if (sinceSample > 1 << 20) {
          sinceSample = 0;
          _sample();
        }
        if (sinceReport > 256 * 1024) {
          sinceReport = 0;
          report(EpgIngestProgress(received, input.length, _written));
          // Un archivo local no pasa por la red: hay que ceder para poder oír
          // la cancelación.
          await Future<void>.delayed(Duration.zero);
        }
      }
      unpack.close();
    } on EpgIngestException {
      rethrow;
    } on FormatException {
      rethrow;
    } on SqliteException {
      rethrow;
    } catch (e) {
      _check();
      throw EpgIngestException('network', e.runtimeType.toString());
    } finally {
      _client?.close(force: true);
    }
    _check();
    if (received == 0) throw const EpgIngestException('network', 'empty');
  }
}

class _Input {
  _Input(this.stream, this.length, {this.etag, this.modified});
  final Stream<List<int>> stream;
  final int length;
  final String? etag, modified;
}

/// Descomprime según la firma del contenido, no según lo que diga el servidor.
class _Unpack {
  _Unpack(this.out, this.depth);
  final void Function(List<int>) out;

  /// Capas de compresión que aún se admiten.
  final int depth;

  void Function(List<int>)? _write;
  void Function() _finish = () {};

  /// La firma puede llegar repartida entre los primeros trozos.
  final BytesBuilder _head = BytesBuilder();

  void add(List<int> chunk) {
    final write = _write;
    if (write != null) return write(chunk);
    _head.add(chunk);
    if (_head.length >= 6) _choose();
  }

  void close() {
    if (_write == null) _choose();
    _finish();
  }

  void _choose() {
    final h = _head.takeBytes();
    bool starts(List<int> magic) =>
        h.length >= magic.length &&
        Iterable<int>.generate(magic.length).every((i) => h[i] == magic[i]);
    if (depth > 0 && starts(const [0x1F, 0x8B])) {
      final inner = _Unpack(out, depth - 1);
      final sink = gzip.decoder.startChunkedConversion(_Feed(inner.add));
      _write = sink.add;
      _finish = () {
        sink.close();
        inner.close();
      };
    } else if (depth > 0 && starts(const [0xFD, 0x37, 0x7A, 0x58, 0x5A])) {
      final xz = XzDecoder(out);
      _write = xz.add;
      _finish = xz.close;
    } else {
      _write = out;
    }
    _write!(h);
  }
}

class _Feed extends ByteConversionSink {
  _Feed(this.onData);
  final void Function(List<int>) onData;
  @override
  void add(List<int> chunk) => onData(chunk);
  @override
  void close() {}
}
