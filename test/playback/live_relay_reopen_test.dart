import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

// El experimento de reabrir la conexión atrasada (`qa_relay_reopen`, apagado de
// fábrica), contra un proveedor de mentira que CUENTA sus conexiones.

/// Un paquete TS con reloj (PCR) [ms] y contenido único.
Uint8List _paquete(int ms) {
  final base = ms * 90;
  final p = Uint8List(188)..fillRange(0, 188, ms & 0xff);
  p.setAll(0, [
    0x47, 0x41, 0x00, 0x30, 7, 0x10, //
    (base >> 25) & 0xff, (base >> 17) & 0xff, (base >> 9) & 0xff,
    (base >> 1) & 0xff, ((base & 1) << 7) | 0x7e, 0,
    (ms >> 24) & 0xff, (ms >> 16) & 0xff, (ms >> 8) & 0xff, ms & 0xff,
  ]);
  return p;
}

/// Emite un paquete por cada 40 ms de emisión. Una conexión nueva empieza
/// [rafaga] ms atrás y lo manda de golpe; después, al ritmo que le toque.
class _Proveedor {
  late final HttpServer server;
  final _reloj = Stopwatch();
  static const rafaga = 3000;

  int conexiones = 0, aLaVez = 0, maxALaVez = 0;

  /// A partir de este instante (ms) la PRIMERA conexión entrega a 0,3×.
  int? primeraLentaDesde;

  /// A partir de este instante (ms) la FUENTE va a 0,3× para todos.
  int? fuenteLentaDesde;

  /// Hasta dónde ha emitido la fuente (ms de emisión).
  int get fuente => _lento(_reloj.elapsedMilliseconds, fuenteLentaDesde);

  static int _lento(int t, int? desde) =>
      desde == null || t < desde ? t : desde + (t - desde) * 3 ~/ 10;

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _reloj.start();
    server.listen((r) async {
      final primera = ++conexiones == 1;
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      var fuera = false;
      aLaVez++;
      if (aLaVez > maxALaVez) maxALaVez = aLaVez;
      // La plaza se suelta en cuanto el cierre LLEGA, no cuando el bucle de
      // abajo se entera.
      void sale() {
        if (!fuera) aLaVez--;
        fuera = true;
      }

      s.listen((_) {}, onDone: sale, onError: (_) => sale());
      // Por dónde va esta conexión, en ms de emisión (múltiplo de 40).
      var va = (fuente - rafaga).clamp(0, 1 << 40) ~/ 40 * 40;
      try {
        while (!fuera) {
          var hasta = fuente;
          if (primera) {
            final suyo = _lento(_reloj.elapsedMilliseconds, primeraLentaDesde);
            if (suyo < hasta) hasta = suyo;
          }
          final b = BytesBuilder(copy: false);
          for (; va + 40 <= hasta; va += 40) {
            b.add(_paquete(va));
          }
          if (b.isNotEmpty) {
            s.add(b.takeBytes());
            await s.flush();
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      } catch (_) {
      } finally {
        sale();
        s.destroy();
      }
    });
  }

  String get canal => 'http://127.0.0.1:${server.port}/u/p/1';
}

/// Lo que recibe el reproductor: los relojes de los paquetes, en orden.
class _Oyente {
  final relojes = <int>[];
  final _resto = BytesBuilder();
  HttpClient? _c;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(url))).close();
    r.listen((d) {
      _resto.add(d);
      final todo = _resto.takeBytes();
      var i = 0;
      for (; i + 188 <= todo.length; i += 188) {
        // Los de relleno del latido no llevan reloj.
        if (todo[i + 1] & 0x1f == 0x1f && todo[i + 2] == 0xff) continue;
        relojes.add((todo[i + 12] << 24) |
            (todo[i + 13] << 16) |
            (todo[i + 14] << 8) |
            todo[i + 15]);
      }
      _resto.add(todo.sublist(i));
    }, onError: (_) {}, cancelOnError: true);
  }

  /// Ni repetido ni hacia atrás.
  bool get enOrden {
    for (var i = 1; i < relojes.length; i++) {
      if (relojes[i] <= relojes[i - 1]) return false;
    }
    return true;
  }

  void cierra() => _c?.close(force: true);
}

Future<void> _hasta(bool Function() listo, {int segundos = 15}) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < segundos) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(listo(), isTrue);
}

void main() {
  late _Proveedor p;
  late _Oyente o;
  final eventos = <String>[];
  Map<String, Object> datos(String e) => {
        for (final x in eventos.lastWhere((l) => l.startsWith('$e ')).split(' ').skip(1))
          x.split('=').first: int.tryParse(x.split('=').last) ?? x.split('=').last
      };

  Future<void> empieza({required bool encendido}) async {
    HttpOverrides.global = null;
    eventos.clear();
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    LiveRelay.reopenForced = encendido ? true : null;
    LiveRelay.reopenLagMs = 2000;
    LiveRelay.onEvent = (e, d) => eventos
        .add([e, for (final x in d.entries) '${x.key}=${x.value}'].join(' '));
    await LiveRelay.ready();
    p = _Proveedor();
    await p.abre();
    o = _Oyente();
  }

  tearDown(() async {
    o.cierra();
    await LiveRelay.stop();
    await p.server.close(force: true);
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = LiveRelay.reopenForced = null;
    LiveRelay.reopenLagMs = 8000;
    LiveRelay.onEvent = null;
  });

  test('de fábrica está apagado: una conexión que se atrasa no se toca',
      () async {
    await empieza(encendido: false);
    expect(LiveRelay.reopen, isFalse);
    p.primeraLentaDesde = 1000;
    await o.abre(LiveRelay.urlFor(p.canal, owner: LiveRelay.newOwner()));
    await Future<void>.delayed(const Duration(seconds: 7));
    expect(p.conexiones, 1);
    expect(eventos.where((e) => e.startsWith('atraso')), isEmpty);
    expect(o.enOrden, isTrue);
  });

  test('encendido, la conexión se atrasa 2 s: se cierra y se abre otra (nunca '
      'dos a la vez), la nueva trae de golpe lo que faltaba, se cose sin '
      'repetir y queda dicho que sirvió', () async {
    await empieza(encendido: true);
    expect(LiveRelay.reopen, isTrue);
    p.primeraLentaDesde = 1000;
    await o.abre(LiveRelay.urlFor(p.canal, owner: LiveRelay.newOwner()));
    await _hasta(() => eventos.any((e) => e.startsWith('reabre ')));
    expect(p.conexiones, 2);
    expect(p.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');
    expect(datos('atraso')['ms'], greaterThanOrEqualTo(2000));
    expect(eventos.where((e) => e.startsWith('corte motivo=atraso')),
        hasLength(1));
    expect(eventos.where((e) => e.startsWith('empalme ')), hasLength(1));
    final r = datos('reabre');
    expect(r['sirve'], 1, reason: '$eventos');
    expect(r['rafaga_ms'], greaterThanOrEqualTo(1500));
    expect(o.enOrden, isTrue, reason: 'sin repetir ni volver atrás');
    // Y el reproductor está otra vez al día: lo último, a menos de 1 s.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(p.fuente - o.relojes.last, lessThan(1000));
    // No hay más reaperturas: ya no se atrasa (y habría de pasar 1 min).
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(p.conexiones, 2);
    expect(p.maxALaVez, 1);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('encendido, la lenta es la FUENTE: se prueba una vez, la conexión nueva '
      'no trae nada de golpe, queda dicho que no sirvió y no se repite',
      () async {
    await empieza(encendido: true);
    p.fuenteLentaDesde = 1000;
    await o.abre(LiveRelay.urlFor(p.canal, owner: LiveRelay.newOwner()));
    await _hasta(() => eventos.any((e) => e.startsWith('reabre ')));
    final r = datos('reabre');
    expect(r['sirve'], 0, reason: '$eventos');
    expect(r['apagado'], 1);
    expect(p.conexiones, 2);
    expect(p.maxALaVez, 1);
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(p.conexiones, 2, reason: 'no servía: ni una más');
    expect(eventos.where((e) => e.startsWith('atraso')), hasLength(1));
    expect(o.enOrden, isTrue);
  }, timeout: const Timeout(Duration(seconds: 40)));
}
