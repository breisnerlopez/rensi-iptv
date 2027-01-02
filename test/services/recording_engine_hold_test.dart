// `RecordingService.holdEngine` (Kotlin) mantiene vivo el motor de Flutter al
// salir con ATRÁS enlazándose a `AudioService`, y eso depende de cómo
// audio_service destruye su motor por dentro (`AudioService.onDestroy` →
// `AudioServicePlugin.disposeFlutterEngine`). Leído en la 0.18.18: con otra
// versión hay que volver a leerlo antes de darlo por bueno.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('audio_service sigue en la versión cuyo motor se revisó', () {
    const reviewed = '0.18.18';
    final lock = File('pubspec.lock').readAsStringSync();
    final entry = RegExp(r'^  audio_service:\n(?:    .*\n|      .*\n)+',
            multiLine: true)
        .firstMatch(lock);
    expect(entry, isNotNull, reason: 'audio_service no está en pubspec.lock');
    final version =
        RegExp(r'version: "([^"]+)"').firstMatch(entry!.group(0)!)?.group(1);
    expect(version, reviewed,
        reason: 'audio_service cambió a $version: re-revisar '
            '`RecordingService.holdEngine` (¿sigue destruyendo el motor solo '
            'en AudioService.onDestroy y basta con estar enlazado?), repetir '
            'el guion de docs/dev/grabar-servicio.md y actualizar `reviewed`.');
  });
}
