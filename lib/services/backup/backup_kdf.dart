import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../security/pin_hash.dart' show pbkdf2Sha256;

/// De la contraseña de una copia a su clave: PBKDF2-HMAC-SHA256.
///
/// Las vueltas van en la cabecera del archivo, así que cualquier aparato abre lo
/// que cifró otro. Bloquea el hilo: se llama desde un isolate.
class BackupKdf {
  BackupKdf._(this._native);

  /// La versión nativa si está (Android); si no, la de Dart, que da lo mismo y
  /// tarda más.
  factory BackupKdf({String library = 'librensi_kdf.so'}) {
    try {
      return BackupKdf._(DynamicLibrary.open(library)
          .lookupFunction<_NativeDerive, _Derive>('rensi_pbkdf2_sha256'));
    } on ArgumentError {
      return BackupKdf._(null);
    }
  }

  /// Nunca menos vueltas que las que llevan todas las copias anteriores. A
  /// diferencia del PIN, el archivo se puede atacar sin límite de intentos y lo
  /// único que lo protege es la contraseña: no se baja para ir más rápido.
  static const minIterations = 200000;

  /// Lo que recomienda OWASP para este algoritmo. No más: una copia hecha en un
  /// teléfono rápido también se abre en una TV lenta.
  static const maxIterations = 600000;

  /// Lo que se acepta al leer. La cabecera es un dato de fuera: sin techo, un
  /// archivo preparado dejaría el aparato calculando sin fin.
  static const readableIterations = (min: 1000, max: 1000000);

  static const target = Duration(milliseconds: 800);

  final _Derive? _native;

  bool get isNative => _native != null;

  Uint8List derive(String passphrase, Uint8List salt, int iterations) {
    final password = utf8.encode(passphrase);
    final native = _native;
    if (native == null) return pbkdf2Sha256(password, salt, iterations);
    return using((arena) {
      Pointer<Uint8> copy(Uint8List bytes) {
        final p = arena<Uint8>(max(1, bytes.length));
        p.asTypedList(bytes.length).setAll(0, bytes);
        return p;
      }

      final out = arena<Uint8>(32);
      native(copy(password), password.length, copy(salt), salt.length,
          iterations, out);
      return Uint8List.fromList(out.asTypedList(32));
    });
  }

  /// Las vueltas para una copia nueva hecha en este aparato.
  int cost() {
    const probe = 10000;
    final salt = Uint8List(16);
    derive('', salt, 500); // en frío no cuenta
    final watch = Stopwatch()..start();
    derive('', salt, probe);
    return fit(probe, watch.elapsed);
  }

  /// Las que caben en [target] si [probe] tardaron [elapsed].
  static int fit(int probe, Duration elapsed) =>
      (probe * target.inMicroseconds ~/ max(1, elapsed.inMicroseconds))
          .clamp(minIterations, maxIterations);
}

typedef _NativeDerive = Void Function(
    Pointer<Uint8>, Uint32, Pointer<Uint8>, Uint32, Uint32, Pointer<Uint8>);
typedef _Derive = void Function(
    Pointer<Uint8>, int, Pointer<Uint8>, int, int, Pointer<Uint8>);
