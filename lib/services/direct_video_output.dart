import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

final RegExp _mediaTekChip = RegExp(r'^mt\d');

/// ¿Alguno de los identificadores del equipo ([Build.HARDWARE], placa,
/// plataforma, fabricante y modelo del SoC) es de MediaTek?
bool isMediaTekSoc(Iterable<String> ids) => ids.any((raw) {
      final v = raw.trim().toLowerCase();
      // "merak" es la plataforma de los MT9689/MT5896 y no lleva el prefijo "mt".
      return v == 'mediatek' || v == 'merak' || _mediaTekChip.hasMatch(v);
    });

/// Modo con el que abrir. En televisores MediaTek la copia a memoria de "auto"
/// entrega imagen corrupta SIN dar error: su decodificador solo escribe cuadros
/// válidos en una Surface. Lo elegido a mano se respeta siempre.
String resolveVideoDecoder(String saved, {required bool mediaTekTv}) =>
    mediaTekTv && saved == 'auto' ? 'hw_direct' : saved;

/// Salida directa a Surface (`vo=mediacodec_embed`) en televisores MediaTek.
///
/// Sustituye el montaje de la Surface de media_kit, que con este modo podía dejar
/// la app en negro al abrir un segundo título, por dos motivos:
///  - usa llamadas síncronas a mpv (ver [MpvProperties]);
///  - termina con un salto que vacía el decodificador recién creado, y mpv espera
///    sin límite un búfer que ya no llega.
class DirectVideoOutput {
  DirectVideoOutput(this._player);

  static const _platform = MethodChannel('info.breisner.rensi.iptv/pip');
  static const _timeout = Duration(seconds: 5);

  static bool? _mediaTekTv;

  /// Solo pregunta en televisores: el resto no cambia en nada.
  static Future<bool> isMediaTekTv() async {
    if (!ResponsiveHelper.isTelevisionDevice) return false;
    if (_mediaTekTv case final known?) return known;
    try {
      final ids = await _platform
          .invokeListMethod<String>('socIds')
          .timeout(const Duration(seconds: 2));
      return _mediaTekTv = isMediaTekSoc(ids ?? const []);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _closing = Future.value();
  static int _stuck = 0;

  /// Un reproductor anterior no soltó el decodificador: este proceso ya no puede
  /// dar imagen y solo queda reiniciar la app.
  static bool get processStuck => _stuck > 0;

  @visibleForTesting
  static set debugStuck(bool value) => _stuck = value ? 1 : 0;

  /// Espera a que el reproductor anterior suelte el decodificador: hay
  /// televisores que solo tienen uno.
  static Future<void> previousReleased() => _closing;

  static Future<void> restartApp() => _platform.invokeMethod('restartApp');

  final Player _player;
  // AndroidVideoController no se exporta: se usa como dynamic.
  dynamic _android;
  bool _released = false;

  /// Se queda con el montaje de la Surface. False si mpv no llegó a arrancar.
  Future<bool> takeOver(VideoController controller) async {
    try {
      attach(await controller.platform.future.timeout(_timeout));
      return true;
    } catch (e) {
      debugPrint('RENSI_DEC superficie_fallida ${e.runtimeType}');
      return false;
    }
  }

  @visibleForTesting
  void attach(dynamic android) {
    // ignore: avoid_dynamic_calls
    android.wid.removeListener(android.widListener);
    // ignore: avoid_dynamic_calls
    android.wid.addListener(_mount);
    _android = android;
    // ignore: avoid_dynamic_calls
    if (android.wid.value != null) _mount();
  }

  /// Lo mismo que `AndroidVideoController.widListener`, sin bloquear y sin su
  /// salto final: con wid=0 el vo tiene que ser null, y android-surface-size va
  /// antes que vo. Al reactivar la pista, mpv ya retoma en la posición actual.
  void _mount() {
    final dynamic android = _android;
    // ignore: avoid_dynamic_calls
    unawaited(android.lock.synchronized(() async {
      if (_released) return;
      // ignore: avoid_dynamic_calls
      final wid = (android.wid.value as int?)?.toString() ?? '0';
      // ignore: avoid_dynamic_calls
      final rect = android.rect.value as Rect?;
      final size = '${rect?.width.toInt() ?? 1}x${rect?.height.toInt() ?? 1}';
      debugPrint('RENSI_DEC superficie montada=${wid != '0'}');
      await _set('vo', 'null');
      await _set('android-surface-size', size);
      await _set('wid', wid);
      await _set('vo', wid == '0' ? 'null' : 'mediacodec_embed');
      await _set('vid', wid == '0' ? 'no' : 'auto');
    }) as Future<void>);
  }

  /// Se comprueba en cada orden, no solo al empezar: una que llegara después de
  /// [release] volvería a crear el decodificador recién soltado.
  Future<void> _set(String name, String value) async {
    if (_released) return;
    await write(name, value).timeout(_timeout, onTimeout: () {});
  }

  @visibleForTesting
  Future<void> write(String name, String value) =>
      MpvProperties.write(_player, name, value);

  /// Suelta el decodificador y después la Surface, en ese orden, antes de cerrar
  /// el reproductor. Acotado: si mpv no contesta, queda [processStuck].
  Future<void> release() => _releasing ??= _closing = _release(_closing);
  Future<void>? _releasing;

  Future<void> _release(Future<void> previous) async {
    _released = true;
    final clock = Stopwatch()..start();
    var done = false;
    var gaveUp = false;
    final work = () async {
      try {
        await write('vid', 'no');
        await write('hwdec', 'no');
        await write('vo', 'null');
        await write('wid', '0');
      } catch (_) {
        // El reproductor ya estaba cerrado: nada que soltar.
      }
      done = true;
      if (gaveUp) _stuck--; // contestó tarde
    }();
    await work.timeout(const Duration(seconds: 3), onTimeout: () {});
    if (!done) {
      gaveUp = true;
      _stuck++;
    }
    debugPrint('RENSI_DEC cierre liberado=$done'
        ' ms=${clock.elapsedMilliseconds}');
    await previous;
  }
}
