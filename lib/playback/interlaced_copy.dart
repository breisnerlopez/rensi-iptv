import 'dart:io';

import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/decoder_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

/// Los canales H.264 entrelazados hacen parpadear el panel de las TV MediaTek
/// cuando el decodificador entrega directo al plano (`mediacodec_embed`): el
/// procesado de imagen del televisor se reinicia cada poco y apaga la pantalla
/// un tercio de segundo. Si pinta mpv (`vo=gpu` con `hwdec=mediacodec`,
/// [PlaneEngine.hardware]) no pasa. Medido en `docs/PLANO-VIDEO.md`, regla 20.
///
/// Aquí, la decisión: solo en directo, solo con el decodificador en
/// «Automático» (quien eligió un modo a mano manda) y con el ajuste encendido.
/// Lo que dice el flujo lo mira el relevo (`TsFieldProbe`).
abstract final class InterlacedCopy {
  /// ¿Puede aplicarse? [decoder] es `video_decoder_mode`.
  static bool allowed(
          {required bool enabled,
          required String decoder,
          required bool isLive}) =>
      enabled && isLive && decoder == 'auto';

  /// Lo mismo, leyendo el ajuste.
  static Future<bool> allowedNow(
          {required String decoder, required bool isLive}) async =>
      allowed(enabled: true, decoder: decoder, isLive: isLive) &&
      await interlacedCopyEnabled.read();

  /// ¿Toca abrir [channel] por copia desde el principio? Solo si ya se vio
  /// entrelazado.
  static Future<bool> remembered(String channel,
          {required String decoder, required bool isLive}) async =>
      await allowedNow(decoder: decoder, isLive: isLive) &&
      (await InterlacedChannels.load()).has(channel);
}

/// Qué hacer con la salida al saber cómo es el vídeo del canal abierto.
enum InterlacedMove {
  none,

  /// Entrelazado y va directo al plano: pasa a pintar mpv.
  toCopy,

  /// Se abrió por copia porque se recordaba entrelazado y ya no lo es.
  toDirect,
}

/// [onDirect]: el plano va con el decodificador directo. [onCopy]: va por copia
/// porque lo decidió esto (no el usuario). [first]: es lo primero que se sabe
/// de esta apertura. [moved]: ya se cambió una vez con este canal abierto.
///
/// Un solo cambio por canal abierto, y nunca de vuelta a mitad: un canal que
/// alterna (anuncios progresivos) no debe ir cambiando de salida.
InterlacedMove interlacedMove({
  required bool allowed,
  required bool interlaced,
  required bool onDirect,
  required bool onCopy,
  required bool first,
  required bool moved,
}) {
  if (moved) return InterlacedMove.none;
  if (interlaced) {
    return allowed && onDirect ? InterlacedMove.toCopy : InterlacedMove.none;
  }
  return onCopy && first ? InterlacedMove.toDirect : InterlacedMove.none;
}

/// Canales que se vieron entrelazados, para abrirlos ya por copia la próxima
/// vez. Por id de canal, del más antiguo al más reciente, con tope.
class InterlacedChannels {
  InterlacedChannels([List<String>? stored])
      : _ids = [...?stored?.where((e) => e.isNotEmpty)] {
    _trim();
  }

  static const limit = 300;

  final List<String> _ids;

  List<String> get entries => List.unmodifiable(_ids);

  bool has(String channel) => _ids.contains(channel);

  /// True si cambia algo que guardar.
  bool remember(String channel) {
    if (channel.isEmpty) return false;
    if (_ids.isNotEmpty && _ids.last == channel) return false;
    _ids
      ..remove(channel)
      ..add(channel);
    _trim();
    return true;
  }

  bool forget(String channel) => _ids.remove(channel);

  void _trim() {
    if (_ids.length > limit) _ids.removeRange(0, _ids.length - limit);
  }

  static Future<InterlacedChannels> load() async =>
      InterlacedChannels(await interlacedChannels.read());

  /// Apunta lo visto de [channel] y lo guarda si cambia.
  static Future<void> note(String channel, {required bool interlaced}) async {
    final memory = await load();
    if (interlaced ? memory.remember(channel) : memory.forget(channel)) {
      await interlacedChannels.write(memory.entries);
    }
  }
}

/// Por copia el filtro de desentrelazado de mpv no actúa (no lee los búferes de
/// MediaCodec): si el decodificador entrega los dos campos tejidos en un
/// cuadro, el movimiento sale con peine. Estos sombreadores lo quitan al
/// pintar, sin coste apreciable (tres lecturas de textura por píxel). Solo en
/// la app de pruebas (`qa_entrelazado_filtro`), hasta medir en la TV cuál hace
/// falta, si hace falta alguno.
abstract final class InterlacedShader {
  /// Cada línea, con media de sus dos vecinas (que son del otro campo).
  static const mezcla = '''
//!HOOK MAIN
//!BIND HOOKED
//!DESC rensi: mezcla de campos
vec4 hook() {
    return 0.25 * HOOKED_texOff(vec2(0.0, -1.0)) + 0.5 * HOOKED_tex(HOOKED_pos)
        + 0.25 * HOOKED_texOff(vec2(0.0, 1.0));
}
''';

  /// Solo el campo de arriba; las líneas del otro, interpoladas.
  static const campo = '''
//!HOOK MAIN
//!BIND HOOKED
//!DESC rensi: un solo campo
vec4 hook() {
    float y = floor(HOOKED_pos.y * HOOKED_size.y);
    if (mod(y, 2.0) < 0.5) return HOOKED_tex(HOOKED_pos);
    return 0.5 * (HOOKED_texOff(vec2(0.0, -1.0)) + HOOKED_texOff(vec2(0.0, 1.0)));
}
''';

  static String? source(String name) => switch (name) {
        'mezcla' => mezcla,
        'campo' => campo,
        _ => null,
      };

  /// Valor de `glsl-shaders` para un canal que va por copia ([active]) o no:
  /// la ruta del sombreador pedido, o vacío. `null` fuera de la app de pruebas
  /// (no se toca la propiedad).
  static Future<String?> property({required bool active}) async {
    if (!kRensiQa) return null;
    if (!active) return '';
    try {
      final name = await qaEntrelazadoFiltro.read();
      final text = source(name);
      if (text == null) return '';
      final file = File('${Directory.systemTemp.path}/rensi_$name.glsl');
      await file.writeAsString(text);
      return file.path;
    } catch (_) {
      return '';
    }
  }
}
