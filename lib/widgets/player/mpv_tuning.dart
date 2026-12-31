import 'package:media_kit/media_kit.dart';

/// Ajuste de libmpv para IPTV en cajas de TV modestas: función pura de «directo
/// o no» a propiedades. `hwdec` NO se fija aquí: lo pisa el controlador de vídeo
/// de Android, que se crea después.
class MpvTuning {
  const MpvTuning._(this.isLive);

  factory MpvTuning.forContent({required bool isLive}) => MpvTuning._(isLive);

  final bool isLive;

  /// En orden de aplicación. Si una falla, las siguientes no se intentan (los
  /// valores por defecto valen).
  Map<String, String> get properties => {
        'cache': 'yes',
        // media_kit cachea en DISCO por defecto: en eMMC lenta son microcortes.
        'cache-on-disk': 'no',
        // Vivo con más techo (señal débil); en VOD lo que manda es readahead.
        'demuxer-max-bytes': isLive ? '128MiB' : '64MiB',
        'demuxer-max-back-bytes': isLive ? '32MiB' : '16MiB',
        // Invariante: el objetivo del pre-búfer debe ser MENOR que esto.
        'demuxer-readahead-secs': isLive ? '15' : '10',
        // No congelar por hipos breves de red.
        'cache-pause': 'no',
        // Reconexión HTTP automática de ffmpeg.
        'demuxer-lavf-o':
            'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
                'reconnect_delay_max=5',
        // Solo afecta a fotogramas marcados como entrelazados. Va la última.
        'deinterlace': 'yes',
      };

  Future<void> applyTo(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      for (final e in properties.entries) {
        await platform.setProperty(e.key, e.value);
      }
    } catch (_) {
      // Best-effort: los valores por defecto sirven si algo no se admite.
    }
  }
}
