import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

/// Motor propio: apagado de fábrica. Hace falta además la libmpv de `tool/motor/`;
/// con la de media_kit, [ImageSubtitles.available] es falso y no cambia nada.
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
  const ImageSubtitleFrame(this.canvas, this.pts, this.parts);
  final Size canvas;
  final double pts;
  final List<ImageSubtitlePart> parts;

  static const _magic = 0x31425352; // «RSB1»
  static const _headerSize = 32;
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
    return ImageSubtitleFrame(canvas, d.getFloat64(24, Endian.host), parts);
  }
}

/// Un [ImageSubtitleFrame] listo para pintar.
class ImageSubtitlePicture {
  ImageSubtitlePicture(this.canvas, this.pts, this.parts);
  final Size canvas;

  /// Instante del fotograma con el que salió.
  final double pts;
  final List<(ui.Image, Rect)> parts;

  void dispose() {
    for (final (image, _) in parts) {
      image.dispose();
    }
  }

  static Future<ImageSubtitlePicture> decode(ImageSubtitleFrame frame) async {
    final parts = <(ui.Image, Rect)>[];
    for (final p in frame.parts) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(p.pixels);
      final descriptor = ui.ImageDescriptor.raw(buffer,
          width: p.width, height: p.height, pixelFormat: ui.PixelFormat.bgra8888);
      final codec = await descriptor.instantiateCodec();
      parts.add(((await codec.getNextFrame()).image, p.rect));
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
    return ImageSubtitlePicture(frame.canvas, frame.pts, parts);
  }
}

/// Subtítulos de imagen (PGS, DVB, VobSub) de un reproductor cuyo vídeo va en el
/// plano, donde mpv no puede dibujarlos. mpv los decodifica, los coloca y avisa
/// en el instante en que entrega el fotograma: aquí no se lleva ningún reloj, y el
/// desfase (`sub-delay`), los saltos y la pausa ya vienen aplicados.
class ImageSubtitles {
  ImageSubtitles();

  static final DynamicLibrary? _lib = _open();
  static DynamicLibrary? _open() {
    if (!kOwnEngine) return null;
    try {
      final lib = DynamicLibrary.open(NativeLibrary.path);
      return lib.providesSymbol('rensi_subs_set_callback') ? lib : null;
    } catch (_) {
      return null;
    }
  }

  /// ¿Está encendido el motor propio y es esa la libmpv que lleva la app?
  static bool get available => _lib != null;

  // No esperan al núcleo de mpv: solo a un cerrojo propio de la exportación.
  static final _setCallback = _lib!.lookupFunction<
      Void Function(Pointer<Void>, Pointer<NativeFunction<_NativeBlock>>),
      void Function(Pointer<Void>,
          Pointer<NativeFunction<_NativeBlock>>)>('rensi_subs_set_callback');
  static final _free = _lib!.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('rensi_subs_free');

  /// Lo que hay que pintar ahora.
  ValueListenable<ImageSubtitlePicture?> get picture => _picture;
  final _picture = ValueNotifier<ImageSubtitlePicture?>(null);

  Pointer<Void> _handle = nullptr;
  NativeCallable<_NativeBlock>? _callable;
  int _latest = 0;
  bool _disposed = false;

  bool get running => _callable != null;

  /// Empieza a escuchar al reproductor [handle] (`await player.handle`).
  void start(int handle) {
    if (_disposed || running || !available) return;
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
    _latest++;
    _show(null);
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

  @visibleForTesting
  Future<void> show(ImageSubtitleFrame frame) async {
    final turn = ++_latest;
    if (frame.parts.isEmpty) return _show(null);
    final picture = await ImageSubtitlePicture.decode(frame);
    // Mientras se preparaba llegó otro, o se apagaron.
    if (turn != _latest || _disposed) return picture.dispose();
    _show(picture);
  }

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
