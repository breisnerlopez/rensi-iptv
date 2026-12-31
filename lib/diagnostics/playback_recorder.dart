import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/widgets/video_widget.dart';

/// Datos técnicos de una reproducción. Sin título ni dirección, a propósito.
class PlaybackSummary {
  PlaybackSummary({DateTime? startedAt})
    : startedAt = startedAt ?? DateTime.now();

  factory PlaybackSummary.fromJson(Map<String, dynamic> j) =>
      PlaybackSummary(
          startedAt: DateTime.fromMillisecondsSinceEpoch(
            (j['at'] as num?)?.toInt() ?? 0,
          ),
        )
        ..kind = j['kind'] as String?
        ..seconds = (j['seconds'] as num?)?.toInt() ?? 0
        ..firstFrameMs = (j['firstFrameMs'] as num?)?.toInt()
        ..rebuffers = (j['rebuffers'] as num?)?.toInt() ?? 0
        ..rebufferMs = (j['rebufferMs'] as num?)?.toInt() ?? 0
        ..errors = (j['errors'] as num?)?.toInt() ?? 0
        ..props.addAll(
          (j['props'] as Map<String, dynamic>? ?? const {}).map(
            (k, v) => MapEntry(k, '$v'),
          ),
        );

  final DateTime startedAt;

  /// `vod`, `series` o `liveStream`.
  String? kind;
  int seconds = 0;
  int? firstFrameMs;
  int rebuffers = 0, rebufferMs = 0, errors = 0;

  /// Propiedades de mpv, tal cual (ver [PlaybackRecorder.properties]).
  final Map<String, String> props = {};

  Map<String, dynamic> toJson() => {
    'at': startedAt.millisecondsSinceEpoch,
    'kind': kind,
    'seconds': seconds,
    'firstFrameMs': firstFrameMs,
    'rebuffers': rebuffers,
    'rebufferMs': rebufferMs,
    'errors': errors,
    'props': props,
  };

  num? _n(String key) => num.tryParse(props[key] ?? '');

  String? get resolution {
    final w = _n('video-params/w')?.toInt(), h = _n('video-params/h')?.toInt();
    return w == null || h == null ? null : '$w×$h';
  }

  double? get fps =>
      (_n('estimated-vf-fps') ?? _n('container-fps'))?.toDouble();

  int? get droppedFrames {
    final vo = _n('frame-drop-count'), dec = _n('decoder-frame-drop-count');
    return vo == null && dec == null ? null : ((vo ?? 0) + (dec ?? 0)).toInt();
  }

  double? get bufferSeconds => _n('demuxer-cache-duration')?.toDouble();
}

/// Apunta la última reproducción para la pantalla de Diagnóstico.
///
/// Mira el reproductor desde fuera (busca su vista en el árbol mientras
/// `PlayerState.isPlayerActive`), así que no exige ningún cambio en él. Quien
/// pinte el vídeo con otra vista puede llamar a [attach] directamente.
class PlaybackRecorder {
  PlaybackRecorder({DiagnosticLog? log}) : _log = log ?? DiagnosticLog.instance;

  static final PlaybackRecorder instance = PlaybackRecorder();

  static const properties = [
    'hwdec', 'hwdec-current', 'current-vo', 'current-ao', 'video-codec',
    'video-format', 'video-params/w', 'video-params/h',
    'video-params/pixelformat', 'video-params/gamma', 'container-fps',
    'estimated-vf-fps', 'frame-drop-count', 'decoder-frame-drop-count',
    'video-bitrate', 'avsync', 'demuxer-cache-duration', 'cache-speed',
    'audio-codec-name', 'audio-params/channel-count',
    'audio-out-params/channel-count', 'file-format', //
  ];

  final DiagnosticLog _log;
  final List<StreamSubscription<dynamic>> _subs = [];
  final Stopwatch _opening = Stopwatch(), _stall = Stopwatch();
  File? _file;
  Timer? _timer;
  Player? _player;
  PlaybackSummary? _current;
  PlaybackSummary? _sampling;
  PlaybackSummary? _last;
  int _ticks = 0;

  /// La reproducción en curso o, si no hay, la última.
  PlaybackSummary? get last => _current ?? _last;

  void start(File file) {
    _file = file;
    try {
      _last = PlaybackSummary.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      );
    } catch (_) {
      // Aún no se ha reproducido nada en este aparato.
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    detach();
  }

  void _tick() {
    if (!app.PlayerState.isPlayerActive) {
      if (_player != null) detach();
      return;
    }
    if (_player == null) {
      final found = _findPlayer();
      if (found != null) {
        attach(found, kind: app.PlayerState.currentContent?.contentType.name);
      }
      return;
    }
    if (_player!.state.playing && !_player!.state.buffering) {
      _current?.seconds++;
    }
    if (++_ticks % 5 == 0) unawaited(_sample());
  }

  static Player? _findPlayer() {
    Player? found;
    void visit(Element e) {
      if (found != null) return;
      found = switch (e.widget) {
        VideoWidget(:final controller) => controller.player,
        Video(:final controller) => controller.player,
        PlaneVideoView(:final controller) => controller.player,
        _ => null,
      };
      if (found == null) e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }

  void attach(Player player, {String? kind}) {
    detach();
    _player = player;
    _begin(kind);
    _subs
      ..add(
        player.stream.error.listen((e) {
          _current?.errors++;
          _log.error('player', e);
        }),
      )
      ..add(
        player.stream.position.listen((p) {
          final now = _current;
          if (now == null || now.firstFrameMs != null || p <= Duration.zero) {
            return;
          }
          now.firstFrameMs = _opening.elapsedMilliseconds;
          unawaited(_sample());
        }),
      )
      ..add(
        player.stream.buffering.listen((buffering) {
          final now = _current;
          if (now?.firstFrameMs == null) return;
          if (buffering) {
            now!.rebuffers++;
            _stall
              ..reset()
              ..start();
          } else if (_stall.isRunning) {
            _stall.stop();
            now!.rebufferMs += _stall.elapsedMilliseconds;
          }
        }),
      )
      // Otro capítulo u otro canal sin cerrar el reproductor: empieza otra.
      ..add(
        player.stream.playlist.skip(1).listen((_) {
          if (_current?.firstFrameMs == null) return;
          _finish();
          _begin(app.PlayerState.currentContent?.contentType.name);
        }),
      );
  }

  void _begin(String? kind) {
    _current = PlaybackSummary()..kind = kind;
    _ticks = 0;
    _opening
      ..reset()
      ..start();
  }

  /// Nunca `NativePlayer.getProperty`: espera a mpv en el hilo de la interfaz,
  /// y con el decodificador atascado congela la app entera (ANR).
  Future<void> _sample() async {
    final player = _player, summary = _current;
    // Si mpv no contesta, no se le amontonan más preguntas.
    if (player == null || summary == null || _sampling == summary) return;
    _sampling = summary;
    if (lastVideoOutput case final out?) {
      summary.props['rensi-output'] = '${out.plane ? 'plano' : 'textura'}'
          ' (${out.mode.name}${out.reason.isEmpty ? '' : ', ${out.reason}'})';
    }
    try {
      for (final name in properties) {
        if (_player != player || _current != summary) return;
        final v = await MpvProperties.read(player, name);
        if (v.isNotEmpty && _current == summary) summary.props[name] = v;
      }
    } catch (_) {
      // Cerrado entre medias: el resumen sale con lo que haya.
    } finally {
      if (_sampling == summary) _sampling = null;
    }
  }

  void detach() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    if (_player != null) _finish();
    _player = null;
  }

  void _finish() {
    final done = _current;
    _current = null;
    if (done == null) return;
    _last = done;
    _log.info(
      'player',
      'fin ${done.kind ?? '-'} ${done.seconds}s ${done.resolution ?? '-'} '
          'hwdec=${done.props['hwdec-current'] ?? '-'} '
          'vo=${done.props['current-vo'] ?? '-'} '
          'inicio=${done.firstFrameMs ?? '-'}ms '
          'perdidos=${done.droppedFrames ?? '-'} '
          'pausas=${done.rebuffers}/${done.rebufferMs}ms errores=${done.errors}',
    );
    try {
      _file?.writeAsStringSync(jsonEncode(done.toJson()));
    } catch (_) {}
  }
}
