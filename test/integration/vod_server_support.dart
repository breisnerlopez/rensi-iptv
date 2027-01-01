// Una película (o una serie) de mentira para las pruebas con el libmpv de verdad.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'live_server_support.dart';

/// Una película de 40 s servida como lo hace un proveedor: por rangos y a un
/// ritmo parecido al de verla. [guion] dice qué hacer con cada petición; al
/// acabarse, se sirve bien.
class PeliculaDePrueba extends DirectoDePrueba {
  PeliculaDePrueba(super.tester,
      {this.empiezaEn, this.episodios = 0, this.pausaMs = 40});

  /// Lo que se tarda en servir cada 0,1 s de vídeo: 40, a dos veces y media
  /// el ritmo de verlo; 90, casi al ritmo (apenas queda nada guardado).
  final int pausaMs;

  @override
  final int? empiezaEn;
  final _archivo = File('test/fixtures/pelicula_40s.mp4').readAsBytesSync();
  final guion = <Object>[];
  int abiertas = 0, simultaneas = 0;

  /// Mientras es cierto, lo que se está sirviendo se corta.
  bool corta = false;

  /// Sin red: lo que se sirve se corta y a lo que llega ni se le contesta.
  /// `rechaza` cierra la conexión nada más llegar; `calla` la deja abierta.
  String? caida;

  /// Episodios en la cola; 0 es una película suelta.
  final int episodios;

  /// Lo pedido, por orden.
  final pedidos = <String>[];

  /// Cuándo llegó y se fue cada petición.
  final registro = <String>[];
  final _reloj = Stopwatch()..start();

  /// A la app, que pregunta el código, no se le contesta.
  bool callaALaApp = false;
  int preguntas = 0;

  // El panel de pausa de un episodio usa los colores de la app.
  @override
  ThemeData? get tema => episodios == 0 ? null : AppThemes.darkTheme;

  @override
  ContentItem contenido(String base) => episodios == 0
      ? ContentItem('$base/p.mp4', 'Película', '', app.ContentType.vod)
      : _episodio(base, 1);

  ContentItem _episodio(String base, int n) =>
      ContentItem('$base/e$n.mp4', 'Episodio $n', '', app.ContentType.series);

  @override
  List<ContentItem> cola(ContentItem item, String base) => [
        item,
        for (var n = 2; n <= episodios; n++) _episodio(base, n),
      ];

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    final clip = _archivo;
    peticiones++;
    pedidos.add(r.uri.path);
    if (++abiertas > simultaneas) simultaneas = abiertas;
    final n = peticiones;
    registro.add('${_reloj.elapsedMilliseconds} ms: llega $n ${r.uri.path} '
        '(${r.headers.value('range')}), abiertas $abiertas, caída $caida');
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
      if (caida == 'rechaza') return;
      final sinRed = caida == 'calla';
      final paso = (app && callaALaApp) || sinRed
          ? 'calla'
          // [estado]: mientras no sea 200, eso contesta a todo.
          : estado != HttpStatus.ok
              ? estado
              : guion.isEmpty ? HttpStatus.ok : guion.removeAt(0);
      if (paso == 'calla') {
        while (!fuera && (!sinRed || caida == 'calla')) {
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
      for (var i = desde; i < clip.length && !fuera && !corta && caida == null;
          i += trozo) {
        socket.add(Uint8List.sublistView(
            clip, i, i + trozo > clip.length ? clip.length : i + trozo));
        await socket.flush();
        await Future<void>.delayed(Duration(milliseconds: pausaMs));
      }
      // Sin red no se cierra nada: sencillamente deja de llegar.
      while (!fuera && caida == 'calla') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } catch (_) {
    } finally {
      abiertas--;
      registro.add('${_reloj.elapsedMilliseconds} ms: se va $n');
      socket.destroy();
    }
  }
}

