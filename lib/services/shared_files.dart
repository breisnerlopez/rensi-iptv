import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Si Rensi puede ver los archivos que guardaron otras apps (o ella misma antes
/// de reinstalarse, que para Android es otra).
enum FileAccess {
  /// Con permiso, o sin que haga falta.
  granted,

  /// Android lo preguntará.
  askable,

  /// Android ya no pregunta: solo se puede dar en sus ajustes.
  blocked,
}

/// Lo que Android deja hacer con los archivos compartidos.
///
/// Comprobado en Google TV 12 y 16: sin permiso, tras borrar los datos la
/// carpeta de Descargas sale vacía; con él se ven listas y subtítulos (además
/// de audio), pero nunca un `.json`. El permiso es «almacenamiento» hasta
/// Android 12 y «música y audio» desde el 13.
class SharedFiles {
  SharedFiles({bool? android}) : _android = android ?? Platform.isAndroid;

  static SharedFiles instance = SharedFiles();

  static const _channel = MethodChannel('info.breisner.rensi.iptv/files');

  final bool _android;
  ({int sdk, bool picker})? _known;

  Future<({int sdk, bool picker})?> _info() async {
    if (!_android || _known != null) return _known;
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('info');
      return _known =
          (sdk: info!['sdk']! as int, picker: info['picker'] == true);
    } catch (e) {
      debugPrint('SharedFiles: ${e.runtimeType}');
      return null;
    }
  }

  /// Si hay un selector de documentos que funcione. Null si no se sabe.
  Future<bool?> hasSystemPicker() async => (await _info())?.picker;

  /// Si recorriendo carpetas se ve cualquier archivo, no solo los multimedia.
  Future<bool> seesEveryFile() async => switch (await _info()) {
        final info? => info.sdk <= 29,
        null => !_android,
      };

  /// Hasta Android 10 tampoco se puede escribir en Descargas sin permiso.
  Future<bool> writingNeedsAccess() async => ((await _info())?.sdk ?? 99) <= 29;

  Future<Permission> _permission() async =>
      ((await _info())?.sdk ?? 0) >= 33 ? Permission.audio : Permission.storage;

  Future<FileAccess> access() => _read((p) => p.status);

  /// Lo pide. Si Android ya no pregunta, vuelve enseguida con
  /// [FileAccess.blocked].
  Future<FileAccess> request() => _read((p) => p.request());

  Future<FileAccess> _read(
    Future<PermissionStatus> Function(Permission permission) ask,
  ) async {
    if (await _info() == null) return FileAccess.granted;
    try {
      final status = await ask(await _permission());
      if (status.isGranted || status.isLimited) return FileAccess.granted;
      return status.isPermanentlyDenied || status.isRestricted
          ? FileAccess.blocked
          : FileAccess.askable;
    } catch (_) {
      // Otra petición en curso, o un aparato sin pantalla de permisos.
      return FileAccess.askable;
    }
  }

  /// Los ajustes de Rensi en Android.
  Future<bool> openSettings() async {
    try {
      return await openAppSettings();
    } catch (_) {
      return false;
    }
  }
}
