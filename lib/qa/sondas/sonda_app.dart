import 'dart:async';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_view.dart';

const _channel = MethodChannel('info.breisner.rensi.iptv/sonda');

Future<void> baliza(String event, [Map<String, Object?> data = const {}]) =>
    _channel.invokeMethod('baliza', {
      'evento': event,
      'datos': {for (final e in data.entries) e.key: '${e.value}'},
    });

Future<void> runSonda() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final config = SondaConfig.from(
      await _channel.invokeMapMethod<String, dynamic>('config') ?? const {});
  runApp(SondaApp(config: config));
}

class SondaConfig {
  const SondaConfig({
    required this.url,
    this.texture = false,
    this.exo = false,
    this.hybrid = false,
    this.hwdec = 'mediacodec',
    this.start = Duration.zero,
    this.overlays = true,
    this.series = false,
    this.orderlyClose = false,
    this.syncReads = false,
    this.options = const {},
  });

  factory SondaConfig.from(Map<String, dynamic> m) => SondaConfig(
        url: m['url'] as String? ?? '',
        texture: m['textura'] == true,
        exo: m['exo'] == true,
        hybrid: m['hibrida'] == true,
        hwdec: m['hwdec'] as String? ?? 'mediacodec',
        start: Duration(milliseconds: (m['inicioMs'] as num?)?.toInt() ?? 0),
        overlays: m['capas'] != false,
        series: m['serie'] == true,
        orderlyClose: m['ordenado'] == true,
        syncReads: m['lecturasSync'] == true,
        options: (m['opciones'] as Map?)?.cast<String, String>() ?? const {},
      );

  final String url;
  final bool texture;
  final bool exo;
  final bool hybrid;
  final String hwdec;
  final Duration start;

  /// `false` = Flutter no pinta nada: aísla el coste de tener capas encima.
  final bool overlays;

  /// S4d: no abre nada por su cuenta; Kotlin (`SerieAperturas`) va mandando.
  final bool series;

  /// S0: soltar decodificador y superficie antes de cerrar el reproductor.
  final bool orderlyClose;

  /// S0: leer mpv desde el hilo principal, como hacía la app que se bloqueó.
  final bool syncReads;

  /// Opciones de mpv que cambia esta ejecución (extra `mpv`, y `mute`).
  final Map<String, String> options;

  String get label => texture
      ? 'S0 · textura de Flutter'
      : exo
          ? 'S3b · ExoPlayer en el plano'
          : 'S4b · mpv en el plano';
}

class SondaApp extends StatefulWidget {
  const SondaApp({super.key, required this.config});
  final SondaConfig config;

  @override
  State<SondaApp> createState() => _SondaAppState();
}

class _SondaAppState extends State<SondaApp> with WidgetsBindingObserver {
  Player? _player;
  VideoController? _texture;
  MpvPlaneController? _plane;
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _syncReads;
  final List<FrameTiming> _frames = [];
  bool _wasPlaying = true;
  String _status = 'Preparando…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addTimingsCallback(_frames.addAll);
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'late':
          await _beat();
        case 'abre':
          final args = (call.arguments as Map).cast<String, dynamic>();
          await _open(args['url'] as String,
              Duration(milliseconds: (args['inicioMs'] as num).toInt()));
        case 'cierra':
          await _closePlayer();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.config.series) {
        _say('Aperturas repetidas');
        _channel.invokeMethod<void>('lista');
      } else {
        _start();
      }
    });
  }

  Future<void> _start() async {
    final c = widget.config;
    if (c.exo) {
      await _channel.invokeMethod<void>('abreExo');
      _say('Reproduciendo');
      return;
    }
    await _open(c.url, c.start);
  }

  Future<void> _open(String url, Duration start) async {
    final c = widget.config;
    final player = _player = Player();
    final native = player.platform as NativePlayer;
    await native.setProperty('cache-on-disk', 'no');
    await native.setProperty('demuxer-max-bytes', '64MiB');
    await native.setProperty('demuxer-max-back-bytes', '16MiB');
    for (final e in c.options.entries) {
      await native.setProperty(e.key, e.value);
    }
    _subs
      ..add(player.stream.error.listen((e) => baliza('ERROR', {'que': e})))
      ..add(player.stream.videoParams.listen((p) {
        if ((p.dw ?? 0) == 0) return;
        baliza('VIDEO', {
          'bufer': '${p.w}x${p.h}',
          'pantalla': '${p.dw}x${p.dh}',
          'formato': p.pixelformat,
          'color': p.primaries,
          'gamma': p.gamma,
        });
      }));
    try {
      if (c.texture) {
        // Exactamente lo que hace hoy `hw_direct` en el reproductor.
        final tex = _texture = VideoController(
          player,
          configuration: const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
            androidAttachSurfaceAfterVideoParameters: false,
          ),
        );
        unawaited(tex.waitUntilFirstFrameRendered.then(
            (_) => baliza('PRIMER_FOTOGRAMA', {'pos': player.state.position})));
      } else {
        final plane =
            _plane = await MpvPlaneController.create(player, hwdec: c.hwdec);
        unawaited(plane.firstFrame.then(
            (_) => baliza('PRIMER_FOTOGRAMA', {'pos': player.state.position})));
        plane.fallback.addListener(
            () => baliza('RESPALDO', {'motivo': plane.fallback.value?.name}));
        plane.hasFrame.addListener(
            () => baliza('IMAGEN', {'hay': plane.hasFrame.value}));
      }
    } on PlaneUnavailable catch (e) {
      await baliza('ERROR', {'que': e.message});
      _say('Sin plano: ${e.message}');
      return;
    }
    if (!mounted) return;
    setState(() => _status = 'Reproduciendo');
    await player.setPlaylistMode(PlaylistMode.single);
    await _channel.invokeMethod<void>('reproductor', await player.handle);
    if (c.syncReads) {
      _syncReads = Timer.periodic(const Duration(milliseconds: 500), (_) {
        for (final p in const ['demuxer-cache-duration', 'cache-speed', 'vo-configured']) {
          native.getProperty(p, waitForInitialization: false);
        }
      });
    }
    await player.open(Media(url, start: start));
  }

  /// Igual que al salir del reproductor: el widget se va y mpv se cierra.
  Future<void> _closePlayer() async {
    final player = _player;
    if (player == null) return;
    _syncReads?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    await _channel.invokeMethod<void>('reproductor', 0);
    setState(() {
      _player = null;
      _texture = null;
      _plane = null;
    });
    if (widget.config.texture && widget.config.orderlyClose) {
      final native = player.platform as NativePlayer;
      for (final (k, v) in const [('vid', 'no'), ('vo', 'null'), ('wid', '0')]) {
        await native.command(['set', k, v]);
      }
      await baliza('SOLTADO', {'motivo': 'ordenado'});
    }
    await player.dispose();
  }

  void _say(String text) {
    if (mounted) setState(() => _status = text);
  }

  Future<void> _beat() async {
    final data = <String, Object?>{};
    if (_frames.isNotEmpty) {
      int p90(int Function(FrameTiming) of) {
        final v = _frames.map(of).toList()..sort();
        return v[(v.length * 0.9).floor().clamp(0, v.length - 1)];
      }

      data.addAll({
        'ui_fotogramas': _frames.length,
        'ui_dart_p90_us': p90((f) => f.buildDuration.inMicroseconds),
        'ui_gpu_p90_us': p90((f) => f.rasterDuration.inMicroseconds),
        'ui_total_p90_us': p90((f) =>
            f.timestampInMicroseconds(FramePhase.rasterFinish) -
            f.timestampInMicroseconds(FramePhase.vsyncStart)),
      });
      _frames.clear();
    }
    // mpv lo lee Kotlin fuera del hilo principal (LectorMpv).
    await _channel.invokeMethod<void>('latido', data);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final player = _player;
    baliza('CICLO', {
      'estado': state.name,
      'reproduce': player?.state.playing,
      'completado': player?.state.completed,
    });
    // En el plano lo hace PlaneVideoView, como en la app.
    if (player == null || (_plane != null && !widget.config.hybrid)) return;
    // Como la app en TV: al salir se pausa, al volver sigue donde estaba.
    // `paused` y no `hidden`: este último se emite también en el camino de vuelta.
    if (state == AppLifecycleState.paused) {
      _wasPlaying = player.state.playing;
      unawaited(player.pause());
    } else if (state == AppLifecycleState.resumed && _wasPlaying) {
      unawaited(player.play());
    }
  }

  Future<void> _close() async {
    await _closePlayer();
    await _channel.invokeMethod<void>('termina');
  }

  @override
  void dispose() {
    WidgetsBinding.instance
      ..removeObserver(this)
      ..removeTimingsCallback(_frames.addAll);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Widget _video() {
    final tex = _texture;
    if (tex != null) {
      return Video(
          key: ObjectKey(tex), controller: tex, controls: NoVideoControls);
    }
    final plane = _plane;
    if (widget.config.hybrid) return const _HybridPlane();
    if (plane == null) {
      return widget.config.exo ? const PlaneHole() : const SizedBox.expand();
    }
    return PlaneVideoView(
      key: ObjectKey(plane),
      controller: plane,
      subtitles: const SubtitleViewConfiguration(),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, __) => _close(),
          child: Scaffold(
            // Negro como las pantallas reales: el hueco lo abre PlaneHole.
            backgroundColor: Colors.black,
            body: Stack(children: [
              Positioned.fill(child: _video()),
              if (widget.config.overlays)
                Positioned.fill(
                  child: _Overlay(label: widget.config.label, status: _status),
                ),
            ]),
          ),
        ),
      );
}

/// Composición híbrida: el vídeo entra como vista de Android dentro de la escena.
class _HybridPlane extends StatelessWidget {
  const _HybridPlane();

  @override
  Widget build(BuildContext context) => PlatformViewLink(
        viewType: 'rensi/plano',
        surfaceFactory: (_, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        ),
        onCreatePlatformView: (params) =>
            PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'rensi/plano',
          layoutDirection: TextDirection.ltr,
        )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..create(),
      );
}

/// Lo que un transporte de verdad pondría encima: velo con transparencia, texto,
/// y algo que se mueve sin parar (para que Flutter pinte en cada refresco).
class _Overlay extends StatefulWidget {
  const _Overlay({required this.label, required this.status});
  final String label;
  final String status;

  @override
  State<_Overlay> createState() => _OverlayState();
}

class _OverlayState extends State<_Overlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bar = AnimationController(
      vsync: this, duration: const Duration(seconds: 4))
    ..repeat();

  @override
  void dispose() {
    _bar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(48, 32, 48, 32),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x000B0A09), Color(0xE60B0A09)],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label,
                    style: const TextStyle(color: Colors.white, fontSize: 22)),
                Text(widget.status,
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 14)),
                const SizedBox(height: 12),
                AnimatedBuilder(
                  animation: _bar,
                  builder: (_, __) => LinearProgressIndicator(
                    value: _bar.value,
                    color: const Color(0xFFB34F33),
                    backgroundColor: Colors.white24,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
}
