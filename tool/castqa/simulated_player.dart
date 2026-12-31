// Reproductor simulado para probar el receptor de casting sin vídeo ni TV:
// cada elemento «dura» [durationMs] y el tiempo corre [speed] veces más rápido.
// Se comporta como el reproductor real: encadena solo su propia cola, avisa del
// cambio de elemento y solo dice «completado» en el último.
import 'dart:async';

import 'package:rensi_iptv/services/cast/cast_playback_port.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';

class SimulatedPlayer implements CastPlaybackPort {
  SimulatedPlayer({
    this.durationMs = 60000,
    this.speed = 1,
    this.canEditQueue = true,
    this.autoRun = true,
    this.jumpDelay = Duration.zero,
  });

  /// Lo que tarda en cumplir y anunciar un salto. Como media_kit, dos saltos
  /// seguidos anuncian también el elemento de paso.
  Duration jumpDelay;

  /// Ids que fallan al abrirse.
  final Set<String> broken = {};

  final int durationMs;
  final double speed;

  /// false = como el PlayerWidget de hoy, que no edita su cola en caliente.
  final bool canEditQueue;

  /// false = el tiempo solo avanza con [advance] (tests deterministas).
  final bool autoRun;

  /// false = como el PlayerWidget sin CastPlayerBridge.
  bool knowsBuffering = false;

  @override
  bool get reportsBuffering => knowsBuffering;

  /// media_kit no repite un aviso con el mismo valor: al encadenar no vuelve a
  /// decir que reproduce.
  bool? _toldPlaying;
  void _tellPlaying(bool value) {
    if (_toldPlaying == value) return;
    _toldPlaying = value;
    _emit(CastPortPlaying(value));
  }

  final _events = StreamController<CastPortEvent>.broadcast();
  Timer? _timer;

  CastLoadRequest? load;
  List<CastQueueItem> queue = const [];
  int index = 0;
  int pos = 0;
  bool playing = false;
  bool isOpen = false;
  double volume = 100;
  double rate = 1;
  int subDelay = 0;
  int audioDelay = 0;
  String? externalSubtitle;
  final List<String> log = [];
  final List<String> openedUrls = [];

  String audioId = '1';
  String subtitleId = '';

  CastQueueItem? get current => isOpen ? queue[index] : null;
  int get _dur => current!.durationMs > 0 ? current!.durationMs : durationMs;

  @override
  Set<String> get caps => {
        CastCap.queue,
        CastCap.queueEdit,
        CastCap.tracks,
        CastCap.rate,
        CastCap.subExt,
        CastCap.subDelay,
        CastCap.audioDelay,
      };

  @override
  Stream<CastPortEvent> get events => _events.stream;

  @override
  List<CastTrackInfo> get audioTracks => [
        CastTrackInfo(
            id: '1',
            label: 'Español',
            lang: 'spa',
            codec: 'aac',
            channels: 2,
            isDefault: true,
            selected: audioId == '1'),
        CastTrackInfo(
            id: '2',
            label: 'English',
            lang: 'eng',
            codec: 'eac3',
            channels: 6,
            selected: audioId == '2'),
      ];

  @override
  List<CastTrackInfo> get subtitleTracks => [
        CastTrackInfo(
            id: '3',
            label: 'Español',
            lang: 'spa',
            codec: 'subrip',
            selected: subtitleId == '3'),
        CastTrackInfo(
            id: '4',
            label: 'English (SDH)',
            lang: 'eng',
            codec: 'subrip',
            forced: true,
            selected: subtitleId == '4'),
        if (externalSubtitle != null)
          CastTrackInfo(
              id: 'ext', label: 'Externo', selected: subtitleId == 'ext'),
      ];

  void _emit(CastPortEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  @override
  Future<void> open(CastLoadRequest load, List<CastQueueItem> queue, int index,
      {int? startMs}) async {
    log.add('open ${queue[index].id}@${startMs ?? 'auto'}');
    this.load = load;
    this.queue = [...queue];
    this.index = index;
    isOpen = true;
    _toldPlaying = null; // un reproductor nuevo
    _begin(startMs ?? 0);
  }

  void _begin(int startMs) {
    pos = startMs;
    openedUrls.add(load!.urlFor(queue[index]));
    if (broken.contains(queue[index].id)) {
      playing = false;
      scheduleMicrotask(() {
        if (!isOpen) return;
        _emit(CastPortItemChanged(current!.id));
        fail('HTTP error 404 Not Found');
      });
      return;
    }
    playing = true;
    if (autoRun) {
      _timer ??=
          Timer.periodic(const Duration(milliseconds: 40), (_) => advance(40));
    }
    // Asíncrono, como el motor real: el aviso llega después de la orden.
    scheduleMicrotask(() {
      if (!isOpen) return;
      _emit(CastPortItemChanged(current!.id));
      _emit(const CastPortBuffering(false));
      _tellPlaying(playing);
      _emit(const CastPortTracksChanged());
    });
  }

  /// Avanza [ms] de reloj.
  void advance(int ms) {
    if (!isOpen || !playing) return;
    pos += (ms * speed * rate).round();
    if (pos < _dur) {
      _emit(CastPortPosition(pos, _dur, bufferedMs: pos + 20000));
      return;
    }
    pos = _dur;
    _emit(CastPortPosition(pos, _dur));
    if (index + 1 < queue.length) {
      index++;
      _begin(0);
    } else {
      playing = false;
      _tellPlaying(false);
      _emit(const CastPortCompleted());
    }
  }

  @override
  void jump(int index) {
    log.add('jump ${queue[index].id}');
    void go() {
      if (!isOpen) return;
      this.index = index;
      _begin(0);
    }

    jumpDelay == Duration.zero ? go() : Timer(jumpDelay, go);
  }

  @override
  bool replaceQueue(CastLoadRequest load, List<CastQueueItem> queue, int index) {
    if (!canEditQueue) return false;
    log.add('queue ${queue.length}');
    this.queue = [...queue];
    this.index = index;
    return true;
  }

  @override
  void togglePlay() {
    playing = !playing;
    log.add(playing ? 'play' : 'pause');
    _tellPlaying(playing);
  }

  @override
  void seek(int ms) {
    log.add('seek $ms');
    pos = ms;
    _emit(CastPortPosition(ms, _dur));
  }

  @override
  void setVolume(double v) {
    volume = v;
    _emit(CastPortVolume(v));
  }

  @override
  void selectAudio(String id) {
    audioId = id;
    _emit(const CastPortTracksChanged());
  }

  @override
  void selectSubtitle(String id) {
    subtitleId = id;
    _emit(const CastPortTracksChanged());
  }

  @override
  void setRate(double x) {
    rate = x;
    _emit(CastPortRate(x));
  }

  @override
  void setSubtitleDelay(int ms) => subDelay = ms;

  @override
  void setAudioDelay(int ms) => audioDelay = ms;

  @override
  void loadSubtitle(String url, String title) {
    externalSubtitle = url;
    subtitleId = 'ext';
    _emit(const CastPortTracksChanged());
  }

  @override
  void close() {
    if (!isOpen) return;
    log.add('close');
    isOpen = false;
    playing = false;
    _timer?.cancel();
    _timer = null;
    _emit(const CastPortClosed());
  }

  /// Falla la reproducción en curso, como haría el motor.
  void fail(String raw) {
    playing = false;
    _emit(CastPortError(CastErrorCode.classify(raw)));
  }

  /// El servidor corta: el motor cree que el archivo acabó aquí.
  void cutOff() {
    playing = false;
    _tellPlaying(false);
    _emit(const CastPortCompleted());
  }

  void dispose() {
    _timer?.cancel();
    _events.close();
  }
}
