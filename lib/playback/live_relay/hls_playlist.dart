import 'dart:convert';

/// Una calidad de una lista maestra HLS.
class HlsVariant {
  const HlsVariant(this.uri,
      {this.bandwidth = 0, this.height = 0, this.codecs = '', this.audio = ''});

  final String uri;

  /// Bits por segundo que declara (0: no lo dice).
  final int bandwidth;

  /// Alto de la imagen que declara (0: no lo dice).
  final int height;

  /// Lo que declara en `CODECS`, en minúsculas (vacío: no lo dice).
  final String codecs;

  /// El grupo de audio aparte que usa, si lo usa.
  final String audio;

  bool get hevc =>
      codecs.contains('hvc1') || codecs.contains('hev1') || codecs.contains('dvh');

  /// Lleva un vídeo que no es ni H.264 ni HEVC (AV1, VP9…).
  bool get otherVideo =>
      codecs.contains('av01') || codecs.contains('vp09') || codecs.contains('vp9');
}

/// Un trozo de una lista de medios HLS.
class HlsSegment {
  const HlsSegment(this.seq, this.uri, this.ms, {this.discontinuity = false});

  /// Su número de orden (`EXT-X-MEDIA-SEQUENCE` más su puesto).
  final int seq;
  final String uri;
  final int ms;

  /// Va detrás de un `EXT-X-DISCONTINUITY`: no sigue al anterior.
  final bool discontinuity;
}

/// Hasta dónde llega el aparato: lo que limita qué calidad se elige.
typedef HlsLimits = ({int maxHeight, bool hevc, int maxBandwidth});

/// Una lista HLS leída: maestra ([variants]) o de medios ([segments]).
///
/// [unsupported] dice por qué el relevo no la sirve (y entonces la abre el
/// reproductor, como siempre): `fmp4`, `cifrado`, `rangos`, `vod`,
/// `baja_latencia`, `no_ts`, `ilegible`; y, al elegir calidad ([pick]),
/// `audio_aparte` y `sin_variante`.
class HlsPlaylist {
  const HlsPlaylist._(
      {this.unsupported,
      this.variants = const [],
      this.segments = const [],
      this.targetMs = 0,
      this.separateAudio = const {}});

  final String? unsupported;
  final List<HlsVariant> variants;
  final List<HlsSegment> segments;

  /// `EXT-X-TARGETDURATION`, en milisegundos.
  final int targetMs;

  /// Grupos de audio que van en su propia lista (aparte del vídeo).
  final Set<String> separateAudio;

  bool get isMaster => variants.isNotEmpty;

  /// Lo más que se lee de una lista, y lo más que puede traer.
  static const maxBytes = 2 << 20;
  static const maxSegments = 2000, maxVariants = 64;

  /// `TARGETDURATION` que se admite. Fuera de esto la lista no se sirve: una
  /// que diga 0 haría pedir sin parar, y una que diga una hora dejaría el
  /// canal latiendo sin datos y sin darse por cortado.
  static const minTargetMs = 2000, maxTargetMs = 30000;

  /// ¿Es una lista HLS? Por el tipo o por cómo empieza.
  static bool looksLike(String type, List<int> start) {
    if (type.toLowerCase().contains('mpegurl')) return true;
    final head = utf8
        .decode(start.take(64).toList(), allowMalformed: true)
        .replaceFirst('\ufeff', '')
        .trimLeft();
    return head.startsWith('#EXTM3U');
  }

  static final _attribute = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');

  static Map<String, String> _attributes(String line) {
    final at = line.indexOf(':');
    final out = <String, String>{};
    if (at < 0) return out;
    for (final m in _attribute.allMatches(line.substring(at + 1))) {
      var value = m[2]!;
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      out[m[1]!] = value;
    }
    return out;
  }

  static const _notTs = ['.m4s', '.mp4', '.m4a', '.m4v', '.aac', '.vtt', '.webvtt', '.cmfv', '.cmfa'];

  static HlsPlaylist parse(String text) {
    const bad = HlsPlaylist._(unsupported: 'ilegible');
    final lines = const LineSplitter()
        .convert(text.replaceFirst('\ufeff', ''))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty || !lines.first.startsWith('#EXTM3U')) return bad;
    final variants = <HlsVariant>[];
    final segments = <HlsSegment>[];
    final separate = <String>{};
    String? why;
    var target = 0, seq = 0, ms = 0;
    var discontinuity = false;
    Map<String, String>? stream;
    for (final line in lines.skip(1)) {
      if (!line.startsWith('#')) {
        if (stream != null) {
          final size = stream['RESOLUTION']?.toLowerCase().split('x');
          variants.add(HlsVariant(
            line,
            bandwidth: int.tryParse(stream['BANDWIDTH'] ?? '') ?? 0,
            height: size != null && size.length == 2
                ? int.tryParse(size[1]) ?? 0
                : 0,
            codecs: (stream['CODECS'] ?? '').toLowerCase(),
            audio: stream['AUDIO'] ?? '',
          ));
          stream = null;
        } else {
          final path = line.split('?').first.toLowerCase();
          if (_notTs.any(path.endsWith)) why ??= 'no_ts';
          segments.add(
              HlsSegment(seq++, line, ms, discontinuity: discontinuity));
          ms = 0;
          discontinuity = false;
        }
        continue;
      }
      if (!line.startsWith('#EXT')) continue; // un comentario
      final tag = line.split(':').first;
      switch (tag) {
        case '#EXT-X-STREAM-INF':
          stream = _attributes(line);
        case '#EXT-X-MEDIA':
          final a = _attributes(line);
          if (a['TYPE'] == 'AUDIO' && (a['URI'] ?? '').isNotEmpty) {
            separate.add(a['GROUP-ID'] ?? '');
          }
        case '#EXT-X-TARGETDURATION':
          target = ((double.tryParse(line.substring(tag.length + 1)) ?? 0) *
                  1000)
              .round();
        case '#EXT-X-MEDIA-SEQUENCE':
          // Vale antes del primer trozo; después no se renumera.
          if (segments.isEmpty) {
            seq = int.tryParse(line.substring(tag.length + 1).trim()) ?? 0;
          }
        case '#EXTINF':
          final value = line.substring(tag.length + 1).split(',').first;
          ms = ((double.tryParse(value.trim()) ?? 0) * 1000).round();
        case '#EXT-X-DISCONTINUITY':
          discontinuity = true;
        case '#EXT-X-MAP':
          why ??= 'fmp4';
        case '#EXT-X-KEY' || '#EXT-X-SESSION-KEY':
          final method = _attributes(line)['METHOD'] ?? '';
          if (method != 'NONE') why ??= 'cifrado';
        case '#EXT-X-BYTERANGE':
          why ??= 'rangos';
        case '#EXT-X-ENDLIST':
          why ??= 'vod';
        case '#EXT-X-PLAYLIST-TYPE':
          if (line.toUpperCase().endsWith('VOD')) why ??= 'vod';
        case '#EXT-X-PART' ||
              '#EXT-X-PART-INF' ||
              '#EXT-X-PRELOAD-HINT' ||
              '#EXT-X-SKIP':
          why ??= 'baja_latencia';
      }
    }
    if (variants.length > maxVariants || segments.length > maxSegments) {
      return bad;
    }
    if (variants.isNotEmpty) {
      return HlsPlaylist._(
          unsupported: why, variants: variants, separateAudio: separate);
    }
    if (why == null &&
        (segments.isEmpty || target < minTargetMs || target > maxTargetMs)) {
      return bad;
    }
    return HlsPlaylist._(
        unsupported: why, segments: segments, targetMs: target);
  }

  /// La calidad que toca de una lista maestra: la de más ancho de banda que
  /// el aparato pueda con ella (alto hasta `maxHeight`, HEVC solo si lo
  /// declara, nunca otro vídeo, y dentro del ancho de banda pedido si se
  /// pidió), no la mayor a ciegas. Sin ninguna así, el porqué en `why`.
  ({HlsVariant? variant, String? why}) pick(HlsLimits limits) {
    HlsVariant? best;
    var audioApart = false;
    for (final v in variants) {
      if (v.otherVideo) continue;
      if (v.hevc && !limits.hevc) continue;
      if (v.height > limits.maxHeight) continue;
      if (limits.maxBandwidth > 0 && v.bandwidth > limits.maxBandwidth) continue;
      if (v.audio.isNotEmpty && separateAudio.contains(v.audio)) {
        audioApart = true;
        continue;
      }
      if (best == null || v.bandwidth > best.bandwidth) best = v;
    }
    if (best != null) return (variant: best, why: null);
    return (variant: null, why: audioApart ? 'audio_aparte' : 'sin_variante');
  }
}
