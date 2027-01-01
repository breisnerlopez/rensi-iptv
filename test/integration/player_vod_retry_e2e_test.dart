import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/models/playlist_content_model.dart';

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

/// Una película de 40 s servida como lo hace un proveedor: por rangos y a un
/// ritmo parecido al de verla. [guion] dice qué hacer con cada petición; al
/// acabarse, se sirve bien.
class _Pelicula extends DirectoDePrueba {
  _Pelicula(super.tester, {this.empiezaEn});

  @override
  final int? empiezaEn;
  final _archivo = File('test/fixtures/pelicula_40s.mp4').readAsBytesSync();
  final guion = <Object>[];
  int abiertas = 0, simultaneas = 0;

  /// Mientras es cierto, lo que se está sirviendo se corta.
  bool corta = false;

  /// A la app, que pregunta el código, no se le contesta.
  bool callaALaApp = false;
  int preguntas = 0;

  @override
  ContentItem contenido(String base) =>
      ContentItem('$base/p.mp4', 'Película', '', app.ContentType.vod);

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    final clip = _archivo;
    peticiones++;
    if (++abiertas > simultaneas) simultaneas = abiertas;
    final socket = await r.response.detachSocket(writeHeaders: false);
    var fuera = false;
    unawaited(socket.drain<void>().catchError((_) {}).whenComplete(() {
      fuera = true;
    }));
    try {
      // La pregunta de la app pide solo el principio (para leer qué le
      // contestan); mpv pide desde un punto hasta el final.
      final app = r.headers.value('range') == 'bytes=0-2047';
      if (app) preguntas++;
      final paso = app && callaALaApp
          ? 'calla'
          : guion.isEmpty ? HttpStatus.ok : guion.removeAt(0);
      if (paso == 'calla') {
        while (!fuera) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        return;
      }
      if (paso != HttpStatus.ok) {
        socket.write('HTTP/1.1 $paso X\r\nContent-Length: 0\r\n'
            'Connection: close\r\n\r\n');
        await socket.flush();
        return;
      }
      final desde = int.parse(RegExp(r'bytes=(\d+)-')
              .firstMatch(r.headers.value('range') ?? '')?[1] ??
          '0');
      socket.write('HTTP/1.1 206 X\r\nContent-Type: video/mp4\r\n'
          'Accept-Ranges: bytes\r\nConnection: close\r\n'
          'Content-Length: ${clip.length - desde}\r\n'
          'Content-Range: bytes $desde-${clip.length - 1}/${clip.length}\r\n\r\n');
      final trozo = clip.length ~/ 400; // 0,1 s de vídeo
      for (var i = desde; i < clip.length && !fuera && !corta; i += trozo) {
        socket.add(Uint8List.sublistView(
            clip, i, i + trozo > clip.length ? clip.length : i + trozo));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } catch (_) {
    } finally {
      abiertas--;
      socket.destroy();
    }
  }
}

// Con el libmpv de verdad.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  bool dice(String s) => find.textContaining(s).evaluate().isNotEmpty;

  void prueba(String nombre, Future<void> Function(WidgetTester) cuerpo) =>
      testWidgets(nombre, (t) async {
        await cuerpo(t);
        await disposePlayerCleanly(t);
      }, timeout: const Timeout(Duration(seconds: 150)));

  for (final (que, paso, veces) in [
    ('503 dos veces', 503 as Object, 2),
    ('sin respuesta una vez', 'calla' as Object, 1),
  ]) {
    prueba('al reanudar, $que: lo dice, reintenta y empieza en su punto',
        (t) async {
      final p = _Pelicula(t, empiezaEn: 8000);
      // Tras el segundo fallo la app pregunta una vez por el código.
      p.guion.addAll(List.filled(veces > 1 ? veces + 1 : veces, paso));
      await p.abre();
      var aviso = false;
      await p.hasta(() {
        aviso |= dice('Reintentando…');
        return p.posicion.inMilliseconds > 8500 || p.error();
      }, 60);
      debugPrint('VOD $que: ${p.peticiones} peticiones, '
          'a la vez ${p.simultaneas}, en ${p.posicion}');
      expect(p.error(), isFalse);
      expect(aviso, isTrue);
      expect(p.posicion.inSeconds, inInclusiveRange(8, 12));
      expect(p.simultaneas, 1);
    });
  }

  prueba('corte a mitad: vuelve donde iba', (t) async {
    final p = _Pelicula(t);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 3, 30);
    p.corta = true;
    await p.hasta(() => p.abiertas == 0, 10);
    p.guion.add(502);
    p.corta = false;
    var atras = false;
    var antes = p.posicion;
    await p.hasta(() {
      final ahora = p.posicion;
      // El 0 de mientras se reabre no cuenta.
      if (ahora > Duration.zero) {
        atras |= ahora < antes - const Duration(seconds: 3);
        antes = ahora;
      }
      return p.posicion.inSeconds >= 13 || p.error();
    }, 60);
    debugPrint('VOD corte: ${p.peticiones} peticiones, '
        'a la vez ${p.simultaneas}, en ${p.posicion}');
    expect(p.error(), isFalse);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(13));
    expect(atras, isFalse, reason: 'conserva el punto');
    expect(p.simultaneas, 1);
  });

  prueba('servidor caído: 4 reintentos y pantalla de error', (t) async {
    final p = _Pelicula(t);
    p.guion.addAll(List.filled(50, 503));
    await p.abre();
    final reloj = Stopwatch()..start();
    await p.hasta(p.error, 60);
    debugPrint('VOD caído: ${p.peticiones} peticiones en ${reloj.elapsed}');
    expect(p.error(), isTrue);
    expect(p.peticiones, 6);
    expect(reloj.elapsed.inSeconds, inInclusiveRange(14, 25));
    expect(p.simultaneas, 1);
    expect(find.text('Intentar de nuevo'), findsOneWidget);
  });

  prueba('salir mientras se pregunta: se corta y no hay ni una petición más',
      (t) async {
    final p = _Pelicula(t)..callaALaApp = true;
    p.guion.addAll(List.filled(50, 503));
    await p.abre();
    await p.hasta(() => p.preguntas > 0 && p.abiertas == 1, 20);
    expect(p.abiertas, 1);
    final n = p.peticiones;
    await t.pumpWidget(const SizedBox());
    await p.hasta(() => p.abiertas == 0, 1);
    expect(p.abiertas, 0, reason: 'la pregunta se corta al salir');
    await p.hasta(() => false, 10);
    expect(p.peticiones, n);
  });

  for (final estado in [401, 403, 404]) {
    prueba('$estado: lo confirma una vez y para', (t) async {
      final p = _Pelicula(t);
      p.guion.addAll(List.filled(50, estado));
      await p.abre();
      await p.hasta(p.error, 30);
      expect(p.error(), isTrue);
      await p.hasta(() => false, 8, ritmo: 4);
      debugPrint('VOD $estado: ${p.peticiones} peticiones');
      expect(p.peticiones, 3, reason: 'dos aperturas y una pregunta');
      expect(p.simultaneas, 1);
    });
  }
}
