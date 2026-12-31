import 'dart:async';

import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;

import 'qa_bridge.dart';
import 'qa_mpv_reader.dart';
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
    unawaited(_openReader(player));
  }

  void _detach() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _reader?.close();
    _reader = null;
    _view = null;
    _player = null;
    _firstFrame = false;
  }

  QaMpvReader? _reader;

  Future<void> _openReader(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final handle = await platform.handle;
    if (player != _player || platform.disposed) return;
    final reader = await QaMpvReader.open(handle);
    if (player != _player) return reader?.close();
    _reader = reader;
    await _stats('attached');
  }

  /// Propiedades de mpv. Vacío si no contesta, y entonces lo dice una vez.
  Future<Map<String, String>> _read(List<String> names) async {
    final reader = _reader;
    if (reader == null) return const {};
    final was = reader.stalled;
    final values = await reader.read(names);
    if (values == null && !was && reader == _reader) {
      _emit('stalled', {'posMs': _player?.state.position.inMilliseconds});
    }
    return values ?? const {};
  }

  /// Hay imagen cuando una salida de vídeo real presenta un fotograma NUEVO.
  /// No basta con «salida configurada y un fotograma contado»: media_kit arranca
  /// con `vo=null`, que también cuenta, y cambia de salida al tener superficie.
  Future<void> _checkFirstFrame() async {
    if (_reading || _reader == null) return;
    _reading = true;
    try {
      final player = _player!;
      final p = await _read(const [
        'current-vo',
        'vo-configured',
        'seeking',
        'estimated-frame-number',
        'container-fps',
        'video-params/w',
        'time-pos',
      ]);
      final vo = p['current-vo'] ?? 'null';
      final real = vo != 'null' && p['vo-configured'] == 'yes';
      final seeking = p['seeking'] == 'yes';
      final frame = qaPictureProgress(p);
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
  /// False si el vídeo aún no tiene cadencia conocida.
  Future<bool> showFrame(int n) async {
    final player = _player;
    final platform = player?.platform;
    if (player == null || platform is! NativePlayer) return false;
    final fps = double.tryParse((await _read(const ['container-fps']))['container-fps'] ?? '') ?? 0;
    if (fps <= 0) return false;
    await player.pause();
    // mpv muestra el primer fotograma que empieza en el punto pedido o después:
    // se pide medio fotograma antes para que un redondeo no salte al siguiente.
    await platform.command(
        ['seek', (n == 0 ? 0 : (n - 0.5) / fps).toStringAsFixed(6), 'absolute+exact']);
    for (var i = 0; i < 50 && (await _read(const ['seeking']))['seeking'] != 'no'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _stats('frame');
    return true;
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
    final p = await _read(names.values.toList());
    _bridge.beacon('AUDIO', {
      for (final MapEntry(:key, :value) in names.entries) key: p[value],
    });
  }

  Future<void> _onSubtitle(List<String> lines) async {
    final text = lines.where((l) => l.trim().isNotEmpty).join(' / ');
    if (text.isEmpty) return;
    final p = await _read(const ['sub-start', 'time-pos']);
    final start = double.tryParse(p['sub-start'] ?? '');
    final shown = double.tryParse(p['time-pos'] ?? '');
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
    final p = await _read(const [
      'current-vo',
      'vo',
      'hwdec',
      'hwdec-current',
      'video-format',
      'video-codec',
      'video-params/w',
      'video-params/h',
      'video-params/pixelformat',
      'container-fps',
      'estimated-vf-fps',
      'estimated-frame-number',
      'frame-drop-count',
      'decoder-frame-drop-count',
      'avsync',
      'audio-pts',
      'demuxer-cache-duration',
      'current-ao',
      'audio-codec-name',
      'audio-params/channel-count',
      'audio-out-params/channel-count',
    ]);
    return {
      'vo': p['current-vo'] ?? p['vo'],
      'hwdec': p['hwdec'],
      'hwdecCurrent': p['hwdec-current'],
      'codec': p['video-format'],
      'decoder': p['video-codec'],
      'w': number(p['video-params/w']),
      'h': number(p['video-params/h']),
      'pixfmt': p['video-params/pixelformat'],
      'fps': number(p['container-fps']),
      'fpsReal': number(p['estimated-vf-fps']),
      // Sin cadencia declarada mpv daría siempre 0: mejor nada.
      'frame': declaresFps(p) ? number(p['estimated-frame-number']) : null,
      'dropVo': number(p['frame-drop-count']),
      'dropDec': number(p['decoder-frame-drop-count']),
      'avsync': number(p['avsync']),
      'audioPts': number(p['audio-pts']),
      'cache': number(p['demuxer-cache-duration']),
      'ao': p['current-ao'],
      'audio': p['audio-codec-name'],
      'chIn': number(p['audio-params/channel-count']),
      'chOut': number(p['audio-out-params/channel-count']),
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

/// ¿Dice el archivo a cuántos fotogramas por segundo va?
bool declaresFps(Map<String, String> p) =>
    (double.tryParse(p['container-fps'] ?? '') ?? 0) > 0;

/// Un número que crece mientras la imagen avanza; null si no hay imagen.
///
/// `estimated-frame-number` sale de la cadencia que declara el archivo: sin ella
/// se queda en 0 con la imagen a la vista. Entonces vale la posición (en ms), que
/// con vídeo es la del último fotograma, en cuanto se ha decodificado alguno. No
/// se usa `estimated-vf-fps`: en la TV tampoco lo daba (pedido 066).
int? qaPictureProgress(Map<String, String> p) {
  if (declaresFps(p)) return int.tryParse(p['estimated-frame-number'] ?? '');
  final at = double.tryParse(p['time-pos'] ?? '');
  return (p['video-params/w'] ?? '').isEmpty || at == null
      ? null
      : (at * 1000).round();
}
