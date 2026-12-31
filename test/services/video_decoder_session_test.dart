import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

const _hisense = DeviceVideoFacts(
    isTelevision: true, hardware: 'mt5896', platform: 'merak', decoders: [
  VideoCodecInfo('c2.mtk.avc.decoder', 'video/avc', hardware: true),
  VideoCodecInfo('c2.mtk.hevc.decoder', 'video/hevc', hardware: true),
]);
/// Una TV donde sí se ve lo que mpv pinta en la textura.
const _tv = DeviceVideoFacts(isTelevision: true, hardware: 'otro', decoders: [
  VideoCodecInfo('c2.otro.avc.decoder', 'video/avc', hardware: true),
  VideoCodecInfo('c2.otro.hevc.decoder', 'video/hevc', hardware: true),
]);
const _amlogic = DeviceVideoFacts(isTelevision: true, hardware: 'amlogic');

/// Reproductor simulado: da imagen solo en los modos de [good].
class _FakePlayer implements DecoderPort {
  _FakePlayer(this.good, this.elapsed);
  Set<VideoDecoderMode> good;
  final Duration Function() elapsed;
  final log = <String>[];
  final _opened = StreamController<OpenedMedia>.broadcast(sync: true);
  final _tracks = StreamController<void>.broadcast(sync: true);
  final _errors = StreamController<String>.broadcast(sync: true);
  VideoDecoderMode mode = VideoDecoderMode.direct;
  Map<String, String> props = {
    'vo-configured': 'yes',
    'video-params/pixelformat': 'yuv420p',
  };
  String nextCodec = 'h264';
  bool emitsError = true;
  bool idle = false;
  bool audioOnly = false;
  OpenedMedia? media;
  String? _emitted;
  Duration _openedAt = Duration.zero;
  Duration _frozen = Duration.zero;
  final starts = <Duration>[];

  /// Un error a mitad de reproducción que deja sin imagen a [broken].
  void breakNow(Set<VideoDecoderMode> broken) {
    good = good.difference(broken);
    _frozen = (media!.start ?? Duration.zero) + elapsed() - _openedAt;
    _errors.add('Could not open codec.');
  }

  void open(OpenedMedia m) {
    media = m;
    videoCodec = '';
    _openedAt = elapsed();
    _frozen = Duration.zero;
    // Como media_kit: reabrir el mismo título no emite nada.
    if (m.uri != _emitted) _opened.add(m);
    _emitted = m.uri;
    Timer(const Duration(seconds: 1), () {
      videoCodec = nextCodec;
      _tracks.add(null);
      if (!good.contains(mode) && emitsError) {
        _errors.add('Could not open codec.');
      }
    });
  }

  @override
  Stream<OpenedMedia> get opened => _opened.stream;
  @override
  Stream<void> get tracksChanged => _tracks.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  String videoCodec = '';
  @override
  Future<String> property(String name) async {
    await _responsive();
    return props[name] ??
        (name == 'hwdec-current'
            ? (mode == VideoDecoderMode.software ? 'no' : 'mediacodec')
            : '');
  }
  @override
  int get number => 1;
  Completer<DecoderRelease>? releasing;
  @override
  Future<DecoderRelease> release() =>
      releasing?.future ?? Future.value(DecoderRelease.clean);
  final freedLate = Completer<void>();
  @override
  Future<void> get freed => freedLate.future;
  @override
  Future<String> heldImages() async => 'cola=0 dibujadas=3 soltadas=0';

  /// mpv no contesta a nada, como cuando espera un búfer que no llega.
  bool get hung => _hang != null;
  set hung(bool value) {
    if (value) {
      _hang ??= Completer<void>();
      _hungAt = elapsed();
    } else {
      _openedAt += elapsed() - _hungAt; // bloqueado no avanza
      _hang?.complete();
      _hang = null;
    }
  }

  Completer<void>? _hang;
  Duration _hungAt = Duration.zero;
  Future<void> _responsive() => _hang?.future ?? Future.value();
  bool unblocks = true;
  @override
  Future<bool> unblock() async {
    log.add('desbloquear');
    if (unblocks) hung = false;
    return unblocks;
  }
  @override
  Duration get lastPosition => _frozen;
  @override
  Future<DecoderSample> sample(Duration at) async {
    await _responsive();
    final open = videoCodec.isNotEmpty;
    final ok = open && good.contains(mode);
    return DecoderSample(
      at: elapsed(),
      position: ok || (audioOnly && open)
          ? (media!.start ?? Duration.zero) + elapsed() - _openedAt
          : _frozen,
      playing: true,
      hasVideoTrack: open,
      width: ok ? 1920 : 0,
      height: ok ? 1080 : 0,
      bufferedSecs: open ? 8 : 0,
      idle: idle,
    );
  }

  @override
  Future<void> applyMode(VideoDecoderMode m) async {
    mode = m;
    log.add('modo ${m.id}');
  }

  @override
  Future<void> reopen(Duration start) async {
    starts.add(start);
    log.add('reabrir');
    // Reabrir trae el mismo título ya colocado en su posición.
    open(OpenedMedia(media!.uri, start));
  }
}

class _Rig {
  _Rig(
    FakeAsync async, {
    Set<VideoDecoderMode> good = const {VideoDecoderMode.direct},
    DeviceVideoFacts facts = _tv,
    String preference = 'auto',
    this.live = false,
    Map<String, String>? memory,
  }) {
    player = _FakePlayer(good, () => async.elapsed);
    session = VideoDecoderSession(
      port: player,
      facts: facts,
      preference: preference,
      memory: DecoderMemory(memory, () => 1000),
      saveMemory: (m) async => saved = {...m.entries},
      titleKey: () => title,
      isLive: () => live,
      isForeground: () => foreground,
      onFallback: () => fallbacks++,
      onExhausted: (e, {required dead}) {
        exhausted = e;
        this.dead = dead;
      },
      log: lines.add,
    );
    player.mode = session.mode;
    session.start();
  }
  late final _FakePlayer player;
  late final VideoDecoderSession session;
  final bool live;
  String title = '1';
  bool foreground = true;
  int fallbacks = 0;
  String? exhausted;
  bool? dead;
  Map<String, String>? saved;
  final lines = <String>[];

  void open(String id, {Duration? start}) {
    title = id;
    player.open(OpenedMedia('http://x/$id', start));
  }

  List<String> events(String name) =>
      [for (final l in lines) if (l.startsWith('RENSI_DEC $name ')) l];
}

void _run(String name, void Function(FakeAsync async) body) =>
    test(name, () => fakeAsync((async) {
          body(async);
          VideoDecoderSession.current?.dispose();
          VideoDecoderSession.resetForTests();
          async.flushMicrotasks();
          expect(async.pendingTimers, isEmpty, reason: 'temporizadores vivos');
        }));

void main() {
  _run('10 aperturas seguidas: cada una espera a que la anterior suelte',
      (async) {
    for (var i = 0; i < 10; i++) {
      var free = false;
      VideoDecoderSession.previousReleased().then((_) => free = true);
      async.elapse(const Duration(milliseconds: 1));
      expect(free, isTrue);

      final r = _Rig(async, live: i.isOdd)..open('$i');
      async.elapse(const Duration(seconds: 10));
      expect(r.events('primer_fotograma'), hasLength(1), reason: 'apertura $i');
      expect(r.player.log, isEmpty, reason: 'nada heredado de la anterior');

      final releasing = r.player.releasing = Completer<DecoderRelease>();
      r.session.close();
      r.session.close(); // cerrar dos veces no cuenta doble
      free = false;
      VideoDecoderSession.previousReleased().then((_) => free = true);
      async.elapse(const Duration(seconds: 1));
      expect(free, isFalse, reason: 'el decodificador sigue ocupado');
      releasing.complete(DecoderRelease.clean);
      async.elapse(const Duration(milliseconds: 1));
      expect(free, isTrue);
      expect(r.events('cierre').single, contains('liberado=true'));
      expect(VideoDecoderSession.current, isNull);
    }
  });

  _run('si el decodificador no se suelta, el siguiente título no espera sin fin',
      (async) {
    final r = _Rig(async)..open('1');
    r.player.releasing = Completer<DecoderRelease>();
    r.session.close();
    var free = false;
    VideoDecoderSession.previousReleased().then((_) => free = true);
    async.elapse(const Duration(seconds: 6));
    expect(free, isTrue);
    expect(r.events('cierre').single, contains('liberado=false'));
    expect(VideoDecoderSession.processStuck, isTrue,
        reason: 'no hay que abrir otro reproductor encima');

    r.player.freedLate.complete();
    async.elapse(const Duration(milliseconds: 1));
    expect(VideoDecoderSession.processStuck, isFalse);
    expect(r.events('liberado_tarde'), isNotEmpty);
  });

  _run('primer_fotograma espera a que haya dónde pintar', (async) {
    final r = _Rig(async);
    r.player.props['current-vo'] = 'null';
    r.open('1');
    async.elapse(const Duration(seconds: 4));
    expect(r.events('primer_fotograma'), isEmpty,
        reason: 'mpv ya sabe el tamaño, pero no hay Surface');
    r.player.props['current-vo'] = 'mediacodec_embed';
    async.elapse(const Duration(seconds: 3));
    expect(r.events('primer_fotograma').single,
        contains('vo_real=mediacodec_embed'));
    expect(r.player.log, isEmpty, reason: 'esperar la Surface no es un fallo');
  });

  _run('mpv bloqueado al abrir: se desbloquea y reabre donde iba', (async) {
    final r = _Rig(async)..open('1', start: const Duration(seconds: 30));
    r.player.hung = true;
    async.elapse(const Duration(seconds: 20));
    expect(r.events('bloqueado'), hasLength(1));
    expect(r.player.log, ['desbloquear', 'modo hw_direct', 'reabrir']);
    expect(r.player.starts.single, const Duration(seconds: 30));
    expect(r.events('primer_fotograma'), isNotEmpty);
    expect(r.exhausted, isNull);
  });

  _run('sin imagen y sin error de mpv: agotado, pero no se anuncia un reinicio',
      (async) {
    final r = _Rig(async, good: const {});
    r.player.emitsError = false;
    r.open('1');
    async.elapse(const Duration(minutes: 3));
    expect(r.exhausted, '');
    expect(r.dead, isFalse);
    expect(r.session.isDead, isFalse);
  });

  _run('mpv bloqueado a mitad, con el modo ya dado por bueno', (async) {
    final r = _Rig(async)..open('1');
    async.elapse(const Duration(seconds: 60));
    r.player.hung = true;
    async.elapse(const Duration(seconds: 20));
    expect(r.player.log, contains('reabrir'));
    expect(r.exhausted, isNull);
  });

  _run('los bloqueos de dos títulos no mandan todo el códec a software', (async) {
    for (final title in ['1', '2']) {
      final r = _Rig(async, good: {
        VideoDecoderMode.direct,
        VideoDecoderMode.software,
      })
        ..open(title);
      for (var i = 0; i < 2; i++) {
        async.elapse(const Duration(seconds: 5));
        r.player.hung = true;
        async.elapse(const Duration(seconds: 20));
      }
      expect(r.player.log, contains('modo software'));
      expect(r.saved!.keys, isNotEmpty);
      expect(r.saved!.keys, everyElement(startsWith('t:')));
      r.open('otro de la cola');
      async.elapse(const Duration(seconds: 20));
      expect(r.player.mode, VideoDecoderMode.direct);
      r.session.dispose();
    }
  });

  _run('mpv no revive: pantalla de error, nunca negro sin fin', (async) {
    final r = _Rig(async)..open('1');
    r.player
      ..hung = true
      ..unblocks = false;
    async.elapse(const Duration(seconds: 12));
    expect(r.exhausted, '');
    expect(r.dead, isTrue);
    expect(r.session.isDead, isTrue, reason: '"Reintentar" reinicia la app');
    async.elapse(const Duration(minutes: 1));
    expect(r.events('bloqueado'), hasLength(1), reason: 'no insiste');
  });

  _run('TV MediaTek por textura: si el directo falla, error y nunca software',
      (async) {
    final r = _Rig(async, good: {VideoDecoderMode.software}, facts: _hisense)
      ..open('1');
    async.elapse(const Duration(seconds: 60));
    expect(r.player.log.where((l) => l.contains('software')), isEmpty);
    expect(r.session.mode, VideoDecoderMode.direct);
    expect(r.exhausted, isNotNull);
  });

  _run('TV MediaTek por textura: «Software» elegido decodifica en directo',
      (async) {
    final r = _Rig(async, facts: _hisense, preference: 'software')..open('1');
    async.elapse(const Duration(seconds: 20));
    expect(r.session.mode, VideoDecoderMode.direct);
    expect(r.exhausted, isNull);
  });

  _run('TV MediaTek: directo desde el principio, sin reabrir', (async) {
    final r = _Rig(async, facts: _hisense)..open('1');
    async.elapse(const Duration(seconds: 20));
    expect(r.player.log, isEmpty);
    expect(
        r.events('modo').first,
        'RENSI_DEC modo mode=hw_direct vo=mediacodec_embed hwdec=mediacodec '
        'motivo=tv_mediatek plataforma=merak codec=?');
    expect(r.events('modo').last, contains('codec=h264'));
    expect(r.events('primer_fotograma').single,
        allOf(contains('tam=1920x1080'), contains('hwdec_real=mediacodec')));
    expect(r.saved, isNull);
  });

  _run('rechazo del formato: software en la misma posición, y lo recuerda',
      (async) {
    final r = _Rig(async, good: {VideoDecoderMode.software})
      ..open('1', start: const Duration(minutes: 20));
    async.elapse(const Duration(seconds: 6));
    expect(r.player.log, ['modo software', 'reabrir']);
    expect(r.player.starts, [const Duration(minutes: 20)]);
    expect(r.fallbacks, 1);
    expect(r.events('respaldo').single,
        allOf(contains('desde=hw_direct'), contains('error_decodificador')));
    async.elapse(const Duration(seconds: 10));
    expect(r.saved!['t:1'], 'software@1000');
    expect(r.session.memory.modeFor(title: 'otro', codec: 'h264'), isNull);
    expect(r.exhausted, isNull);
  });

  _run('con lo aprendido, ese título abre ya en software', (async) {
    final r = _Rig(async,
        good: {VideoDecoderMode.software}, memory: {'t:1': 'software@1000'});
    expect(r.session.mode, VideoDecoderMode.software);
    r.open('1');
    async.elapse(const Duration(seconds: 15));
    expect(r.player.log, isEmpty);
    expect(r.fallbacks, 0);
  });

  _run('códec sin hardware: cambia al conocerlo, sin esperar al fallo ni avisar',
      (async) {
    final r = _Rig(async, good: {VideoDecoderMode.software});
    r.player.nextCodec = 'vc1';
    r.open('1', start: const Duration(seconds: 90));
    async.elapse(const Duration(milliseconds: 1100));
    expect(r.player.log, ['modo software', 'reabrir']);
    expect(r.player.starts, [const Duration(seconds: 90)]);
    expect(r.fallbacks, 0);
    async.elapse(const Duration(seconds: 15));
    expect(r.player.log.length, 2, reason: 'sin bucles');
  });

  _run('sin error explícito también se detecta (posición congelada)', (async) {
    final r = _Rig(async, good: {VideoDecoderMode.software});
    r.player.emitsError = false;
    r.open('1');
    async.elapse(const Duration(seconds: 9));
    expect(r.fallbacks, 0);
    async.elapse(const Duration(seconds: 4));
    expect(r.fallbacks, 1);
    expect(r.events('respaldo').single, contains('sin_imagen'));
  });

  _run('TV no MediaTek: tampoco pasa por la copia', (async) {
    final r = _Rig(async, facts: _amlogic, good: {VideoDecoderMode.software})
      ..open('1');
    async.elapse(const Duration(seconds: 30));
    expect(r.player.log, ['modo software', 'reabrir']);
  });

  _run('teléfono: copia → directo → software', (async) {
    final r = _Rig(async,
        facts: const DeviceVideoFacts(hardware: 'qcom'),
        good: {VideoDecoderMode.software});
    r.open('1');
    async.elapse(const Duration(seconds: 30));
    expect(r.player.log, [
      'modo hw_direct', 'reabrir', 'modo software', 'reabrir', //
    ]);
  });

  _run('TV sin datos del equipo: directo → software, nunca copia', (async) {
    final r = _Rig(async,
        facts: const DeviceVideoFacts(isTelevision: true),
        good: {VideoDecoderMode.copy, VideoDecoderMode.software});
    expect(r.session.mode, VideoDecoderMode.direct);
    r.open('1');
    async.elapse(const Duration(seconds: 30));
    expect(r.player.log, ['modo software', 'reabrir']);
  });

  _run('error tras darse por bueno: reabre en el mismo modo y sigue', (async) {
    final r = _Rig(async)..open('1');
    async.elapse(const Duration(seconds: 30));
    r.player.breakNow({VideoDecoderMode.direct});
    expect(r.session.absorbs('Could not open codec.'), isTrue);
    async.elapse(const Duration(seconds: 2));
    r.player.good = {VideoDecoderMode.direct}; // la Surface ya está lista
    r.player.emitsError = false;
    async.elapse(const Duration(seconds: 30));
    expect(r.fallbacks, 0);
    expect(r.session.mode, VideoDecoderMode.direct);
  });

  _run('error tras darse por bueno que persiste: reintenta, respalda y retoma',
      (async) {
    final r = _Rig(async, good: VideoDecoderMode.values.toSet())..open('1');
    async.elapse(const Duration(seconds: 30));
    r.player.breakNow({VideoDecoderMode.direct});
    async.elapse(const Duration(seconds: 30));
    expect(r.player.log,
        ['modo hw_direct', 'reabrir', 'modo software', 'reabrir']);
    expect(r.player.starts, everyElement(const Duration(seconds: 30)));
    expect(r.events('reintento'), hasLength(1));
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('un error que reaparece siempre no reabre sin fin', (async) {
    final r = _Rig(async, good: VideoDecoderMode.values.toSet())..open('1');
    for (var i = 0; i < 6; i++) {
      async.elapse(const Duration(seconds: 20));
      r.player.breakNow({VideoDecoderMode.direct});
      async.elapse(const Duration(seconds: 6));
      if (r.session.mode == VideoDecoderMode.direct) {
        r.player.good = VideoDecoderMode.values.toSet();
      }
    }
    async.elapse(const Duration(seconds: 30));
    expect(r.events('reintento').length, lessThanOrEqualTo(2));
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('un error igual pero del audio no se calla', (async) {
    final r = _Rig(async)..open('1');
    async.elapse(const Duration(seconds: 10));
    expect(r.session.absorbs('Could not open codec.'), isFalse);
  });

  _run('radio con pista de video muda: sigue sonando, sin error', (async) {
    final r = _Rig(async, live: true, good: {});
    r.player
      ..emitsError = false
      ..audioOnly = true;
    r.open('1');
    async.elapse(const Duration(minutes: 2));
    expect(r.exhausted, isNull);
    expect(r.events('solo_audio'), hasLength(1));
    expect(r.player.log, ['modo software', 'reabrir']);
  });

  _run('agotado: las reaperturas del vigilante de directo no repiten la pasada',
      (async) {
    final r = _Rig(async, live: true, good: {})..open('1');
    async.elapse(const Duration(seconds: 30));
    for (var i = 0; i < 10; i++) {
      r.open('1');
      async.elapse(const Duration(seconds: 20));
    }
    expect(r.fallbacks, 1);
    expect(r.player.log, ['modo software', 'reabrir']);
  });

  _run('ningún modo sirve: termina y devuelve el error', (async) {
    final r = _Rig(async, good: {})..open('1');
    async.elapse(const Duration(milliseconds: 1100));
    expect(r.session.absorbs('Could not open codec.'), isTrue);
    async.elapse(const Duration(seconds: 60));
    expect(r.player.log, ['modo software', 'reabrir']);
    expect(r.exhausted, 'Could not open codec.');
    expect(r.session.absorbs('Could not open codec.'), isFalse);
    expect(r.saved, isNull);
    // "Reintentar" empieza otra vez por el modo que toca.
    r.player.good = {VideoDecoderMode.direct};
    r.session.restart();
    r.open('1');
    async.elapse(const Duration(seconds: 10));
    expect(r.session.mode, VideoDecoderMode.direct);
  });

  _run('software en salida directa no llega a la pantalla: respaldo', (async) {
    final r = _Rig(async,
        good: {VideoDecoderMode.direct, VideoDecoderMode.software});
    r.player.props['hwdec-current'] = 'no';
    r.open('1');
    async.elapse(const Duration(seconds: 15));
    expect(r.events('respaldo').single, contains('sin_hardware'));
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('propiedades ilegibles no cuentan como fallo', (async) {
    final r = _Rig(async);
    r.player.props['vo-configured'] = '';
    r.open('1');
    async.elapse(const Duration(seconds: 20));
    expect(r.fallbacks, 0);
  });

  _run('avanza pero la salida de video no se montó: respaldo', (async) {
    final r = _Rig(async, good: VideoDecoderMode.values.toSet());
    r.player.props['vo-configured'] = 'no';
    r.open('1');
    async.elapse(const Duration(seconds: 7));
    expect(r.events('respaldo').single, contains('no_pinta'));
  });

  _run('segundo plano: no culpa al decodificador', (async) {
    final r = _Rig(async, good: {});
    r.player.emitsError = false;
    r
      ..foreground = false
      ..open('1');
    async.elapse(const Duration(minutes: 2));
    expect(r.fallbacks, 0);
  });

  _run('serie: el episodio siguiente sigue en el modo que funcionó', (async) {
    final r = _Rig(async, good: {VideoDecoderMode.software})..open('1');
    async.elapse(const Duration(seconds: 15));
    r.open('2');
    async.elapse(const Duration(seconds: 15));
    expect(r.fallbacks, 1);
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('episodio nuevo con otro códec: no hereda la posición del anterior',
      (async) {
    final r = _Rig(async, good: VideoDecoderMode.values.toSet())..open('1');
    async.elapse(const Duration(seconds: 10));
    r.player
      ..good = {VideoDecoderMode.software}
      ..nextCodec = 'vc1';
    r.open('2');
    async.elapse(const Duration(seconds: 15));
    expect(r.player.starts, [Duration.zero]);
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('episodio que se sabe problemático: cambia al abrirlo', (async) {
    final r = _Rig(async,
        good: VideoDecoderMode.values.toSet(), memory: {'t:2': 'software@1000'})
      ..open('1');
    async.elapse(const Duration(seconds: 10));
    r.open('2', start: const Duration(minutes: 5));
    async.elapse(const Duration(seconds: 10));
    expect(r.session.mode, VideoDecoderMode.software);
    expect(r.player.starts, [const Duration(minutes: 5)]);
    expect(r.fallbacks, 0);
  });

  _run('en vivo: un canal que falla no arrastra al siguiente', (async) {
    final r = _Rig(async, live: true, good: {VideoDecoderMode.software})
      ..open('1');
    async.elapse(const Duration(seconds: 15));
    expect(r.session.mode, VideoDecoderMode.software);
    r.player.good = {VideoDecoderMode.direct};
    r.open('2');
    async.elapse(const Duration(seconds: 15));
    expect(r.session.mode, VideoDecoderMode.direct);
    expect(r.saved?.keys.where((k) => k.startsWith('t:')) ?? const [], isEmpty);
  });

  _run('modo a mano: también hay respaldo, pero no se guarda', (async) {
    final r = _Rig(async,
        preference: 'hw_direct', good: {VideoDecoderMode.software})
      ..open('1');
    async.elapse(const Duration(seconds: 15));
    expect(r.session.mode, VideoDecoderMode.software);
    expect(r.saved, isNull);
  });

  _run('"se ve mal": siguiente modo y vale para todo el códec', (async) {
    final r = _Rig(async, good: VideoDecoderMode.values.toSet())..open('1');
    async.elapse(const Duration(seconds: 10));
    unawaited(VideoDecoderSession.current!.tryNextMode());
    async.elapse(const Duration(seconds: 10));
    expect(r.session.mode, VideoDecoderMode.software);
    expect(r.saved!['c:h264'], 'software@*');
    expect(r.player.starts.single, const Duration(seconds: 10),
        reason: 'sigue donde iba');
    bool? more;
    r.session.tryNextMode().then((v) => more = v);
    async.flushMicrotasks();
    expect(more, isFalse);
  });

  _run('un error que no es del decodificador no es cosa suya', (async) {
    final r = _Rig(async);
    expect(r.session.absorbs('Failed to open http://x/1'), isFalse);
  });
}
