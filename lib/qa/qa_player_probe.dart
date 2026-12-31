import 'dart:async';

import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;
import 'package:rensi_iptv/widgets/video_widget.dart';

import 'qa_bridge.dart';
import 'qa_tree.dart';

/// Balizas `PLAYER`. Localiza el reproductor montado buscando su vista de vídeo
/// en el árbol, así que no necesita ningún enganche en el código del reproductor.
class QaPlayerProbe {
  QaPlayerProbe(this._bridge);

  final QaBridge _bridge;
  final _clock = Stopwatch();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _poll;
  Element? _view;
  bool _active = false, _firstFrame = false, _reading = false, _warned = false;
  int _ticks = 0;
  Duration? _startPosition;

  /// Reproductor en pantalla, o null.
  Player? get player => _player;
  Player? _player;

  void start() {
    _poll ??= Timer.periodic(const Duration(milliseconds: 200), (_) => _tick());
  }

  void dispose() {
    _poll?.cancel();
    _poll = null;
    _detach();
  }

  void _tick() {
    final active = app.PlayerState.isPlayerActive;
    if (active != _active) {
      _active = active;
      if (active) {
        _clock
          ..reset()
          ..start();
        _emit('opening');
      } else {
        _detach();
        _emit('closed');
      }
    }
    if (!active) return;
    if (_view == null || !_view!.mounted || _playerOf(_view!) != _player) {
      _detach();
      _attach();
    }
    _ticks++;
    if (!_firstFrame) {
      unawaited(_checkFirstFrame());
    } else if (_ticks % 25 == 0) {
      unawaited(_stats('stats'));
    }
  }

  /// El reproductor de la vista de vídeo, sea textura o plano nativo.
  static Player? _playerOf(Element e) => switch (e.widget) {
        VideoWidget(:final controller) => controller.player,
        Video(:final controller) => controller.player,
        PlaneVideoView(:final controller) => controller.player,
        _ => null,
      };

  void _attach() {
    final view = findInTree(
        (w) => w is VideoWidget || w is Video || w is PlaneVideoView);
    if (view == null) return;
    final player = _playerOf(view)!;
    _view = view;
    _player = player;
    _firstFrame = _warned = false;
    _startPosition = null;
    _subs
      ..add(player.stream.error.listen((e) => _emit('error', {'msg': e})))
      ..add(player.stream.completed.where((done) => done).listen((_) => _emit('completed')))
      ..add(player.stream.buffering.listen((b) {
        if (_firstFrame) _emit(b ? 'buffering' : 'resumed');
      }))
      // Cambio de episodio o reapertura: vuelve a medir el primer fotograma.
      ..add(player.stream.playlist.listen((_) {
        if (!_firstFrame) return;
        _firstFrame = _warned = false;
        _startPosition = null;
        _clock.reset();
        _emit('opening');
      }));
    unawaited(_stats('attached'));
  }

  void _detach() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _view = null;
    _player = null;
    _firstFrame = false;
  }

  Future<String?> _prop(String name) async {
    final platform = _player?.platform;
    if (platform is! NativePlayer) return null;
    try {
      final v = await platform.getProperty(name);
      return v.isEmpty ? null : v;
    } catch (_) {
      return null; // Cerrado entre medias, o sin valor todavía.
    }
  }

  Future<void> _checkFirstFrame() async {
    if (_reading || _player == null) return;
    _reading = true;
    try {
      final player = _player;
      // `vo-configured`: la salida de vídeo ya recibió formato; con un
      // fotograma contado, ya se ha presentado imagen.
      final configured = await _prop('vo-configured');
      final frame = int.tryParse(await _prop('estimated-frame-number') ?? '') ?? 0;
      if (player != _player || _firstFrame) return;
      if (configured != 'yes' || frame < 1) {
        // El audio avanza sin imagen: mpv no pudo abrir la salida de vídeo.
        final position = player!.state.position;
        if (position == Duration.zero) return;
        // Desde la posición inicial: puede haberse abierto a mitad.
        final from = _startPosition ??= position;
        if (!_warned && position - from > const Duration(seconds: 5)) {
          _warned = true;
          await _stats('no_video');
        }
        return;
      }
      _firstFrame = true;
      _ticks = 0;
      await _stats('first_frame');
    } finally {
      _reading = false;
    }
  }

  /// Emite [state] con el decodificador y la salida que mpv usa de verdad.
  Future<void> _stats(String state) async => _emit(state, await snapshot());

  Future<Map<String, Object?>> snapshot() async {
    final player = _player;
    if (player == null) return const {};
    num? number(String? v) => v == null ? null : num.tryParse(v);
    return {
      'vo': await _prop('current-vo') ?? await _prop('vo'),
      'hwdec': await _prop('hwdec'),
      'hwdecCurrent': await _prop('hwdec-current'),
      'codec': await _prop('video-format'),
      'decoder': await _prop('video-codec'),
      'w': number(await _prop('video-params/w')),
      'h': number(await _prop('video-params/h')),
      'pixfmt': await _prop('video-params/pixelformat'),
      'fps': number(await _prop('container-fps')),
      'fpsReal': number(await _prop('estimated-vf-fps')),
      'dropVo': number(await _prop('frame-drop-count')),
      'dropDec': number(await _prop('decoder-frame-drop-count')),
      'avsync': number(await _prop('avsync')),
      'ao': await _prop('current-ao'),
      'audio': await _prop('audio-codec-name'),
      'chIn': number(await _prop('audio-params/channel-count')),
      'chOut': number(await _prop('audio-out-params/channel-count')),
      'posMs': player.state.position.inMilliseconds,
      'durMs': player.state.duration.inMilliseconds,
      'playing': player.state.playing,
      'buffering': player.state.buffering,
    };
  }

  void _emit(String state, [Map<String, Object?> data = const {}]) {
    final item = app.PlayerState.currentContent;
    _bridge.beacon('PLAYER', {
      'state': state,
      'ms': _clock.elapsedMilliseconds,
      if (state == 'opening' || state == 'first_frame') ...{
        'type': item?.contentType.name,
        'id': item?.id,
        'url': item?.url,
      },
      ...data,
    });
  }
}
