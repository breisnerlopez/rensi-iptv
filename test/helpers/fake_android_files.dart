import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:rensi_iptv/services/shared_files.dart';

/// Un Android simulado en los dos canales que usa [SharedFiles]: el de Rensi
/// (versión y selector) y el de permisos.
///
/// [hide] hace con un archivo lo que Android al borrar los datos de la app: deja
/// de verse hasta que hay permiso, y si no es de audio, lista o subtítulo no
/// vuelve ni con él.
class FakeAndroidFiles {
  FakeAndroidFiles(this.sdk, {this.picker = false, this.answer = granted}) {
    SharedFiles.instance = SharedFiles(android: true);
    _mock(_files, (call) async => {'sdk': sdk, 'picker': picker});
    _mock(_permissions, _permission);
    addTearDown(() {
      SharedFiles.instance = SharedFiles();
      _mock(_files, null);
      _mock(_permissions, null);
      if (_hiding.existsSync()) _hiding.deleteSync(recursive: true);
    });
  }

  static const denied = 0, granted = 1, blocked = 4;
  static const _files = MethodChannel('info.breisner.rensi.iptv/files');
  static const _permissions =
      MethodChannel('flutter.baseflow.com/permissions/methods');

  final int sdk;
  final bool picker;

  /// Lo que se contesta al pedirlo.
  int answer;
  int status = denied;
  int asked = 0, settingsOpened = 0;

  final _hidden = <File, String>{};
  late final _hiding = Directory.systemTemp.createTempSync('rensi_oculto');

  Permission get permission =>
      sdk >= 33 ? Permission.audio : Permission.storage;

  static void _mock(
    MethodChannel channel,
    Future<Object?> Function(MethodCall call)? handler,
  ) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, handler);

  Future<Object?> _permission(MethodCall call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        // Android no distingue «no preguntado» de «ya no pregunto» al mirarlo.
        return call.arguments == permission.value && status == granted
            ? granted
            : denied;
      case 'requestPermissions':
        asked++;
        final wanted = (call.arguments as List).cast<int>();
        if (wanted.contains(permission.value)) set(answer);
        return {
          for (final p in wanted) p: p == permission.value ? status : blocked,
        };
      case 'openAppSettings':
        settingsOpened++;
        return true;
    }
    return null;
  }

  void set(int value) {
    status = value;
    if (value != granted) return;
    for (final e in _hidden.entries) {
      if (RegExp(r'\.(srt|ttml|m3u8?|mp3)$').hasMatch(e.value)) {
        e.key.copySync(e.value);
      }
    }
    _hidden.clear();
  }

  void hide(Directory folder) {
    for (final (i, file)
        in folder.listSync(recursive: true).whereType<File>().indexed) {
      _hidden[file.copySync('${_hiding.path}/$i')] = file.path;
      file.deleteSync();
    }
  }
}
