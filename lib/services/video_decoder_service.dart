import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Datos del equipo (canal nativo) para elegir el decodificador automático.
class VideoDecoderService {
  VideoDecoderService._();

  static const _channel = MethodChannel('info.breisner.rensi.iptv/pip');
  static DeviceVideoFacts? _facts;

  static Future<DeviceVideoFacts?>? _pending;

  /// Null fuera de Android o si el canal no responde a tiempo. Un fallo no se
  /// guarda, y una respuesta tardía sirve para la próxima vez.
  static Future<DeviceVideoFacts?> deviceFacts() async {
    if (_facts != null) return _facts;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return (_pending ??= _read().whenComplete(() => _pending = null))
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  static Future<DeviceVideoFacts?> _read() async {
    try {
      final map =
          await _channel.invokeMapMethod<Object?, Object?>('deviceInfo');
      if (map != null) _facts = DeviceVideoFacts.fromMap(map);
    } catch (e) {
      debugPrint('deviceInfo failed: ${scrubCredentials(e)}');
    }
    return _facts;
  }

  /// Reinicia la app: es lo único que libera un decodificador bloqueado del todo.
  /// Con [link] (`rensi://open…`), al arrancar vuelve a ese título.
  static Future<void> restartApp({String? link}) =>
      _channel.invokeMethod('restartApp', link);

  /// Imágenes de vídeo retenidas por Flutter y, con [free], las devuelve al
  /// decodificador (ver VideoImages.kt). Texto para el registro.
  static Future<String> videoImages({bool free = false}) async {
    try {
      final m = await _channel
          .invokeMapMethod<String, int>('videoImages', free)
          .timeout(const Duration(seconds: 1));
      return 'cola=${m?['queued']} dibujadas=${m?['drawn']}'
          ' soltadas=${m?['freed']}';
    } catch (e) {
      return 'error=${e.runtimeType}';
    }
  }

  @visibleForTesting
  static void resetForTests() {
    _facts = null;
    _pending = null;
  }
}

/// Configuración de media_kit cuyo modo se puede cambiar en caliente.
///
/// media_kit admite UN controlador por Player y relee `configuration.vo` cada
/// vez que Android recrea la Surface (cambio de tamaño, vuelta de segundo
/// plano). Una configuración inmutable devolvería el modo inicial en ese
/// momento, así que `vo`/`hwdec` se derivan de [mode].
class SwitchableVideoConfiguration extends VideoControllerConfiguration {
  SwitchableVideoConfiguration(this.mode);

  VideoDecoderMode mode;
  String? _copyHwdec; // el que resuelve media_kit ('no' en emuladores)

  @override
  String? get vo =>
      mode == VideoDecoderMode.direct ? 'mediacodec_embed' : 'gpu';

  @override
  String? get hwdec => switch (mode) {
        VideoDecoderMode.direct => 'mediacodec',
        VideoDecoderMode.copy => _copyHwdec,
        VideoDecoderMode.software => 'no',
      };

  /// Como [hwdec], pero siempre con valor (para aplicarlo a mpv).
  String get effectiveHwdec => hwdec ?? 'auto-safe';

  // media_kit llama a esto una vez, al crear el controlador, para rellenar los
  // valores por defecto: se guardan aquí y se conserva la MISMA instancia.
  @override
  VideoControllerConfiguration copyWith({
    String? vo,
    String? hwdec,
    double? scale,
    int? width,
    int? height,
    bool? enableHardwareAcceleration,
    bool? androidAttachSurfaceAfterVideoParameters,
  }) {
    if (mode == VideoDecoderMode.copy) _copyHwdec = hwdec ?? _copyHwdec;
    return this;
  }
}
