import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// Motor propio: apagado de fábrica. Es el único interruptor: Gradle mira este
/// mismo `--dart-define` para meter la libmpv de `tool/motor/` o la de media_kit.
const bool kOwnEngine = bool.fromEnvironment('RENSI_MOTOR_PROPIO');

/// Un trozo de subtítulo: píxeles BGRA con el alfa ya multiplicado, y dónde va
/// dentro del lienzo.
@immutable
class ImageSubtitlePart {
  const ImageSubtitlePart(this.rect, this.width, this.height, this.pixels);
  final Rect rect;
  final int width;
  final int height;
  final Uint8List pixels;
}

/// Lo que hay que enseñar desde ahora; sin [parts], nada.
///
/// El [canvas] mide al menos 16:9 y lleva el vídeo centrado: los Blu-ray colocan
/// los subtítulos sobre la pantalla entera, también en las franjas negras.
@immutable
class ImageSubtitleFrame {
  const ImageSubtitleFrame(this.canvas, this.pts, this.parts, {this.showAt = 0});
  final Size canvas;
  final double pts;

  /// Cuándo sale su fotograma, en ns del reloj de mpv. 0 = ya.
  final int showAt;
  final List<ImageSubtitlePart> parts;

  static const _magic = 0x32425352; // «RSB2»
  static const _headerSize = 40;
  static const _partSize = 32;

  /// Lee un bloque de `sub/rensi_export.h`. `null` si no es válido.
  static ImageSubtitleFrame? parse(Uint8List block) {
    if (block.length < _headerSize) return null;
    final d = ByteData.sublistView(block);
    int i32(int at) => d.getInt32(at, Endian.host);
    final canvas = Size(i32(8).toDouble(), i32(12).toDouble());
    final count = i32(16);
    if (d.getUint32(0, Endian.host) != _magic ||
        d.getUint32(4, Endian.host) != block.length ||
        canvas.isEmpty ||
        count < 0 ||
        count > (block.length - _headerSize) ~/ _partSize) {
      return null;
    }
    final parts = <ImageSubtitlePart>[];
    for (var n = 0; n < count; n++) {
      final at = _headerSize + n * _partSize;
      final w = i32(at + 16), h = i32(at + 20);
      final offset = d.getUint32(at + 24, Endian.host);
      if (w <= 0 || h <= 0 || offset + w * h * 4 > block.length) return null;
      parts.add(ImageSubtitlePart(
        Rect.fromLTWH(i32(at).toDouble(), i32(at + 4).toDouble(),
            i32(at + 8).toDouble(), i32(at + 12).toDouble()),
        w,
        h,
        Uint8List.sublistView(block, offset, offset + w * h * 4),
      ));
    }
    return ImageSubtitleFrame(canvas, d.getFloat64(24, Endian.host), parts,
        showAt: d.getInt64(32, Endian.host));
  }
}

/// Un [ImageSubtitleFrame] listo para pintar.
class ImageSubtitlePicture {
  ImageSubtitlePicture(this.canvas, this.pts, this.parts, {this.showAt = 0});
  final Size canvas;

  /// Instante del fotograma con el que salió.
  final double pts;

  /// Cuándo sale ese fotograma (ver [ImageSubtitleFrame.showAt]).
  final int showAt;
  final List<(ui.Image, Rect)> parts;

  void dispose() {
    for (final (image, _) in parts) {
      image.dispose();
    }
  }

  static Future<ImageSubtitlePicture> decode(ImageSubtitleFrame frame) async {
    final picture = ImageSubtitlePicture(frame.canvas, frame.pts, [],
        showAt: frame.showAt);
    try {
      for (final p in frame.parts) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(p.pixels);
        final descriptor = ui.ImageDescriptor.raw(buffer,
            width: p.width,
            height: p.height,
            pixelFormat: ui.PixelFormat.bgra8888);
        final codec = await descriptor.instantiateCodec();
        picture.parts.add(((await codec.getNextFrame()).image, p.rect));
        codec.dispose();
        descriptor.dispose();
        buffer.dispose();
      }
      return picture;
    } catch (_) {
      picture.dispose();
      rethrow;
    }
  }
}

/// Subtítulos de imagen (PGS, DVB, VobSub) de un reproductor cuyo vídeo va en el
/// plano, donde mpv no puede dibujarlos. mpv los decodifica, los coloca y los manda
/// al preparar su fotograma, hasta 50 ms antes de que salga: aquí se dejan listos y
/// se enseñan a su hora. El desfase (`sub-delay`), los saltos y la pausa ya vienen aplicados.
class ImageSubtitles {
  ImageSubtitles();

  static final DynamicLibrary? _lib = _open();
  static DynamicLibrary? _open() {
    if (!kOwnEngine) return null;
    try {
      final lib = DynamicLibrary.open(NativeLibrary.path);
      return lib.providesSymbol('rensi_subs_now') ? lib : null;
    } catch (_) {
      return null;
    }
  }

  /// ¿Está encendido el motor propio y es esa la libmpv que lleva la app?
  static bool get available => debugAvailable ?? _lib != null;

  /// En las pruebas: como si la libmpv fuera la nuestra, sin pintar nada.
  @visibleForTesting
  static bool? debugAvailable;

  // No esperan al núcleo de mpv: solo a un cerrojo propio de la exportación.
  static final _setCallback = _lib!.lookupFunction<
      Void Function(Pointer<Void>, Pointer<NativeFunction<_NativeBlock>>),
      void Function(Pointer<Void>,
          Pointer<NativeFunction<_NativeBlock>>)>('rensi_subs_set_callback');
  static final _now =
      _lib!.lookupFunction<Int64 Function(), int Function()>('rensi_subs_now');

  /// Reloj de [ImageSubtitleFrame.showAt].
  @visibleForTesting
  static int get clock => _now();
  static final _free = _lib!.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('rensi_subs_free');

  /// Lo que hay que pintar ahora.
  ValueListenable<ImageSubtitlePicture?> get picture => _picture;
  final _picture = ValueNotifier<ImageSubtitlePicture?>(null);

  Pointer<Void> _handle = nullptr;
  NativeCallable<_NativeBlock>? _callable;
  /// Lo último recibido, a la espera de que acabe el anterior.
  ImageSubtitleFrame? _next;
  Future<void>? _working;

  /// Cambia al parar: lo que estuviera en marcha ya no vale.
  int _epoch = 0;
  bool _disposed = false;

  bool get running => _callable != null;

  /// Empieza a escuchar al reproductor [handle] (`await player.handle`).
  void start(int handle) {
    if (_disposed || running || _lib == null) return;
    _handle = Pointer.fromAddress(handle);
    final callable = _callable = NativeCallable<_NativeBlock>.listener(_onBlock)
      ..keepIsolateAlive = false;
    _setCallback(_handle, callable.nativeFunction);
  }

  /// Deja de escuchar y quita lo que hubiera. Antes de destruir el reproductor.
  void stop() {
    if (_callable case final callable?) {
      _callable = null;
      _setCallback(_handle, nullptr);
      // mpv ya no la usa, pero puede quedar algún aviso en camino: su memoria la
      // libera [_onBlock].
      Timer(const Duration(seconds: 1), callable.close);
    }
    _epoch++;
    _next = null;
    _show(null);
  }

  /// Otra pista: quita lo que haya (en pausa se quedaría) y pide lo que toque.
  void restart() {
    if (_callable case final callable?) {
      _epoch++;
      _next = null;
      _show(null);
      _setCallback(_handle, callable.nativeFunction);
    }
  }

  void dispose() {
    if (_disposed) return;
    stop();
    _disposed = true;
  }

  void _onBlock(Pointer<Void> block) {
    ImageSubtitleFrame? frame;
    if (running) {
      final size = (block.cast<Uint32>() + 1).value;
      // Copia: decodificar es asíncrono y el bloque se devuelve ya.
      frame = ImageSubtitleFrame.parse(
          Uint8List.fromList(block.cast<Uint8>().asTypedList(size)));
    }
    _free(block);
    if (frame != null) unawaited(show(frame));
  }

  /// Cuánto antes que el fotograma hay que cambiar el dibujo para que lleguen a la
  /// vez: Flutter lo recoge en el refresco siguiente y tarda otro en pintarlo.
  static const _paintAhead = Duration(milliseconds: 25);

  /// De uno en uno y saltándose los que se queden viejos en la cola: con cambios
  /// muy seguidos en un aparato lento se ven menos, pero siempre se ve alguno.
  @visibleForTesting
  Future<void> show(ImageSubtitleFrame frame) {
    _next = frame;
    return _working ??= _work().whenComplete(() => _working = null);
  }

  Future<void> _work() async {
    while (_next != null) {
      final frame = _next!;
      final epoch = _epoch;
      _next = null;
      ImageSubtitlePicture? picture;
      if (frame.parts.isNotEmpty) {
        try {
          picture = await ImageSubtitlePicture.decode(frame);
        } catch (e) {
          // Sin memoria: mejor nada que el anterior para siempre.
          debugPrint('RENSI_PLANO subtitulo=perdido motivo=${e.runtimeType}');
        }
      }
      if (frame.showAt > 0 && epoch == _epoch) {
        final wait = Duration(microseconds: (frame.showAt - _now()) ~/ 1000) -
            _paintAhead;
        // Nunca viene con más de un fotograma de adelanto.
        if (wait > Duration.zero) {
          await Future<void>.delayed(wait < _maxWait ? wait : _maxWait);
        }
      }
      if (epoch == _epoch && !_disposed) {
        _show(picture);
      } else {
        picture?.dispose();
      }
    }
  }

  static const _maxWait = Duration(milliseconds: 200);

  void _show(ImageSubtitlePicture? picture) {
    final old = _picture.value;
    if (identical(old, picture)) return;
    _picture.value = picture;
    old?.dispose();
  }
}

typedef _NativeBlock = Void Function(Pointer<Void>);

/// Pinta los subtítulos de imagen encima del plano. El lienzo se ajusta a la
/// ventana, no al vídeo: con «Rellenar» o zoom siguen enteros en la pantalla.
class ImageSubtitleView extends StatelessWidget {
  const ImageSubtitleView({super.key, required this.picture, this.lift});

  final ValueListenable<ImageSubtitlePicture?> picture;

  /// Cuánto suben los de abajo mientras los controles ocupan esa parte.
  final ValueListenable<double>? lift;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _ImageSubtitlePainter(picture, lift),
          ),
        ),
      );
}

class _ImageSubtitlePainter extends CustomPainter {
  _ImageSubtitlePainter(this.picture, this.lift)
      : super(repaint: Listenable.merge([picture, lift]));

  final ValueListenable<ImageSubtitlePicture?> picture;
  final ValueListenable<double>? lift;

  @override
  void paint(Canvas canvas, Size size) {
    final p = picture.value;
    if (p == null || size.isEmpty) return;
    final box = Alignment.center.inscribe(
        applyBoxFit(BoxFit.contain, p.canvas, size).destination,
        Offset.zero & size);
    final scale = box.width / p.canvas.width;
    final up = lift?.value ?? 0;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas.clipRect(Offset.zero & size);
    for (final (image, rect) in p.parts) {
      var to = Rect.fromLTWH(box.left + rect.left * scale,
          box.top + rect.top * scale, rect.width * scale, rect.height * scale);
      // Solo los de la mitad baja, y sin sacarlos por arriba.
      if (up > 0 && to.center.dy > size.height / 2) {
        to = to.translate(0, -up.clamp(0.0, to.top < 0 ? 0.0 : to.top));
      }
      canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          to,
          paint);
    }
  }

  @override
  bool shouldRepaint(_ImageSubtitlePainter old) =>
      old.picture != picture || old.lift != lift;
}
