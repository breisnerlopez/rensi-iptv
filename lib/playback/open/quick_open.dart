import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/playback/open/quick_open_server.dart';

/// Un título que se estaba reproduciendo por el intermediario y que el
/// proveedor dejó de servir. [url] es la dirección original.
class QuickOpenFailure {
  const QuickOpenFailure(this.url);
  final String url;
}

/// Abre películas y episodios con menos conexiones al proveedor.
///
/// Cada conexión cuesta uno o dos segundos. Un MP4 con el índice al final
/// necesita tres (principio, índice y vuelta al principio) y reanudar, otras
/// tres. Un intermediario local, en su propio isolate, conserva lo ya recibido
/// —la vuelta al principio no se vuelve a pedir— y guarda en disco el índice de
/// lo último que se abrió, para que reanudar sea una sola conexión.
///
/// En incógnito, y con títulos de categorías ocultas, con PIN o para adultos
/// ([setPrivate]), no deja nada en el disco: lo guardado de otra vez se lee sin
/// tocarlo, y lo nuevo vive en memoria mientras se ve. Retomar cuesta entonces
/// lo que la primera vez.
///
/// Es una ayuda: si no arranca, [urlFor] devuelve la dirección de siempre.
abstract final class QuickOpen {
  static Future<void>? _starting;
  static SendPort? _server;
  static String _base = '';
  static final _ids = <String, int>{};
  static final _urls = <String, String>{};
  static final _failures = StreamController<QuickOpenFailure>.broadcast();
  static final _saved = StreamController<bool>.broadcast();

  /// Cada pieza que acaba de escribirse en el disco: `true`, un índice.
  @visibleForTesting
  static Stream<bool> get saved => _saved.stream;

  /// En pruebas el proveedor es un servidor de esta misma máquina.
  @visibleForTesting
  static bool allowLoopback = false;
  @visibleForTesting
  static Directory? cacheDirectory;

  static Stream<QuickOpenFailure> get failures => _failures.stream;

  /// Los tests de pantalla llevan un reloj falso y un isolate no les contesta:
  /// ahí solo se usa si el test da su carpeta.
  static bool get _off =>
      cacheDirectory == null && Platform.environment.containsKey('FLUTTER_TEST');

  static bool get running => _server != null;

  /// El proveedor acaba de rechazar o cortar. Si un título no se abre y esto es
  /// falso, quien falla es el intermediario.
  static bool get providerFailed =>
      DateTime.now().difference(_refusedAt) < const Duration(minutes: 1);
  static DateTime _refusedAt = DateTime(0);

  /// Lo último que contestó el proveedor a [url] desde que se abrió (504 si
  /// calló); null si aún nada.
  static int? statusOf(String url) => _status[url];
  static final Map<String, int> _status = {};

  /// Cortaron o rechazaron una descarga adelantada: quizá otro aparato usa la
  /// cuenta. No se adelanta nada, de ningún título, durante [aheadRest].
  static bool get aheadPaused => DateTime.now().difference(_droppedAt) < aheadRest;
  static const Duration aheadRest = Duration(minutes: 30);
  static DateTime _droppedAt = DateTime(0);
  static int _aheadRunning = 0;

  /// Arranca el intermediario si hace falta. No falla nunca.
  static Future<void> ready() async {
    if (_off) return;
    await (_starting ??= _start())
        .timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  static Future<void> _start() async {
    try {
      final cache = cacheDirectory ??
          Directory('${(await getTemporaryDirectory()).path}/arranque');
      final random = Random.secure();
      final secret = [
        for (var i = 0; i < 16; i++)
          random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      final started = Completer<(SendPort, int)>();
      final port = ReceivePort();
      SendPort? mine;
      port.listen((message) {
        switch (message) {
          case (final SendPort commands, final int number):
            started.complete((commands, number));
          case (
              'asked',
              final String url,
              final int from,
              final int status,
              final int ms,
              final int open,
              final int trips
            ):
            // Una línea por petición al proveedor, sin direcciones. `viajes`: 1,
            // o más si el proveedor redirige.
            debugPrint('RENSI_ARRANQUE pide desde=$from estado=$status ms=$ms'
                ' abiertas=$open viajes=$trips');
            _status[url] = status;
            if (status >= 300) _refusedAt = DateTime.now();
          case (
              'served',
              final int from,
              final int bytes,
              final int network,
              final int player,
              final String box,
              final int size
            ):
            debugPrint('RENSI_ARRANQUE sirve desde=$from bytes=$bytes red=$network'
                ' reproductor=$player caja=$box pieza=$size');
          case ('ahead', final int bytes, final int ms, final bool whole):
            debugPrint('RENSI_ARRANQUE adelanta bytes=$bytes ms=$ms entero=$whole');
          case ('pass', final int status, final int ms, final bool oneUse):
            // La dirección a la que redirige el proveedor no valió otra vez.
            debugPrint('RENSI_ARRANQUE pase estado=$status ms=$ms'
                ' un_uso=${oneUse ? 1 : 0}');
          case 'dropped':
            debugPrint('RENSI_ARRANQUE adelanta: cortado, se deja');
            _droppedAt = DateTime.now();
          case ('failed', final String url):
            debugPrint('RENSI_ARRANQUE falla');
            _refusedAt = DateTime.now();
            _failures.add(QuickOpenFailure(url));
          case ('saved', final bool tail):
            if (identical(_server, mine)) _saved.add(tail); // no de uno ya parado
          default: // el isolate no pudo abrir el puerto o terminó
            if (!started.isCompleted) started.completeError(StateError('$message'));
            // El aviso de uno ya parado puede llegar con el siguiente en marcha.
            if (identical(_server, mine)) _server = null;
            port.close();
        }
      });
      await Isolate.spawn(quickOpenMain, (port.sendPort, secret, cache.path),
          debugName: 'arranque', onExit: port.sendPort);
      final (commands, number) = await started.future;
      _base = 'http://127.0.0.1:$number/$secret';
      _server = mine = commands;
      if (_private) commands.send(('private', true));
    } catch (e) {
      debugPrint('intermediario de arranque: ${e.runtimeType}');
    }
  }

  /// Lo que se abra y lo que ya esté abierto no deja rastro en el disco
  /// mientras [on]. Antes de [urlFor]: cada título lo toma al darse de alta.
  static void setPrivate(bool on) {
    if (_private == on) return;
    _private = on;
    _server?.send(('private', on));
  }

  static bool _private = false;

  /// Empieza un reproductor: lo que se borra al pasar a incógnito es lo que se
  /// escriba desde aquí.
  static void newSession() => _server?.send('session');

  /// Dirección con la que abrir [url]. [resume]: no se empieza por el principio.
  static String urlFor(String url, {required bool resume}) {
    final server = _server;
    final extension = _extension(url);
    if (server == null || extension == null) return url;
    _status.remove(url); // lo de otra apertura no cuenta para esta
    final id = _ids[url] ??= _ids.length + 1;
    server.send((id, url, resume));
    final local = '$_base/$id/v.$extension';
    _urls[local] = url;
    return local;
  }

  /// Baja el índice de [url] antes de que se reproduzca; vuelve al acabar. Solo
  /// MP4: un MKV ya abre en una petición. Quién y cuándo puede pedirlo: `IndexAhead`.
  static Future<void> ahead(String url) async {
    if (aheadPaused) return;
    await ready();
    final server = _server;
    if (server == null || !const {'mp4', 'm4v', 'mov'}.contains(_extension(url))) {
      return;
    }
    final done = ReceivePort();
    _aheadRunning++;
    server.send(
        ('ahead', _ids[url] ??= _ids.length + 1, url, 'libmpv', done.sendPort));
    // Se corta sola: cada paso tiene su propio límite.
    await done.first.timeout(const Duration(minutes: 2), onTimeout: () {});
    _aheadRunning--;
    done.close();
  }

  /// Vuelve con la conexión de [ahead] ya cerrada. Si no hay ninguna, no hace nada.
  static Future<void> stopAhead() async {
    final server = _server;
    if (server == null || _aheadRunning == 0) return;
    final done = ReceivePort();
    server.send(('stop', done.sendPort));
    await done.first.timeout(const Duration(milliseconds: 300), onTimeout: () {});
    done.close();
  }

  /// La dirección del proveedor a partir de la que tiene el reproductor.
  static String original(String url) => _urls[url] ?? url;

  /// Contenedores con índice. El resto (TS, HLS, directo) no gana nada.
  static String? _extension(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return null;
    }
    if (!allowLoopback && (uri.host == '127.0.0.1' || uri.host == 'localhost')) {
      return null; // ya es un servidor nuestro (Drive)
    }
    final name = uri.path.toLowerCase();
    for (final e in const ['mp4', 'm4v', 'mov', 'mkv']) {
      if (name.endsWith('.$e')) return e;
    }
    return null;
  }

  @visibleForTesting
  static void refused() => _refusedAt = DateTime.now();

  @visibleForTesting
  static void fail(String url) => _failures.add(QuickOpenFailure(url));

  @visibleForTesting
  static Future<void> stop() async {
    _server?.send(null);
    _server = null;
    _starting = null;
    _refusedAt = _droppedAt = DateTime(0);
    _aheadRunning = 0;
    _private = false;
    _ids.clear();
    _urls.clear();
  }
}
