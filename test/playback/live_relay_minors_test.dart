import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/relevo_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';

const _video = 0x100;

/// El fotograma [f]: 8 paquetes de vídeo con su número de serie, reloj en el
/// primero.
Uint8List _fotograma(int f) {
  final out = BytesBuilder();
  for (var k = 0; k < 8; k++) {
    final serie = f * 8 + k;
    final p = Uint8List(188)..fillRange(0, 188, 0xff);
    p[0] = 0x47;
    p[1] = (k == 0 ? 0x40 : 0) | (_video >> 8);
    p[2] = _video & 0xff;
    var at = 4;
    if (k == 0) {
      final pcr = f * 3600;
      p[3] = 0x30 | (serie & 0xf);
      p.setAll(4, [
        7, 0x10, (pcr >> 25) & 0xff, (pcr >> 17) & 0xff, (pcr >> 9) & 0xff,
        (pcr >> 1) & 0xff, (pcr & 1) << 7, 0, //
      ]);
      at = 12;
    } else {
      p[3] = 0x10 | (serie & 0xf);
    }
    ByteData.sublistView(p).setUint32(at, serie);
    for (var i = at + 4; i < 188; i++) {
      p[i] = (serie * 31 + i) & 0xff;
    }
    out.add(p);
  }
  return out.toBytes();
}

/// Un servidor que hace en cada conexión lo que diga [sirve].
class _Servidor {
  late final HttpServer server;
  int conexiones = 0;
  late Future<void> Function(int n, Socket s) sirve;

  /// Lo que contesta antes de soltar el zócalo (tipo y, si no es flujo, cuerpo).
  (ContentType, List<int>?) Function(int n) cabecera =
      (_) => (ContentType('video', 'mp2t'), null);

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final n = ++conexiones;
      final (tipo, cuerpo) = cabecera(n);
      r.response.headers.contentType = tipo;
      if (cuerpo != null) {
        r.response.add(cuerpo);
        return r.response.close();
      }
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      s.listen((_) {}, onError: (_) {});
      try {
        await sirve(n, s);
      } catch (_) {
      } finally {
        s.destroy();
      }
    });
  }

  String get canal => 'http://127.0.0.1:${server.port}/u/p/1';
}

class _Oyente {
  final _todo = BytesBuilder();
  HttpClient? _c;
  int estado = 0;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final llamada = await c.getUrl(Uri.parse(url));
    llamada.followRedirects = false;
    final r = await llamada.close();
    estado = r.statusCode;
    r.listen(_todo.add, onError: (_) {}, cancelOnError: true);
  }

  /// Paquetes recibidos que no son de relleno.
  int get utiles {
    final d = _todo.toBytes();
    var n = 0;
    for (var i = 0; i + 188 <= d.length; i += 188) {
      if (((d[i + 1] & 0x1f) << 8 | d[i + 2]) != 0x1fff) n++;
    }
    return n;
  }

  int get bytes => _todo.length;

  void cierra() => _c?.close(force: true);
}

Future<void> _hasta(bool Function() listo, [int segundos = 15]) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < segundos) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(listo(), isTrue);
}

void main() {
  late _Servidor p;
  late List<(String, Map<String, Object>)> pasa;
  List<String> nombres() => [for (final e in pasa) e.$1];

  setUp(() async {
    HttpOverrides.global = null; // flutter_test contesta 400 a todo HttpClient
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    pasa = [];
    LiveRelay.onEvent = (e, d) => pasa.add((e, d));
    await LiveRelay.ready();
    p = _Servidor();
    await p.abre();
  });
  tearDown(() async {
    await LiveRelay.stop();
    LiveRelay.onEvent = null;
    await p.server.close(force: true);
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });

  test('un canal que tras el corte lleva más de 8 s sin dar nada nuevo: el '
      'relevo lo dice (`espera`) y, al volver, empalma', () async {
    p.sirve = (n, s) async {
      if (n == 1) {
        for (var f = 0; f < 200; f += 10) {
          for (var i = f; i < f + 10; i++) {
            s.add(_fotograma(i));
          }
          await s.flush();
        }
        return; // cierra
      }
      // Vuelve repitiendo lo ya emitido, con cuentagotas, 9 s; luego sigue.
      final reloj = Stopwatch()..start();
      var f = 100;
      while (reloj.elapsedMilliseconds < 9000) {
        s.add(_fotograma(100 + (f++ - 100) % 90));
        await s.flush();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      for (var i = 190; i < 400; i++) {
        s.add(_fotograma(i));
        if (i % 10 == 0) {
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
      await s.flush();
      await Future<void>.delayed(const Duration(seconds: 30));
    };
    final o = _Oyente();
    await o.abre(LiveRelay.urlFor(p.canal));
    await _hasta(() => nombres().contains('corte'));
    await _hasta(() => o.utiles == 200 * 8);
    final reloj = Stopwatch()..start();
    await _hasta(() => nombres().contains('espera'), 12);
    expect(reloj.elapsedMilliseconds, inInclusiveRange(7000, 9500));
    expect(o.utiles, 200 * 8, reason: 'mientras tanto, solo latido');
    expect(nombres(), isNot(contains('empalme')));
    await _hasta(() => nombres().contains('empalme'), 6);
    await _hasta(() => o.utiles == 400 * 8, 5);
    expect(nombres(), isNot(contains('discontinuidad')));
    expect(nombres().where((e) => e == 'espera').length, 1);
    o.cierra();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('el aviso se enciende con `espera` y se apaga al volver la imagen, al '
      'abrir otro canal', () {
    expect(relayWaits('espera', false), isTrue);
    expect(relayWaits('abre', true), isTrue, reason: 'un intento no es imagen');
    expect(relayWaits('corte', true), isTrue);
    for (final e in ['empalme', 'discontinuidad', 'activo', 'directo', 'vuelve']) {
      expect(relayWaits(e, true), isFalse, reason: e);
    }
    expect(relayWaits('fin', true), isTrue, reason: 'sigue el reproductor');
    expect(relayWaits('silencio', true), isTrue);
    expect(relayWaits('abre', false), isFalse);
  });

  test('un 200 vacío, o con cuatro bytes, no deja el canal «directo»: a la '
      'siguiente, que ya emite, pasa por el relevo', () async {
    p.cabecera = (n) => switch (n) {
          1 => (ContentType('video', 'mp2t'), <int>[]),
          // El reproductor, redirigido, y las siguientes aperturas:
          2 => (ContentType.text, 'nada'.codeUnits),
          _ => (ContentType('video', 'mp2t'), null),
        };
    p.sirve = (n, s) async {
      for (var f = 0; f < 400; f++) {
        s.add(_fotograma(f));
        if (f % 10 == 0) {
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
      await Future<void>.delayed(const Duration(seconds: 30));
    };
    for (var vez = 1; vez <= 2; vez++) {
      final local = LiveRelay.urlFor(p.canal);
      expect(local, startsWith('http://127.0.0.1:'));
      expect(local, isNot(p.canal), reason: 'vez $vez');
      final o = _Oyente();
      await o.abre(local);
      // Vacío: que reintente, sin mandarlo a probar por su cuenta.
      expect(o.estado,
          vez == 1 ? HttpStatus.gatewayTimeout : HttpStatus.found);
      o.cierra();
    }
    final o = _Oyente();
    final local = LiveRelay.urlFor(p.canal);
    expect(local, isNot(p.canal));
    await o.abre(local);
    expect(o.estado, HttpStatus.ok);
    await _hasta(() => o.utiles > 100);
    expect(nombres().where((e) => e == 'directo').length, 1);
    expect(nombres(), contains('activo'));
    o.cierra();
  });

  test('una lista HLS sí se recuerda: la siguiente vez ni pasa por el relevo',
      () async {
    p.cabecera = (_) => (
          ContentType.text, // mal etiquetada: se reconoce por cómo empieza
          '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\ns1.ts\n'.codeUnits
        );
    final o = _Oyente();
    final local = LiveRelay.urlFor(p.canal);
    expect(local, isNot(p.canal));
    await o.abre(local);
    expect(o.estado, HttpStatus.found);
    await _hasta(() => LiveRelay.urlFor(p.canal) == p.canal);
    o.cierra();
  });

  test('el interruptor es un ajuste: en Avanzado, encendido de fábrica, con la '
      'clave que lee el relevo y dentro de la copia', () {
    expect(liveRelayEnabled.name, LiveRelay.preference);
    expect(liveRelayEnabled.defaultValue, isTrue);
    expect(liveRelayEnabled.setting!.kind, SettingKind.toggle);
    expect(liveRelayEnabled.setting!.section, SettingSection.advanced);
    expect(PrefsRegistry.find(LiveRelay.preference), same(liveRelayEnabled));
    expect(PrefsRegistry.settings, contains(liveRelayEnabled));
    final ids = [for (final e in SettingsRegistry.entries) e.id];
    expect(ids, contains(LiveRelay.preference));
    expect(ids.indexOf(LiveRelay.preference), ids.indexOf('developer') + 1,
        reason: 'justo debajo de «Desarrollador»');
  });
}
