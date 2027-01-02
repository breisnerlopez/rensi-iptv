import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/diagnostics/live_open_trace.dart';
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
  static final _url = RegExp(r'[a-zA-Z][a-zA-Z0-9+.-]*://\S+');

  /// De la más antigua a la más reciente.
  List<String> get lines => List.unmodifiable(_ring);

  /// Solo se apunta con un canal abierto ([LiveMonitor]).
  bool active = false;

  /// El canal abierto ahora. Al zapear, el anterior puede cerrarse después de
  /// crearse el nuevo: su cierre no debe apagar el registro del nuevo.
  Object? owner;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  @visibleForTesting
  void clear() {
    _ring.clear();
    _unsaved.clear();
  }

  /// Sin la dirección que traiga, ni lo que la siga: una con espacios se
  /// escaparía a medias de un recorte «hasta el primer espacio».
  static String _clean(String text) {
    final found = _url.firstMatch(text);
    return found == null ? text : '${text.substring(0, found.start)}<url>';
  }

  void note(String event, [Map<String, Object?> data = const {}]) {
    if (!active) return;
    final t = clock();
    String two(int n) => n.toString().padLeft(2, '0');
    final line = StringBuffer(
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}'
      '.${t.millisecond.toString().padLeft(3, '0')} ${_clean(event)}',
    );
    data.forEach((k, v) => line.write(' $k=${_clean('$v')}'));
    // Por si algún aviso del motor trae una dirección: nunca se apunta.
    final text = '$line'.replaceAll(_url, '<url>').replaceAll('\n', ' ');
    _ring.addLast(text);
    _unsaved.add(text);
    while (_ring.length > limit) {
      _ring.removeFirst();
    }
    // Sin guardar nunca se acumulan más de las que caben en el anillo.
    if (_unsaved.length > limit) _unsaved.removeAt(0);
    onNote?.call();
    unawaited(_emit(text));
  }

  /// Avisa a [LiveMonitor] de que ha pasado algo: mira más seguido un rato.
  void Function()? onNote;

  /// Las líneas `RENSI_DEC` que la app escribe con `debugPrint` (decodificador,
  /// plano, respaldo) entran también aquí, con su hora.
  void mirror(String message) {
    if (active && message.startsWith('RENSI_DEC ')) {
      note('dec ${message.substring(10)}');
    }
  }

  Future<void> _emit(String line) async {
    if (await CinemaDevice.log('RENSI_LIVE', line)) return;
    debugPrint('RENSI_LIVE $line');
  }

  // --- En disco: logcat se pisa en minutos ------------------------------------

  /// Tope de cada uno de los dos archivos (el actual y el anterior).
  static const fileLimit = 100 * 1024;
  final List<String> _unsaved = [];
  Directory? _dir;

  File _file(int n) => File('${_dir!.path}/directo.$n.log');

  /// Dónde se guarda: `directo.0.log` y, al llenarse, `directo.1.log`.
  void attach(Directory dir) => _dir = dir;

  /// Añade al archivo lo apuntado desde la última vez. Se llama al cerrar el
  /// canal y, con él abierto, una vez por minuto si hay algo nuevo.
  void save() {
    if (_dir == null || _unsaved.isEmpty) return;
    try {
      final file = _file(0);
      if (file.existsSync() && file.lengthSync() > fileLimit) {
        final old = _file(1);
        if (old.existsSync()) old.deleteSync();
        file.renameSync(old.path);
      }
      final day = clock().toIso8601String().substring(0, 10);
      _file(0).writeAsStringSync(
        '${_unsaved.map((l) => '$day $l').join('\n')}\n',
        mode: FileMode.append,
      );
      _unsaved.clear();
    } catch (_) {
      // Sin disco sigue en memoria y en logcat.
    }
  }

  /// Para «Enviar diagnóstico»: lo guardado (también de sesiones anteriores) y
  /// lo que aún esté solo en memoria. Como mucho las últimas [max] líneas.
  String export({int max = 1500}) {
    final out = <String>[];
    if (_dir != null) {
      for (final n in const [1, 0]) {
        try {
          if (_file(n).existsSync()) out.addAll(_file(n).readAsLinesSync());
        } catch (_) {}
      }
    }
    out.addAll(_unsaved);
    return out.skip(out.length > max ? out.length - max : 0).join('\n');
  }
}

/// Mira un canal cada 2 s y apunta en [LiveEvents] solo lo que cambia. Lee una
/// docena de propiedades de mpv por muestra, fuera del hilo principal.
class LiveMonitor {
  LiveMonitor(
    this.player, {
    this.every = const Duration(seconds: 2),
    this.fast = true,
  }) {
    _log
      ..owner = this
      ..active = true
      ..note('canal abierto');
    _subs = [
      // mpv avisa así cada vez que el decodificador cambia de formato.
      player.stream.videoParams.listen((p) {
        if ((p.dw ?? 0) <= 0) return;
        LiveOpenTrace.instance.video();
        _log.note('reconfig', {
          'n': ++_reconfigs,
          'video': '${p.dw}x${p.dh}',
          'pix': p.pixelformat,
        });
      }),
      player.stream.playlist.listen(
        (_) => _log.note('apertura', {'n': ++_opens}),
      ),
      player.stream.error.listen((_) => _log.note('error_mpv')),
      // FFmpeg repone la conexión sin que mpv dé el canal por terminado.
      player.stream.log.listen((l) {
        final m = _reconnect.firstMatch(l.text);
        if (m != null) {
          _log.note('reconexion_interna', {
            'n': ++_reconnects,
            'espera_s': m[1],
          });
          return;
        }
        // Lo demás que avisa la red (FFmpeg), sin direcciones y con tope: para
        // saber en una TV qué pasó en un corte aunque el texto sea otro.
        if (!const {'warn', 'error', 'fatal'}.contains(l.level)) return;
        if (!_network.hasMatch('${l.prefix} ${l.text}') || ++_warned > 40)
          return;
        final text = l.text
            .trim()
            .replaceAll(_address, '…')
            .replaceAll(' ', '_');
        _log.note('aviso_red', {
          'de': l.prefix,
          'texto': text.length > 90 ? text.substring(0, 90) : text,
        });
      }),
      // El servidor cerró y no se pudo reponer: el reproductor recarga el canal.
      player.stream.completed.listen((done) {
        if (!done || _ended != null) return;
        _ended = Stopwatch()..start();
        _endedAt = player.state.position;
        _log.note('fin_de_flujo', {'n': ++_ends});
      }),
      player.stream.position.listen((p) {
        LiveOpenTrace.instance.position(p);
        final ended = _ended;
        if (ended == null || p <= Duration.zero || p == _endedAt) return;
        if (player.state.completed) return;
        _ended = null;
        _log.note('recarga', {'ms': ended.elapsedMilliseconds});
      }),
      player.stream.buffering.listen((b) {
        if (b == _buffering) return;
        if (_buffering != null || b) _log.note('cargando', {'si': b});
        _buffering = b;
      }),
    ];
    _log.onNote = _hurry;
    _timer = Timer.periodic(every, (_) {
      unawaited(sample());
      if (++_ticks % 30 == 0) _log.save();
    });
  }

  bool? _buffering;
  int _ticks = 0;
  int _reconnects = 0, _ends = 0;
  Stopwatch? _ended;
  Duration? _endedAt;
  static final _reconnect = RegExp(
    r'Will reconnect at \S+ in (\d+) second',
    caseSensitive: false,
  );
  static final _network = RegExp(
    r'^ffmpeg (http|https|tcp|tls|hls|crypto|mpegts)\b',
    caseSensitive: false,
  );
  static final _address = RegExp(
    r'\S+://\S+|\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b|\b[\w-]+(\.[\w-]+)+(:\d+)?\b',
  );
  int _warned = 0;

  /// Mientras pasa algo se mira cada 100 ms, hasta 3 s después de lo último
  /// apuntado: así cada línea lleva la hora con esa precisión.
  static const _fastEvery = Duration(milliseconds: 100);
  static const _fastFor = 30;
  Timer? _fast;
  int _fastLeft = 0;

  /// Un canal que no para de dar avisos no se mira así más de 15 s seguidos.
  static const _fastMost = 150;
  int _fastRun = 0;
  DateTime? _restUntil;

  void _hurry() {
    if (_disposed || !fast) return;
    final now = _log.clock();
    if (_restUntil != null && now.isBefore(_restUntil!)) return;
    _fastLeft = _fastFor;
    _fast ??= Timer.periodic(_fastEvery, (t) {
      final tired = ++_fastRun >= _fastMost;
      if (--_fastLeft <= 0 || tired || _disposed) {
        t.cancel();
        _fast = null;
        _fastRun = 0;
        if (tired) _restUntil = _log.clock().add(const Duration(seconds: 30));
        return;
      }
      unawaited(sample(quick: true));
    });
  }

  final Player player;
  final Duration every;

  /// Mirar más seguido mientras pasa algo.
  final bool fast;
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

  /// Con [quick], sin preguntar a Android por la pantalla.
  @visibleForTesting
  Future<void> sample({bool quick = false}) async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final names = [..._counters.keys, ..._format, ..._others];
      final values = await Future.wait(
        names.map(
          (n) => MpvProperties.read(
            player,
            n,
          ).timeout(const Duration(seconds: 1), onTimeout: () => ''),
        ),
      );
      if (_disposed) return;
      final p = Map.fromIterables(names, values);
      _drops(p);
      _video(p);
      _buffer(p);
      _sound(p);
      if (!quick) await _display();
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
    final now =
        '${w}x${p['video-params/h']} fps=$fps'
        ' codec=${p['video-format']} dec=${p['hwdec-current']}';
    if (now == _lastFormat) return;
    _log.note(_lastFormat == null ? 'formato' : 'cambio_formato', {
      'video': now,
    });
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
    _fast?.cancel();
    final mine = identical(_log.owner, this);
    if (mine) _log.onNote = null;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    if (mine) LiveOpenTrace.instance.end('cierre');
    _log.note(mine ? 'canal cerrado' : 'canal anterior cerrado');
    if (mine) {
      _log
        ..active = false
        ..owner = null;
    }
    _log.save();
  }
}
