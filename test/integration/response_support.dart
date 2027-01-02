import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/models/playlist_content_model.dart';

import 'live_server_support.dart';
import 'player_e2e_support.dart';

// Datos inventados: nada de esto es de nadie.
const usuario = 'usuario77';
const clave = 'clave_S3creta';
const galleta = 'galleta123';

/// Lo que contesta el proveedor en vez del vídeo.
enum Caso { pagina, json, rechazo, redirige, vacio }

/// Un proveedor que no sirve vídeo: contesta según [caso].
class NoEsVideo extends DirectoDePrueba {
  NoEsVideo(super.tester, this.caso, {this.cine = false});

  final Caso caso;
  final bool cine;
  int aLaVez = 0, maxALaVez = 0;
  int puerto = 0;

  @override
  ContentItem contenido(String base) {
    puerto = Uri.parse(base).port;
    return cine
        ? (ContentItem('peli', 'Película', '', app.ContentType.vod)
          ..url = '$base/movie/$usuario/$clave/9.mkv')
        : liveItem('$base/$usuario/$clave/1', 'Canal');
  }

  String get _pagina => '<!DOCTYPE html><html><head><title>Cuenta suspendida'
      '</title><style>p{color:red}</style></head><body><h1>Cuenta suspendida'
      '</h1><p>El usuario $usuario ($clave) no puede ver '
      'http://127.0.0.1:$puerto/$usuario/$clave/1 ahora.</p>'
      '<script>var u="$usuario";</script></body></html>';

  @override
  Future<void> sirve(HttpRequest r, Uint8List clip) async {
    peticiones++;
    aLaVez++;
    if (aLaVez > maxALaVez) maxALaVez = aLaVez;
    final o = r.response;
    var contada = true;
    void sale() {
      if (contada) aLaVez--;
      contada = false;
    }

    o.headers
      ..set('X-Reason', 'limit for $usuario')
      ..set('Set-Cookie', 'sid=$galleta');
    try {
      if (r.uri.path.startsWith('/aviso')) {
        o.headers.contentType = ContentType.html;
        o.write(_pagina);
      } else {
        switch (caso) {
          case Caso.pagina:
            o.headers.contentType = ContentType.html;
            o.write(_pagina);
          case Caso.json:
            o.headers.contentType = ContentType.json;
            o.write(jsonEncode({
              'error': 'max connections reached',
              'user': usuario,
              'password': clave,
            }));
          case Caso.rechazo:
            o.statusCode = HttpStatus.forbidden;
            o.headers.contentType = ContentType.html;
            o.write('<html><body>Forbidden: account $usuario expired'
                '</body></html>');
          case Caso.redirige:
            o.statusCode = HttpStatus.found;
            o.headers.set(HttpHeaders.locationHeader, '/aviso/$usuario');
            // El salto ya está contestado: quien lo sigue no es otra conexión
            // a la vez, es la misma petición.
            sale();
          case Caso.vacio:
            o.headers.contentType = ContentType('video', 'mp2t');
        }
      }
      await o.close();
    } catch (_) {
    } finally {
      sale();
    }
  }

  bool espera() => find.textContaining('Reintentando').evaluate().isNotEmpty;

  /// Todo lo que se lee en pantalla.
  String pantalla() => [
        for (final e in find.byType(Text).evaluate())
          (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText(),
      ].whereType<String>().join('\n');

  /// Todo lo que queda apuntado: registro del directo, registro general y lo
  /// que saldría en «Enviar diagnóstico».
  String apuntado() => [
        ...LiveEvents.instance.lines,
        for (final e in DiagnosticLog.instance.entries) e.toText(),
        jsonEncode(ProviderResponses.instance.export()),
      ].join('\n');

  /// Ni en pantalla ni apuntado hay nada de la cuenta ni del servidor.
  void sinDatosPrivados() {
    final todo = '${pantalla()}\n${apuntado()}'.toLowerCase();
    for (final no in [usuario, clave, 's3creta', galleta]) {
      expect(todo, isNot(contains(no.toLowerCase())), reason: no);
    }
    final respuestas = [
      pantalla(),
      for (final l in apuntado().split('\n'))
        if (l.contains('respuesta')) l,
      jsonEncode(ProviderResponses.instance.export()),
    ].join('\n');
    for (final no in ['127.0.0.1', ':$puerto', 'set-cookie', 'location']) {
      expect(respuestas.toLowerCase(), isNot(contains(no)), reason: no);
    }
  }
}

/// Lo que debe leerse en pantalla en cada caso.
String mensaje(Caso caso, {bool directo = true}) => switch (caso) {
      Caso.pagina || Caso.redirige => 'El proveedor no está sirviendo este '
          'contenido ahora (respuesta 200, página web).',
      Caso.json => 'El proveedor no está sirviendo este contenido ahora '
          '(respuesta 200, datos JSON).',
      Caso.vacio => directo
          ? 'El proveedor respondió sin contenido (canal no disponible ahora).'
          : 'El proveedor respondió sin contenido (no disponible ahora).',
      Caso.rechazo => 'El proveedor rechaza la conexión (¿cuenta caducada o '
          'demasiadas conexiones?).',
    };

/// Lo que dice el proveedor, ya enmascarado, en cada caso.
String? dice(Caso caso) => switch (caso) {
      Caso.pagina || Caso.redirige => 'Cuenta suspendida — El usuario *** '
          '(***) no puede ver [dirección en servidor A] ahora.',
      Caso.json => 'max connections reached',
      Caso.rechazo => 'Forbidden: account *** expired',
      Caso.vacio => null,
    };

/// Abre, espera al aviso y comprueba pantalla, registro y datos privados.
/// [directo]: un canal (se sigue reintentando salvo rechazo); si no, cine.
Future<void> compruebaRespuesta(WidgetTester t, Caso caso,
    {required bool directo}) async {
  ProviderResponses.instance.clear();
  final d = NoEsVideo(t, caso, cine: !directo);
  await d.abre();
  final para = caso == Caso.rechazo || !directo;
  // Con el relevo el mensaje sale al primer intento; un rechazo acaba en la
  // pantalla de error tras los intentos de siempre.
  await d.hasta(
      () =>
          d.pantalla().contains(mensaje(caso, directo: directo)) &&
          (!para || d.error()),
      150,
      ritmo: 2);
  // ignore: avoid_print
  print('RESPUESTA ${caso.name} directo=$directo peticiones=${d.peticiones}'
      ' max_a_la_vez=${d.maxALaVez} error=${d.error()} espera=${d.espera()}\n'
      '${d.pantalla()}\n'
      '${d.apuntado().split('\n').where((l) => l.contains('respuesta')).take(2).join('\n')}');
  expect(d.pantalla(), contains(mensaje(caso, directo: directo)));
  if (dice(caso) case final texto?) expect(d.pantalla(), contains(texto));
  expect(find.text('Intentar de nuevo'), findsOneWidget);
  expect(d.pantalla(), isNot(contains('dañado')));
  expect(d.error(), para, reason: 'pantalla de error');
  expect(d.espera(), !para, reason: '«Reintentando…»');
  expect(d.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');

  final r = ProviderResponses.instance.recent.last;
  expect(r.status, caso == Caso.rechazo ? 403 : 200);
  expect(r.hops, caso == Caso.redirige ? 1 : 0);
  expect(r.otherServer, isFalse);
  expect(r.headers['x-reason'], 'limit for ***');
  final linea = d
      .apuntado()
      .split('\n')
      .lastWhere((l) => RegExp('respuesta:? estado=').hasMatch(l));
  expect(linea, contains('estado=${r.status} '));
  expect(linea, contains('saltos=${r.hops} servidor=mismo'));
  expect(linea, contains('texto="'));
  d.sinDatosPrivados();

  // Se VE: está delante, no debajo de un cartel de apertura.
  void seVe() {
    expect(
        find.textContaining(mensaje(caso, directo: directo)).hitTestable(),
        findsOneWidget,
        reason: 'el mensaje del proveedor, visible');
    for (final cartel in [
      'Preparando',
      'Reproducir ahora',
      'El servidor está tardando',
      'Está tardando más',
    ]) {
      expect(d.pantalla(), isNot(contains(cartel)), reason: cartel);
    }
  }

  seVe();
  if (!para) {
    // Sigue probando solo, sin amontonar conexiones, y el mensaje sigue
    // delante todo el rato.
    final antes = d.peticiones;
    await d.hasta(() {
      seVe();
      return d.peticiones > antes;
    }, 120, ritmo: 4);
    seVe();
    expect(d.peticiones, greaterThan(antes), reason: 'sigue reintentando');
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1);
  } else {
    final antes = d.peticiones;
    await d.hasta(() => false, 6, ritmo: 6);
    expect(d.peticiones, antes, reason: 'parado: no insiste');
  }
  d.sinDatosPrivados();
  await disposePlayerCleanly(t);
}
