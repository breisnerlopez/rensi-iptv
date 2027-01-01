import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Por dónde sale el sonido ahora mismo y qué admite.
@immutable
class AudioOutput {
  const AudioOutput({
    this.kind = 'altavoz',
    this.name = '',
    this.codecs = const {},
    this.iec61937 = false,
    this.maxChannels = 2,
  });

  factory AudioOutput.fromMap(Map<dynamic, dynamic> m) => AudioOutput(
        kind: m['tipo'] as String? ?? 'altavoz',
        name: m['nombre'] as String? ?? '',
        codecs: {...?(m['codecs'] as List?)?.whereType<String>()},
        iec61937: m['iec61937'] == true,
        maxChannels: (m['canales'] as num?)?.toInt() ?? 2,
      );

  /// `altavoz`, `arc`, `hdmi`, `optico`, `usb`, `auriculares`, `bluetooth`.
  final String kind;
  final String name;

  /// Formatos comprimidos que acepta sin decodificar: `ac3`, `eac3`, `dts`.
  final Set<String> codecs;

  /// Admite la envoltura con la que mpv manda esos formatos.
  final bool iec61937;
  final int maxChannels;

  /// Los altavoces de la TV y los auriculares son estéreo aunque Android anuncie
  /// más canales: los mezcla él.
  bool get isMultichannel =>
      const {'arc', 'hdmi', 'usb'}.contains(kind) && maxChannels >= 6;

  /// Identidad para recordar el retraso y los fallos de cada equipo.
  String get id =>
      name.isEmpty ? kind : '$kind.${name.toLowerCase().replaceAll(RegExp(r'\s+'), '_')}';
}

@immutable
class ScreenMode {
  const ScreenMode({
    required this.id,
    required this.width,
    required this.height,
    required this.hz,
    this.seamless = const [],
  });

  final int id;
  final int width;
  final int height;
  final double hz;

  /// Frecuencias a las que se pasa desde este modo sin que la imagen parpadee.
  final List<double> seamless;
}

@immutable
class ScreenModes {
  const ScreenModes({this.active = 0, this.modes = const []});

  factory ScreenModes.fromMap(Map<dynamic, dynamic> m) => ScreenModes(
        active: (m['activo'] as num?)?.toInt() ?? 0,
        modes: [
          for (final x in (m['modos'] as List?) ?? const [])
            if (x is Map)
              ScreenMode(
                id: (x['id'] as num).toInt(),
                width: (x['ancho'] as num).toInt(),
                height: (x['alto'] as num).toInt(),
                hz: (x['hz'] as num).toDouble(),
                seamless: [
                  for (final s in (x['suaves'] as List?) ?? const [])
                    (s as num).toDouble(),
                ],
              ),
        ],
      );

  final int active;
  final List<ScreenMode> modes;

  ScreenMode? get current => modes.where((m) => m.id == active).firstOrNull;

  /// La pantalla puede ir a otra frecuencia con la resolución que tiene. Muchas
  /// TV solo ofrecen un modo, y entonces no hay nada que igualar.
  bool get canChangeRate {
    final now = current;
    return now != null &&
        modes.any((m) =>
            m.width == now.width &&
            m.height == now.height &&
            (m.hz - now.hz).abs() > 0.01);
  }
}

/// Lo que sabe Android del sonido y la pantalla. Fuera de Android, o si falla,
/// valen los valores por defecto: estéreo y sin otras frecuencias.
abstract final class CinemaDevice {
  static const channel = MethodChannel('info.breisner.rensi.iptv/cine');

  static final ValueNotifier<AudioOutput> output =
      ValueNotifier(const AudioOutput());
  static final ValueNotifier<ScreenModes> screen =
      ValueNotifier(const ScreenModes());

  /// El lado nativo solo existe en Android.
  @visibleForTesting
  static bool? debugNative;
  static bool get _native => debugNative ?? (!kIsWeb && Platform.isAndroid);

  static Future<void> load() async {
    if (!_native) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'salida_cambia' && call.arguments is Map) {
        output.value = AudioOutput.fromMap(call.arguments as Map);
      }
    });
    final out = await _ask<Map<dynamic, dynamic>>('salida');
    if (out != null) output.value = AudioOutput.fromMap(out);
    final modes = await _ask<Map<dynamic, dynamic>>('modos');
    if (modes != null) screen.value = ScreenModes.fromMap(modes);
  }

  static Future<int> audioSession() async => await _ask<int>('sesion') ?? 0;

  /// Falso si este aparato no trae el compresor del sistema.
  static Future<bool> nightEffect(bool on) async =>
      await _ask<bool>('noche', on) ?? false;

  /// 0 = el que quiera el sistema.
  static Future<void> setScreenMode(int id) => _ask<void>('pon_modo', id);

  /// Una línea a logcat con [tag]. Falso si no hay lado nativo que la escriba.
  static Future<bool> log(String tag, String line) async =>
      await _ask<bool>('anota', {'etiqueta': tag, 'linea': line}) ?? false;

  /// «id ancho×alto hz» del modo de pantalla puesto ahora.
  static Future<String?> activeScreenMode() => _ask<String>('modo_activo');

  static Future<T?> _ask<T>(String method, [Object? args]) async {
    if (!_native) return null;
    try {
      return await channel
          .invokeMethod<T>(method, args)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void debugReset() {
    debugNative = null;
    output.value = const AudioOutput();
    screen.value = const ScreenModes();
  }
}
