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
  Duration stale = Duration.zero;
  OpenedMedia? media;
  Duration _openedAt = Duration.zero;
  final starts = <Duration>[];

  void open(OpenedMedia m) {
    media = m;
    videoCodec = '';
    _openedAt = elapsed();
    _opened.add(m);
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
  Future<String> property(String name) async =>
      props[name] ??
      (name == 'hwdec-current'
          ? (mode == VideoDecoderMode.software ? 'no' : 'mediacodec')
          : '');
  @override
  DecoderSample sample(Duration at) {
    final open = videoCodec.isNotEmpty;
    final ok = open && good.contains(mode);
    return DecoderSample(
      at: elapsed(),
      // Sin imagen, la posición que quede informada no es de fiar.
      position: ok ? (media!.start ?? Duration.zero) + elapsed() - _openedAt : stale,
      playing: true,
      hasVideoTrack: open,
      width: ok ? 1920 : 0,
      height: ok ? 1080 : 0,
      bufferedSecs: open ? 8 : 0,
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
    DeviceVideoFacts facts = _hisense,
    String preference = 'auto',
    this.live = false,
    Map<String, String>? memory,
  }) {
    player = _FakePlayer(good, () => async.elapsed);
    session = VideoDecoderSession(
      port: player,
      facts: facts,
      preference: preference,
      memory: DecoderMemory(memory),
      saveMemory: (m) async => saved = {...m.entries},
      titleKey: () => title,
      isLive: () => live,
      isForeground: () => foreground,
      onFallback: () => fallbacks++,
      onExhausted: (e) => exhausted = e,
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
          async.flushMicrotasks();
          expect(async.pendingTimers, isEmpty, reason: 'temporizadores vivos');
        }));

void main() {
  _run('TV MediaTek: directo desde el principio, sin reabrir', (async) {
    final r = _Rig(async)..open('1');
    async.elapse(const Duration(seconds: 20));
    expect(r.player.log, isEmpty);
    expect(
        r.lines.first,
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
    expect(r.saved!['t:1'], 'software');
    expect(r.session.memory.modeFor(title: 'otro', codec: 'h264'), isNull);
    expect(r.exhausted, isNull);
  });

  _run('con lo aprendido, ese título abre ya en software', (async) {
    final r = _Rig(async,
        good: {VideoDecoderMode.software}, memory: {'t:1': 'software'});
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

  _run('TV no MediaTek: directo → copia → software', (async) {
    final r = _Rig(async, facts: _amlogic, good: {VideoDecoderMode.software})
      ..open('1');
    async.elapse(const Duration(seconds: 30));
    expect(r.player.log, [
      'modo hw_copy', 'reabrir', 'modo software', 'reabrir', //
    ]);
  });

  _run('ningún modo sirve: termina y devuelve el error', (async) {
    final r = _Rig(async, good: {})..open('1');
    expect(r.session.absorbs('Could not open codec.'), isTrue);
    async.elapse(const Duration(seconds: 60));
    expect(r.player.log, ['modo software', 'reabrir']);
    expect(r.exhausted, 'Could not open codec.');
    expect(r.session.absorbs('Could not open codec.'), isFalse);
    expect(r.saved, isNull);
    // "Reintentar" empieza otra vez por el modo que toca.
    r.player.good = {VideoDecoderMode.direct};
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
      ..stale = const Duration(minutes: 42)
      ..nextCodec = 'vc1';
    r.open('2');
    async.elapse(const Duration(seconds: 15));
    expect(r.player.starts, [Duration.zero]);
    expect(r.session.mode, VideoDecoderMode.software);
  });

  _run('episodio que se sabe problemático: cambia al abrirlo', (async) {
    final r = _Rig(async,
        good: VideoDecoderMode.values.toSet(), memory: {'t:2': 'software'})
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
    expect(r.saved!['c:h264'], 'software');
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
