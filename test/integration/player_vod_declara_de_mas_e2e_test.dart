import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:rensi_iptv/services/player_state.dart';

import 'harness.dart';
import 'player_e2e_support.dart';
import 'vod_server_support.dart';

// Un archivo que declara más de lo que trae acaba «cerca del final» sin llegar
// a él: se comprueba reabriendo ahí, y si vuelve a acabar, era el final.

/// El episodio 1 declara 40 s pero solo trae el 80 % de los bytes, siempre.
class Truncada extends PeliculaDePrueba {
  Truncada(super.t) : super(episodios: 2, pausaMs: 40);
  final _f = File('test/fixtures/pelicula_40s.mp4').readAsBytesSync();
  @override
  Future<void> sirve(HttpRequest r, Uint8List c) async {
    if (r.uri.path != '/e1.mp4') return super.sirve(r, c);
    peticiones++;
    pedidos.add(r.uri.path);
    final fin = _f.length * 8 ~/ 10;
    final range = r.headers.value('range');
    registro.add('llega ${r.uri.path} ($range)');
    final socket = await r.response.detachSocket(writeHeaders: false);
    var fuera = false;
    unawaited(socket.drain<void>().catchError((_) {}).whenComplete(() {
      fuera = true;
    }));
    try {
      final desde =
          int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range ?? '')?[1] ?? '0');
      socket.write('HTTP/1.1 206 X\r\nContent-Type: video/mp4\r\n'
          'Accept-Ranges: bytes\r\nConnection: close\r\n'
          'Content-Length: ${_f.length - desde}\r\n'
          'Content-Range: bytes $desde-${_f.length - 1}/${_f.length}\r\n\r\n');
      final trozo = _f.length ~/ 400;
      for (var i = desde; i < fin && !fuera; i += trozo) {
        socket.add(Uint8List.sublistView(_f, i, i + trozo > fin ? fin : i + trozo));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } catch (_) {
    } finally {
      socket.destroy();
    }
  }
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets(
      'episodio que declara más de lo que trae: comprobado una vez y sin '
      'avisos, pasa al siguiente', (t) async {
    final p = Truncada(t);
    try {
      await p.abre();
      final reloj = Stopwatch()..start();
      var aviso = false, grande = false, error = false, tope = Duration.zero;
      int? pasaA;
      var dicho = -1;
      await p.hasta(() {
        if (PlayerState.currentIndex == 0 && p.posicion > tope) tope = p.posicion;
        aviso |= p.aviso();
        grande |= find.text('Intentar de nuevo').evaluate().isNotEmpty;
        error |= p.error();
        if (reloj.elapsed.inSeconds ~/ 5 > dicho) {
          dicho = reloj.elapsed.inSeconds ~/ 5;
          debugPrint('REV ${reloj.elapsed.inSeconds} s: idx '
              '${PlayerState.currentIndex} pos ${p.posicion} aviso ${p.aviso()} '
              'pet ${p.peticiones}');
        }
        if (PlayerState.currentIndex == 1) pasaA ??= reloj.elapsed.inSeconds;
        return pasaA != null || error;
      }, 120);
      debugPrint('REV FIN: tope $tope, pasa al 2 a los $pasaA s, aviso $aviso, '
          'grande $grande, error $error, peticiones ${p.peticiones}\n'
          '${p.pedidos.join(' ')}');
      expect(error, isFalse);
      expect(pasaA, isNotNull, reason: 'acaba pasando al episodio 2');
      expect(tope.inSeconds, inInclusiveRange(28, 34),
          reason: 'se vio entero lo que había');
      expect(aviso, isFalse, reason: 'la comprobación es silenciosa');
      expect(grande, isFalse);
      // El archivo, su índice, la comprobación y el episodio siguiente.
      expect(p.peticiones, lessThanOrEqualTo(12)); // con los reenganches de FFmpeg
    } finally {
      await disposePlayerCleanly(t);
    }
  }, timeout: const Timeout(Duration(seconds: 200)));
}
