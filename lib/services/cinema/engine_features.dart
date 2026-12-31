import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/ffi/ffi.dart';

/// Qué trae compilado el libmpv de la app. En Android media_kit reparte una
/// versión recortada: sin decodificador de PGS (`pgssub`) y sin el empaquetador
/// `spdif` que necesita el paso directo. Se pregunta a la biblioteca en vez de
/// darlo por hecho: con otra compilación, las dos funciones aparecen solas.
@immutable
class EngineFeatures {
  const EngineFeatures(
      {required this.passthrough, required this.missing, this.equalizer = true});

  /// Puede mandar Dolby y DTS sin decodificar.
  final bool passthrough;

  /// Trae el filtro del refuerzo de diálogos.
  final bool equalizer;

  /// Códecs de subtítulos (nombre de la pista) que no sabe leer.
  final Set<String> missing;

  bool canShowSubtitle(String? codec) =>
      codec == null || !missing.contains(codec.toLowerCase());

  static const _full = EngineFeatures(passthrough: true, missing: {});
  static EngineFeatures? _current;

  static EngineFeatures get current => _current ??= _probe();

  @visibleForTesting
  static set debugOverride(EngineFeatures? value) => _current = value;

  /// Nombre de la pista → decodificador de FFmpeg.
  static const _subtitleDecoders = {
    'hdmv_pgs_subtitle': 'pgssub',
    'dvd_subtitle': 'dvdsub',
    'dvb_subtitle': 'dvbsub',
    'xsub': 'xsub',
    'dvb_teletext': 'libzvbi_teletextdec',
    'arib_caption': 'libaribb24',
  };

  static EngineFeatures _probe() {
    // En el escritorio se usa el libmpv del sistema, completo.
    if (!Platform.isAndroid) return _full;
    try {
      final lib = DynamicLibrary.open('libmpv.so');
      final format = lib.lookupFunction<
          Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>),
          Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>,
              Pointer<Utf8>)>('av_guess_format');
      final decoder = lib.lookupFunction<
          Pointer<Void> Function(Pointer<Utf8>),
          Pointer<Void> Function(
              Pointer<Utf8>)>('avcodec_find_decoder_by_name');
      final filter = lib.lookupFunction<
          Pointer<Void> Function(Pointer<Utf8>),
          Pointer<Void> Function(Pointer<Utf8>)>('avfilter_get_by_name');
      bool has(String name, Pointer<Void> Function(Pointer<Utf8>) find) {
        final text = name.toNativeUtf8();
        final found = find(text) != nullptr;
        calloc.free(text);
        return found;
      }

      return EngineFeatures(
        equalizer: has('equalizer', filter),
        passthrough: has('spdif', (n) => format(n, nullptr, nullptr)),
        missing: {
          for (final MapEntry(key: codec, value: name)
              in _subtitleDecoders.entries)
            if (!has(name, decoder)) codec,
        },
      );
    } catch (e) {
      debugPrint('RENSI_CINE motor sin consultar: ${e.runtimeType}');
      return const EngineFeatures(
          passthrough: false,
          equalizer: false,
          missing: {'hdmv_pgs_subtitle'});
    }
  }
}
