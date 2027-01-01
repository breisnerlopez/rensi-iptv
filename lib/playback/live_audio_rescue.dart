import 'dart:async';

/// Lo que se mira del canal en cada latido.
typedef LiveAudioReading = ({
  Duration position,
  double? audioPts,

  /// Segundos que mpv tiene recibidos por delante.
  double cache,
  bool playing,
  bool buffering,

  /// Hay una apertura en marcha, o ha habido otra desde que se armó.
  bool reopening,

  /// El canal tiene sonido que deba avanzar (una pista puesta).
  bool hasAudio,
});

/// Tras tocar el sonido de un canal que ya se veía (callar, volver a oír, la
/// misma pista): si en [limit] la imagen y el sonido no avanzan TENIENDO datos,
/// se reabre el canal, una sola vez.
///
/// No es cosa suya, y lo deja: la pausa del usuario, un canal cargando, otra
/// apertura ya en marcha y un servidor que no manda nada (sin datos por delante:
/// eso lo reabre el vigilante del directo, con sus esperas).
class LiveAudioRescue {
  LiveAudioRescue({
    required this.read,
    required this.reopen,
    this.every = const Duration(seconds: 1),
    this.beats = 5,
  });

  final Future<LiveAudioReading?> Function() read;
  final void Function() reopen;
  final Duration every;
  final int beats;

  Duration get limit => every * beats;

  /// Con menos que esto por delante, lo que falta son datos.
  static const minCache = 1.0;

  Timer? _timer;
  bool _busy = false;
  int _turn = 0;

  bool get armed => _timer != null;

  /// Empieza a mirar; si ya miraba, de nuevo desde cero.
  Future<void> arm() async {
    cancel();
    final turn = _turn;
    var last = await read();
    // Otra elección (u otro cierre) mientras se leía: manda esa.
    if (last == null || turn != _turn) return;
    var left = beats;
    _timer = Timer.periodic(every, (t) async {
      if (_busy) return;
      _busy = true;
      try {
        final now = await read();
        if (!identical(_timer, t)) return;
        if (now == null ||
            !now.playing ||
            now.buffering ||
            now.reopening ||
            now.cache < minCache) {
          return cancel();
        }
        final before = last!;
        final moves = now.position > before.position;
        final sounds = !now.hasAudio ||
            now.audioPts != null &&
                before.audioPts != null &&
                now.audioPts != before.audioPts;
        if (moves && sounds) return cancel();
        last = (
          position: now.position,
          audioPts: now.audioPts ?? before.audioPts,
          cache: now.cache,
          playing: true,
          buffering: false,
          reopening: false,
          hasAudio: now.hasAudio,
        );
        if (--left > 0) return;
        cancel();
        reopen();
      } finally {
        _busy = false;
      }
    });
  }

  void cancel() {
    _turn++;
    _timer?.cancel();
    _timer = null;
  }
}
