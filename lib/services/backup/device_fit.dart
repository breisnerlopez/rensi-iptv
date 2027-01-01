import 'package:flutter/foundation.dart';

import '../../playback/video_surface_strategy.dart';
import '../../utils/video_decoder_policy.dart';
import '../video_decoder_service.dart';

/// Ajustes de vídeo elegidos a mano en OTRO aparato que llegan a este (copia
/// de seguridad, sincronización).
///
/// Los ajustes de la aplicación viajan a cualquier aparato, también «cómo se
/// decodifica» y «por dónde sale el vídeo». Pero forzar aquí lo que se veía
/// bien allí puede dejar la pantalla en negro o con la imagen corrupta sin que
/// la app lo note. Así que viaja la PREFERENCIA y el aparato que la recibe la
/// valida con lo que sabe de sí mismo: si no le vale, se queda en
/// «Automático» y se avisa.
///
/// Nada de lo que un aparato mide o aprende (`video_decoder_auto_memory`,
/// `decoder_matrix_v1`…) viaja: aquí se vuelve a calcular.
abstract final class DeviceFit {
  static const decoderKey = 'video_decoder_mode';
  static const surfaceKey = 'video_surface';

  /// Ajustes de la aplicación que hasta la 2.24.2 viajaban en la sección «por
  /// modelo». La copia los sigue escribiendo TAMBIÉN allí: una app antigua que
  /// restaure una copia nueva en el mismo modelo los encuentra donde los busca
  /// (sin esto, su «Reemplazar» los devolvería a fábrica).
  static const formerlyPerModel = {
    'video_decoder_mode',
    'video_surface',
    'interlaced_copy',
    'afr_mode',
    'afr_scope',
    'tv_overscan',
    'audio_passthrough',
    'audio_night_mode',
    'audio_dialogue_boost',
    'live_shift_level',
    'launch_on_boot',
    'cast_receive',
  };

  /// Claves que esta clase revisa.
  static const keys = {decoderKey, surfaceKey};

  /// Lo que se sabe de este aparato. Las pruebas ponen el suyo.
  @visibleForTesting
  static Future<DeviceVideoFacts?> Function() facts =
      VideoDecoderService.deviceFacts;

  /// Cuánto se espera a que el aparato diga qué es.
  static const factsTimeout = Duration(seconds: 4);

  /// ¿Debería este aparato poder decir qué es? Fuera de Android no hay a quién
  /// preguntar (ni vídeo por hardware que proteger).
  @visibleForTesting
  static bool Function() expectsFacts = () =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// De [incoming] (`clave → valor` recién llegado de otro aparato), las claves
  /// cuyo valor no se debe forzar aquí. Pura.
  ///
  /// - Un valor que esta versión no conoce: no se puede garantizar nada.
  /// - «Hardware con copia» y «Software» en una TV que pinta por textura y
  ///   puede tener el decodificador de MediaTek (o de la que no se sabe nada):
  ///   imagen corrupta o negra sin error ([softwareMayBeBlack]).
  /// - «Plano de vídeo» forzado fuera de las TV donde se ha visto funcionar
  ///   ([isMediaTekTv]).
  ///
  /// Sin datos del aparato ([device] null) y sin [strict] solo se rechaza lo
  /// desconocido. Con [strict] —el aparato debería haber contestado y no lo
  /// hizo— no se fuerza nada: todo lo que no sea «Automático» se rechaza.
  static Set<String> unsuitable(
    Map<String, Object?> incoming,
    DeviceVideoFacts? device, {
    bool strict = false,
  }) {
    if (strict && device == null) {
      return {
        for (final key in keys)
          if (incoming[key] != null && incoming[key] != 'auto') key,
      };
    }
    final out = <String>{};
    final decoder = incoming[decoderKey];
    if (decoder != null && decoder != 'auto') {
      if (!videoDecoderPreferences.contains(decoder)) {
        out.add(decoderKey);
      } else if (device != null &&
          const {'hw_copy', 'software'}.contains(decoder) &&
          softwareMayBeBlack(device)) {
        out.add(decoderKey);
      }
    }
    final surface = incoming[surfaceKey];
    if (surface != null && surface != VideoSurfaceMode.auto.name) {
      if (!VideoSurfaceMode.values.any((m) => m.name == surface)) {
        out.add(surfaceKey);
      } else if (device != null &&
          surface == VideoSurfaceMode.plano.name &&
          !isMediaTekTv(device)) {
        out.add(surfaceKey);
      }
    }
    return out;
  }

  /// Deja en «Automático» lo que de [incoming] no vale en este aparato.
  /// Devuelve las claves cambiadas, para avisar.
  ///
  /// [current] es lo que este aparato tiene ahora: un valor que ya estaba
  /// elegido aquí no se discute.
  static Future<List<String>> apply(
    Map<String, Object> incoming, {
    Map<String, Object?> current = const {},
  }) async {
    final fresh = {
      for (final key in keys)
        if (incoming.containsKey(key) && incoming[key] != current[key])
          key: incoming[key],
    };
    if (fresh.isEmpty) return const [];
    DeviceVideoFacts? device;
    try {
      device = await facts().timeout(factsTimeout);
    } catch (_) {/* no contestó: se trata como «no se sabe» */}
    // En Android el aparato siempre puede decir qué es: si no lo ha hecho
    // (falló o tardó), no se fuerza nada a ciegas.
    final bad = unsuitable(fresh, device, strict: expectsFacts()).toList()
      ..sort();
    for (final key in bad) {
      incoming[key] = 'auto';
    }
    return bad;
  }
}
