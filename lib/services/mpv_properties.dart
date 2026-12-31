import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// Propiedades de mpv SIN bloquear la interfaz. Con un reproductor abierto, usar
/// siempre esto en vez de `NativePlayer.getProperty` / `setProperty`.
///
/// Aquellas son llamadas síncronas: paran el hilo principal hasta que responde el
/// núcleo de mpv. Con salida directa (`mediacodec_embed`) el núcleo puede estar
/// esperando a que el decodificador libere un búfer, y quien los libera es la
/// Surface de Flutter, que se atiende… en el hilo principal. Los dos se esperan
/// para siempre: pantalla negra y app congelada.
abstract final class MpvProperties {
  /// Una petición más vieja que esto ya no se ejecuta: media_kit destruye el
  /// reproductor 5 s después de cerrarlo.
  static const Duration _expiry = Duration(seconds: 3);

  static Future<SendPort>? _worker;
  static final _pending = <int, Completer<String>>{};
  static int _next = 0;

  /// Valor de [name], o '' si no está disponible.
  static Future<String> read(Player player, String name) async {
    final platform = player.platform;
    if (platform is! NativePlayer || platform.disposed) return '';
    final handle = await platform.handle;
    final worker = await (_worker ??= Zone.root.run<Future<SendPort>>(_spawn));
    if (platform.disposed) return '';
    final id = _next++;
    final answer = _pending[id] = Completer<String>();
    worker.send((id, handle, name, DateTime.now().millisecondsSinceEpoch));
    return answer.future;
  }

  /// Cambia [name]; termina cuando mpv lo ha aplicado.
  static Future<void> write(Player player, String name, String value) async {
    final platform = player.platform;
    if (platform is! NativePlayer || platform.disposed) return;
    await platform.command(['set', name, value]);
  }

  static Future<SendPort> _spawn() async {
    final ready = Completer<SendPort>();
    final port = ReceivePort();
    port.listen((message) {
      switch (message) {
        case final SendPort worker:
          ready.complete(worker);
        case (final int id, final String value):
          _pending.remove(id)?.complete(value);
      }
    });
    await Isolate.spawn(_serve, (port.sendPort, NativeLibrary.path),
        debugName: 'mpv-propiedades');
    return ready.future;
  }

  static void _serve((SendPort, String) args) {
    final (replies, path) = args;
    final lib = DynamicLibrary.open(path);
    final get = lib.lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>),
        Pointer<Utf8> Function(
            Pointer<Void>, Pointer<Utf8>)>('mpv_get_property_string');
    final free = lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('mpv_free');
    final requests = ReceivePort();
    replies.send(requests.sendPort);
    requests.listen((message) {
      final (int id, int handle, String name, int sentAt) =
          message as (int, int, String, int);
      var value = '';
      final age = DateTime.now().millisecondsSinceEpoch - sentAt;
      if (age < _expiry.inMilliseconds) {
        final key = name.toNativeUtf8();
        final result = get(Pointer.fromAddress(handle), key);
        calloc.free(key);
        if (result != nullptr) {
          value = result.toDartString();
          free(result.cast());
        }
      }
      replies.send((id, value));
    });
  }
}
