import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

/// Lee propiedades de mpv sin arriesgar la interfaz.
///
/// `mpv_get_property_string` es síncrona y espera a que el núcleo de mpv la
/// atienda; si este se atasca con el decodificador, quien llama se queda
/// bloqueado, y en Flutter eso es la app entera (un `timeout` no lo evita).
/// Aquí lee otro isolate, con su propio cliente de mpv para que cerrar el
/// reproductor a mitad de una lectura no deje un puntero colgando.
class QaMpvReader {
  QaMpvReader._(this._isolateIn, this._replies, this._out);

  final SendPort _isolateIn;
  final StreamSubscription<dynamic> _replies;
  final ReceivePort _out;
  Completer<Map<String, String>>? _pending;
  Completer<void> _idle = Completer<void>()..complete();

  /// mpv lleva más de 2 s sin contestar a la última lectura.
  bool stalled = false;

  /// [handle] es el `mpv_handle` del reproductor, que debe seguir vivo.
  static Future<QaMpvReader?> open(int handle) async {
    final out = ReceivePort();
    final first = Completer<Object?>();
    late final QaMpvReader reader;
    final replies = out.listen((message) {
      if (!first.isCompleted) return first.complete(message);
      reader
        ..stalled = false
        .._pending?.complete((message as Map).cast<String, String>())
        .._pending = null;
      if (!reader._idle.isCompleted) reader._idle.complete();
    });
    // El cliente se crea aquí: tras esta línea mpv ya no puede desaparecer.
    final client = _Mpv().clone(handle);
    if (client == 0) {
      out.close();
      return null;
    }
    await Isolate.spawn(_serve, (out.sendPort, client), debugName: 'qa-mpv');
    return reader =
        QaMpvReader._(await first.future as SendPort, replies, out);
  }

  /// Valores de [names] (sin los que no existan), o null si mpv no contesta.
  Future<Map<String, String>?> read(List<String> names) async {
    // De una en una; con mpv atascado no se acumulan peticiones.
    while (!_idle.isCompleted) {
      if (stalled) return null;
      await _idle.future.timeout(const Duration(seconds: 2), onTimeout: () {
        stalled = true;
      });
    }
    _idle = Completer<void>();
    final pending = _pending = Completer<Map<String, String>>();
    _isolateIn.send(names);
    try {
      return await pending.future.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      stalled = true;
      return null;
    }
  }

  void close() {
    _isolateIn.send(null);
    unawaited(_replies.cancel());
    _out.close();
    if (!(_pending?.isCompleted ?? true)) _pending!.complete(const {});
    if (!_idle.isCompleted) _idle.complete();
  }

  static void _serve((SendPort, int) args) {
    final (out, client) = args;
    final mpv = _Mpv();
    final requests = ReceivePort();
    late final Timer watch;
    void quit() {
      watch.cancel();
      requests.close();
      mpv.destroy(client);
    }

    // mpv no termina hasta que todos sus clientes se van.
    watch = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (mpv.shuttingDown(client)) quit();
    });
    requests.listen((message) {
      if (message == null) return quit();
      out.send({
        for (final name in message as List<String>)
          name: ?mpv.property(client, name),
      });
    });
    out.send(requests.sendPort);
  }
}

/// Las pocas funciones de C que hacen falta. Va a mano porque el proyecto no
/// depende de `package:ffi`.
class _Mpv {
  static final _lib = DynamicLibrary.open('libmpv.so');
  static final _libc = DynamicLibrary.open('libc.so');

  final _createClient = _lib.lookupFunction<
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>),
      Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>)>('mpv_create_client');
  final _destroy = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('mpv_destroy');
  final _get = _lib.lookupFunction<
      Pointer<Uint8> Function(Pointer<Void>, Pointer<Uint8>),
      Pointer<Uint8> Function(
          Pointer<Void>, Pointer<Uint8>)>('mpv_get_property_string');
  final _mpvFree = _lib.lookupFunction<Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)>('mpv_free');
  final _wait = _lib.lookupFunction<
      Pointer<Int32> Function(Pointer<Void>, Double),
      Pointer<Int32> Function(Pointer<Void>, double)>('mpv_wait_event');
  final _malloc = _libc.lookupFunction<Pointer<Uint8> Function(Size),
      Pointer<Uint8> Function(int)>('malloc');
  final _free = _libc.lookupFunction<Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)>('free');

  T _withText<T>(String text, T Function(Pointer<Uint8>) body) {
    final bytes = utf8.encode(text);
    final p = _malloc(bytes.length + 1);
    p.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    try {
      return body(p);
    } finally {
      _free(p);
    }
  }

  int clone(int handle) => _withText(
      'qa', (name) => _createClient(Pointer.fromAddress(handle), name).address);

  void destroy(int client) => _destroy(Pointer.fromAddress(client));

  String? property(int client, String name) => _withText(name, (n) {
        final value = _get(Pointer.fromAddress(client), n);
        if (value == nullptr) return null;
        var length = 0;
        while (value[length] != 0) {
          length++;
        }
        final text = utf8.decode(value.asTypedList(length), allowMalformed: true);
        _mpvFree(value);
        return text.isEmpty ? null : text;
      });

  /// Vacía la cola de eventos y dice si mpv está cerrando.
  bool shuttingDown(int client) {
    while (true) {
      final id = _wait(Pointer.fromAddress(client), 0).value;
      if (id == 1) return true; // MPV_EVENT_SHUTDOWN
      if (id == 0) return false; // MPV_EVENT_NONE
    }
  }
}
