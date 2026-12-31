import 'dart:async';

import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;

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

  /// Fotograma y salida desde los que se espera ver avanzar la imagen.
  (String, int)? _baseFrame;

  /// Hay un reproductor abierto, aunque aún no (o ya no) muestre vídeo.
  bool get busy => _view != null || app.PlayerState.isPlayerActive;

  /// Reproductor en pantalla, o null.
  Player? get player => _player;
  Player? _player;

  void start() {
    _poll ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  void dispose() {
    _poll?.cancel();
    _poll = null;
    _detach();
  }

  void _tick() {
    _ticks++;
    // La marca de la app no basta: si un reproductor sustituye a otro, el que
    // se cierra la baja con el nuevo ya en pantalla. Manda la vista de vídeo.
    if (!(_view?.mounted ?? false) || _playerOf(_view!.widget) != _player) {
      _detach();
      if (app.PlayerState.isPlayerActive ||
          (_ticks % 10 == 0 &&
              (appNavigatorKey.currentState?.canPop() ?? false))) {
        _view = findInTree((w) => _playerOf(w) != null);
      }
    }
    final active = busy;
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
    if (_player == null && _view != null) _attach(_view!);
    if (!_firstFrame) {
      unawaited(_checkFirstFrame());
    } else if (_ticks % 50 == 0) {
      unawaited(_stats('stats'));
    }
  }

  /// Vistas de vídeo conocidas, por nombre: así la sonda sigue compilando y
  /// funcionando aunque cambien de archivo o de tipo de controlador (textura,
  /// plano de hardware).
  static const _views = {'VideoWidget', 'Video', 'PlaneVideoView'};

  static Player? _playerOf(Widget w) {
    if (!_views.contains(w.runtimeType.toString())) return null;
    try {
      final Object? player = (w as dynamic).controller.player;
      return player is Player ? player : null;
    } on NoSuchMethodError {
      return null;
    }
  }

  void _attach(Element view) {
    final player = _playerOf(view.widget)!;
    _player = player;
    _firstFrame = _warned = false;
    _startPosition = null;
    _baseFrame = null;
    _subs
      ..add(player.stream.error.listen((e) => _emit('error', {'msg': e})))
      ..add(player.stream.subtitle.listen((l) => unawaited(_onSubtitle(l))))
      ..add(player.stream.completed.where((done) => done).listen((_) => _emit('completed')))
      ..add(player.stream.buffering.listen((b) {
        if (_firstFrame) _emit(b ? 'buffering' : 'resumed');
      }))
      // Cambio de episodio o reapertura: vuelve a medir el primer fotograma.
      ..add(player.stream.playlist.listen((_) {
        if (!_firstFrame) return;
        _firstFrame = _warned = false;
        _startPosition = null;
        _baseFrame = null;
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
      final v = await platform
          .getProperty(name)
          .timeout(const Duration(seconds: 2));
      return v.isEmpty ? null : v;
    } catch (_) {
      return null; // Cerrado entre medias (puede no contestar nunca), o sin valor todavía.
    }
  }

  /// Hay imagen cuando una salida de vídeo real presenta un fotograma NUEVO.
  /// No basta con «salida configurada y un fotograma contado»: media_kit arranca
  /// con `vo=null`, que también cuenta, y cambia de salida al tener superficie.
  Future<void> _checkFirstFrame() async {
    if (_reading || _player == null) return;
    _reading = true;
    try {
      final player = _player!;
      final vo = await _prop('current-vo') ?? 'null';
      final real = vo != 'null' && await _prop('vo-configured') == 'yes';
      final seeking = await _prop('seeking') == 'yes';
      final frame = int.tryParse(await _prop('estimated-frame-number') ?? '');
      if (player != _player || _firstFrame) return;
      if (!real || seeking || frame == null) {
        _baseFrame = null;
      } else if (_baseFrame case (final baseVo, final base) when baseVo == vo) {
        if (frame > base) {
          _firstFrame = true;
          _ticks = 0;
          return await _stats('first_frame');
        }
        if (frame < base) _baseFrame = (vo, frame);
      } else {
        _baseFrame = (vo, frame);
      }
      // El audio avanza sin imagen: mpv no pudo abrir la salida de vídeo.
      final position = player.state.position;
      if (position == Duration.zero) return;
      // Desde la posición inicial: puede haberse abierto a mitad.
      final from = _startPosition ??= position;
      if (!_warned && position - from > const Duration(seconds: 5)) {
        _warned = true;
        await _stats('no_video');
      }
    } finally {
      _reading = false;
    }
  }

  /// Pausa en el fotograma [n] (los clips llevan el contador impreso).
  Future<void> showFrame(int n) async {
    final player = _player;
    final platform = player?.platform;
    if (player == null || platform is! NativePlayer) return;
    final fps = double.tryParse(await _prop('container-fps') ?? '') ?? 0;
    if (fps <= 0) return;
    await player.pause();
    // mpv muestra el primer fotograma que empieza en el punto pedido o después:
    // se pide medio fotograma antes para que un redondeo no salte al siguiente.
    await platform.command(
        ['seek', (n == 0 ? 0 : (n - 0.5) / fps).toStringAsFixed(6), 'absolute+exact']);
    for (var i = 0; i < 50 && await _prop('seeking') != 'no'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _stats('frame');
  }

  /// Formato del audio al entrar y al salir de mpv: dice si hubo mezcla a menos
  /// canales o envío directo. No mide volumen por canal: el libmpv de la app no
  /// trae ningún filtro que lo haga (`astats`, `ebur128`…).
  Future<void> audio() async {
    const names = {
      'codec': 'audio-codec-name',
      'ao': 'current-ao',
      'filters': 'af',
      'inChannels': 'audio-params/channels',
      'inCount': 'audio-params/channel-count',
      'inRate': 'audio-params/samplerate',
      'inFormat': 'audio-params/format',
      'outChannels': 'audio-out-params/channels',
      'outCount': 'audio-out-params/channel-count',
      'outRate': 'audio-out-params/samplerate',
      'outFormat': 'audio-out-params/format',
      'volume': 'volume',
      'avsync': 'avsync',
    };
    _bridge.beacon('AUDIO', {
      for (final MapEntry(:key, :value) in names.entries)
        key: await _prop(value),
    });
  }

  Future<void> _onSubtitle(List<String> lines) async {
    final text = lines.where((l) => l.trim().isNotEmpty).join(' / ');
    if (text.isEmpty) return;
    final start = double.tryParse(await _prop('sub-start') ?? '');
    final shown = double.tryParse(await _prop('time-pos') ?? '');
    _bridge.beacon('SUB', {
      'startMs': start == null ? null : (start * 1000).round(),
      'shownMs': shown == null ? null : (shown * 1000).round(),
      'diffMs': start == null || shown == null
          ? null
          : ((shown - start) * 1000).round(),
      'text': text.length > 40 ? text.substring(0, 40) : text,
    });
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
      'frame': number(await _prop('estimated-frame-number')),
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
