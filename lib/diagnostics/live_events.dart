import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

/// Lo que le pasa a la imagen y al sonido de un canal en directo, una línea por
/// cambio: `RENSI_LIVE 21:03:05.120 descartes vo=+3 dec=+0 tarde=+1`.
///
/// Sin nombre de canal ni dirección. Las líneas van a logcat (etiqueta
/// `RENSI_LIVE`; si no hay lado nativo, por `debugPrint`) y a un anillo en
/// memoria; las de `debugPrint` entran además en el registro de diagnóstico.
class LiveEvents {
  LiveEvents._();

  static final LiveEvents instance = LiveEvents._();
  static const limit = 500;

  final Queue<String> _ring = ListQueue();

  /// De la más antigua a la más reciente.
  List<String> get lines => List.unmodifiable(_ring);

  /// Solo se apunta con un canal abierto ([LiveMonitor]).
  bool active = false;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  @visibleForTesting
  void clear() => _ring.clear();

  void note(String event, [Map<String, Object?> data = const {}]) {
    if (!active) return;
    final t = clock();
    String two(int n) => n.toString().padLeft(2, '0');
    final line = StringBuffer('${two(t.hour)}:${two(t.minute)}:${two(t.second)}'
        '.${t.millisecond.toString().padLeft(3, '0')} $event');
    data.forEach((k, v) => line.write(' $k=$v'));
    _ring.addLast('$line');
    while (_ring.length > limit) {
      _ring.removeFirst();
    }
    unawaited(_emit('$line'));
  }

  Future<void> _emit(String line) async {
    if (await CinemaDevice.log('RENSI_LIVE', line)) return;
    debugPrint('RENSI_LIVE $line');
  }
}

/// Mira un canal cada 2 s y apunta en [LiveEvents] solo lo que cambia. Lee una
/// docena de propiedades de mpv por muestra, fuera del hilo principal.
class LiveMonitor {
  LiveMonitor(this.player, {this.every = const Duration(seconds: 2)}) {
    _log.active = true;
    _log.note('canal abierto');
    _subs = [
      // mpv avisa así cada vez que el decodificador cambia de formato.
      player.stream.videoParams.listen((p) {
        if ((p.dw ?? 0) <= 0) return;
        _log.note('reconfig',
            {'n': ++_reconfigs, 'video': '${p.dw}x${p.dh}', 'pix': p.pixelformat});
      }),
      player.stream.playlist.listen((_) => _log.note('apertura', {'n': ++_opens})),
      player.stream.error.listen((_) => _log.note('error_mpv')),
    ];
    _timer = Timer.periodic(every, (_) => unawaited(sample()));
  }

  final Player player;
  final Duration every;
  final _log = LiveEvents.instance;
  late final List<StreamSubscription<dynamic>> _subs;
  Timer? _timer;
  bool _busy = false, _disposed = false;
  int _reconfigs = 0, _opens = 0;

  static const _counters = {
    'frame-drop-count': 'vo',
    'decoder-frame-drop-count': 'dec',
    'vo-delayed-frame-count': 'tarde',
  };
  static const _format = [
    'video-params/w',
    'video-params/h',
    'container-fps',
    'video-format',
    'hwdec-current',
  ];
  static const _others = [
    'paused-for-cache',
    'demuxer-cache-duration',
    'current-ao',
    'aid',
    'mute',
  ];

  final Map<String, int> _count = {};
  String? _lastFormat, _ao, _audio, _screen;
  bool? _dry;

  @visibleForTesting
  Future<void> sample() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final names = [..._counters.keys, ..._format, ..._others];
      final values = await Future.wait(names.map((n) => MpvProperties.read(
              player, n)
          .timeout(const Duration(seconds: 1), onTimeout: () => '')));
      if (_disposed) return;
      final p = Map.fromIterables(names, values);
      _drops(p);
      _video(p);
      _buffer(p);
      _sound(p);
      await _display();
    } catch (_) {
      // Sin muestra: la siguiente.
    } finally {
      _busy = false;
    }
  }

  void _drops(Map<String, String> p) {
    final more = <String, Object?>{};
    var any = false;
    _counters.forEach((name, label) {
      final now = int.tryParse(p[name]!);
      if (now == null) return;
      final before = _count[name];
      _count[name] = now;
      // Al reabrir, mpv pone los contadores a cero.
      final d = before == null || now < before ? 0 : now - before;
      more[label] = '+$d';
      any |= d > 0;
    });
    if (any) _log.note('descartes', more);
  }

  void _video(Map<String, String> p) {
    final w = p['video-params/w']!;
    if (w.isEmpty) return;
    final fps = double.tryParse(p['container-fps']!)?.toStringAsFixed(2);
    final now = '${w}x${p['video-params/h']} fps=$fps'
        ' codec=${p['video-format']} dec=${p['hwdec-current']}';
    if (now == _lastFormat) return;
    _log.note(_lastFormat == null ? 'formato' : 'cambio_formato', {'video': now});
    _lastFormat = now;
  }

  void _buffer(Map<String, String> p) {
    final cache = double.tryParse(p['demuxer-cache-duration']!);
    final waiting = p['paused-for-cache'] == 'yes';
    if (cache == null && !waiting) return;
    // Con margen para que un búfer justo no escriba una línea por muestra.
    final dry = waiting || (cache ?? 0) < (_dry == true ? 1.0 : 0.3);
    if (dry == _dry) return;
    if (_dry != null || dry) {
      _log.note(dry ? 'bufer_vacio' : 'bufer_repuesto', {
        'cache': cache?.toStringAsFixed(1),
        'espera': waiting ? 'si' : 'no',
      });
    }
    _dry = dry;
  }

  void _sound(Map<String, String> p) {
    final ao = p['current-ao']!;
    if (ao != _ao && (ao.isNotEmpty || _ao != null)) {
      _log.note('audio_salida', {'ao': ao.isEmpty ? 'ninguna' : ao});
      _ao = ao;
    }
    final audio = 'pista=${p['aid']} mudo=${p['mute']}';
    if (p['aid']!.isNotEmpty && audio != _audio) {
      if (_audio != null) _log.note('audio $audio');
      _audio = audio;
    }
  }

  Future<void> _display() async {
    final m = await CinemaDevice.activeScreenMode();
    if (m == null || _disposed) return;
    if (m != _screen) {
      _log.note(_screen == null ? 'pantalla' : 'cambio_pantalla', {'modo': m});
      _screen = m;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _log.note('canal cerrado');
    _log.active = false;
  }
}
