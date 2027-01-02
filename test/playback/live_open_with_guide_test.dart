import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/live_open_trace.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/epg_service.dart';

/// Banco de la primera apertura lenta. Un proveedor que atiende las peticiones
/// de una cuenta de una en una: mientras contesta a `get_short_epg` (aquí,
/// [_Panel.guide] de trabajo), el canal espera. Es lo que se midió en la TV:
/// +3,0 s constantes en `relevo abre`, solo la primera vez que se pasa por
/// cada canal del proceso (después la programación está en memoria y ya no se
/// pregunta), con el relevo encendido o apagado, y siempre en los mismos
/// canales (los que no tienen guía guardada).
class _Panel {
  static const guide = Duration(milliseconds: 1500);

  late final HttpServer panel, edge;
  Future<void> _turn = Future.value();
  int guides = 0;

  /// De una en una, como el panel.
  Future<T> _alone<T>(Future<T> Function() work) {
    final done = Completer<void>();
    final before = _turn;
    _turn = done.future;
    return before.then((_) => work()).whenComplete(done.complete);
  }

  Future<void> open() async {
    edge = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    edge.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      var gone = false;
      s.listen((_) {}, onDone: () => gone = true, onError: (_) => gone = true);
      final packet = Uint8List(188)
        ..fillRange(0, 188, 0xff)
        ..setAll(0, const [0x47, 0x01, 0x00, 0x10]);
      try {
        while (!gone) {
          for (var i = 0; i < 20; i++) {
            s.add(packet);
          }
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      } catch (_) {
      } finally {
        s.destroy();
      }
    });
    panel = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    panel.listen((r) {
      if (r.uri.path.endsWith('player_api.php')) {
        guides++;
        unawaited(_alone(() async {
          await Future<void>.delayed(guide);
          r.response.write('{"epg_listings":[]}');
          await r.response.close();
        }));
        return;
      }
      // El canal: el panel comprueba la cuenta y manda al servidor del flujo.
      unawaited(_alone(() async {
        r.response.statusCode = HttpStatus.found;
        r.response.headers.set(HttpHeaders.locationHeader,
            'http://127.0.0.1:${edge.port}${r.uri.path}');
        await r.response.close();
      }));
    });
  }

  String channel(int n) => 'http://127.0.0.1:${panel.port}/live/u/p/$n.ts';

  /// Como `IptvRepository.getShortEpg`: una petición al panel.
  Future<List<EpgEntry>?> shortEpg(String id) async {
    final client = HttpClient();
    try {
      final call = await client.getUrl(Uri.parse(
          'http://127.0.0.1:${panel.port}/player_api.php?action=get_short_epg&stream_id=$id'));
      await (await call.close()).drain<void>();
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  Future<void> close() async {
    await panel.close(force: true);
    await edge.close(force: true);
  }
}

/// Abre [url] como el reproductor y dice cuánto tarda en llegar el canal.
Future<(int ms, HttpClient client)> _tune(String url) async {
  final clock = Stopwatch()..start();
  final client = HttpClient();
  final response = await (await client.getUrl(Uri.parse(url))).close();
  final got = Completer<void>();
  response.listen((d) {
    if (!got.isCompleted) got.complete();
  }, onError: (_) {}, cancelOnError: true);
  await got.future.timeout(const Duration(seconds: 10));
  return (clock.elapsedMilliseconds, client);
}

void main() {
  late _Panel panel;
  final events = <(String, Map<String, Object>)>[];
  final trace = LiveOpenTrace.instance;

  setUp(() async {
    HttpOverrides.global = null;
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    events.clear();
    trace.debugReset();
    LiveEvents.instance
      ..clear()
      ..active = true;
    LiveRelay.onEvent = (e, d) {
      events.add((e, d));
      trace.relay(e, d);
    };
    await LiveRelay.ready();
    panel = _Panel();
    await panel.open();
  });
  tearDown(() async {
    trace.debugReset();
    LiveEvents.instance
      ..active = false
      ..clear();
    LiveRelay.onEvent = null;
    await LiveRelay.stop();
    await panel.close();
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });

  Map<String, Object> opened() => events.lastWhere((e) => e.$1 == 'abre').$2;

  test('la programación pedida a la vez retrasa el canal lo que tarde el '
      'panel; esperando a la imagen, nada', () async {
    final owner = LiveRelay.newOwner();
    final guide = _Panel.guide.inMilliseconds;

    // Sin nada más: lo que cuesta abrir.
    final (alone, c0) = await _tune(LiveRelay.urlFor(panel.channel(1), owner: owner));
    c0.close(force: true);
    final base = opened();
    expect(base['conexiones'], 2);
    expect(base['conexion_ms'], matches(RegExp(r'^\d+\+\d+$')),
        reason: 'una cifra por conexión');
    expect(base.containsKey('dns_ms'), isFalse,
        reason: 'el nombre se resuelve una sola vez, al conectar');
    // Con la máquina cargada todo tarda más: se compara con lo que tarda el
    // panel, no con cifras absolutas.
    expect(alone, lessThan(guide ~/ 2));

    // ANTES: la ficha del canal pregunta su programación al elegirlo.
    final before = <int>[];
    for (final n in [2, 3]) {
      final asked = panel.guides;
      unawaited(panel.shortEpg('$n'));
      // Hasta que el panel la tenga: con la máquina cargada puede tardar.
      for (var i = 0; i < 400 && panel.guides == asked; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final (ms, c) = await _tune(LiveRelay.urlFor(panel.channel(n), owner: owner));
      c.close(force: true);
      before.add(ms);
      expect(opened()['espera_ms'] as int, greaterThan(guide - 300),
          reason: 'el desglose dice dónde: callado con la conexión hecha');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    // AHORA: la misma pregunta pasa por EpgService, que espera a la imagen.
    final epg = EpgService(panel.shortEpg);
    final after = <int>[];
    for (final n in [4, 5]) {
      trace.begin('zapeo');
      final asked = panel.guides;
      final active = events.where((e) => e.$1 == 'activo').length;
      final pending = epg.entriesFor('$n');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final (ms, c) = await _tune(LiveRelay.urlFor(panel.channel(n), owner: owner));
      after.add(ms);
      expect(panel.guides, asked, reason: 'aún no se ha preguntado');
      // Lo que cuenta el relevo llega de su aislado, a veces después del dato.
      for (var i = 0;
          i < 400 && events.where((e) => e.$1 == 'activo').length == active;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Imagen: la consulta sale entonces.
      trace
        ..video()
        ..position(const Duration(milliseconds: 1))
        ..position(const Duration(milliseconds: 2));
      await pending;
      expect(panel.guides, asked + 1);
      c.close(force: true);
    }

    // ignore: avoid_print
    print('BANCO apertura ms: sola=$alone, con la programación a la vez='
        '$before, esperando a la imagen=$after (el panel tarda $guide ms en '
        'contestar a la programación)');
    for (final ms in before) {
      expect(ms, greaterThan(guide - 400));
    }
    for (final ms in after) {
      expect(ms, lessThan(guide ~/ 2));
    }
    final lines = LiveEvents.instance.lines
        .where((l) => l.contains('apertura fases'))
        .toList();
    expect(lines, hasLength(2));
    for (final line in lines) {
      expect(line, contains('panel_durante=0'));
      expect(line, contains('t_pedido='));
      expect(line, contains('t_respuesta='));
      expect(line, contains('t_dato='));
      expect(line, contains('conexiones=2'));
      expect(line, isNot(contains('127.0.0.1')));
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
