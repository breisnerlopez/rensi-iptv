// Dibuja todos los recursos de marca a partir de los SVG de tool/marca/fuentes.
// Usa el lienzo de Flutter (dart:ui), así que se ejecuta con el arnés de tests:
//
//   flutter test test/marca/generar_marca.dart     (escribe los archivos)
//   flutter test test/marca/                       (comprueba que están al día)
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Los colores de marca. `marca_test.dart` comprueba que son los del sistema de
/// diseño (`RensiAccents.terracotta`, `RensiColors.dark()`).
abstract final class MarcaColor {
  static const bg = Color(0xFF0C0A09);
  static const crema = Color(0xFFF2EBE3);
  static const terracota = Color(0xFFB04C2E);

  /// Solo la variante QA: nunca en un recurso de la app real.
  static const qa = Color(0xFF1F6F78);
}

/// Un trazo con su caja, leído de un SVG propio (M, L, Q, C y Z absolutos).
class Trazo {
  Trazo._(this.box, this._ops);

  factory Trazo.leer(String nombre) {
    final svg = File('tool/marca/fuentes/$nombre.svg').readAsStringSync();
    final v = RegExp('viewBox="([^"]+)"')
        .firstMatch(svg)![1]!
        .split(' ')
        .map(double.parse)
        .toList();
    final d = RegExp(' d="([^"]+)"').firstMatch(svg)![1]!;
    final ops = <(String, List<double>)>[];
    for (final m in RegExp('([MLQCZ])([^MLQCZ]*)').allMatches(d)) {
      ops.add((
        m[1]!,
        m[2]!
            .split(RegExp('[ ,]+'))
            .where((s) => s.isNotEmpty)
            .map(double.parse)
            .toList(),
      ));
    }
    return Trazo._(Rect.fromLTWH(v[0], v[1], v[2], v[3]), ops);
  }

  final Rect box;
  final List<(String, List<double>)> _ops;

  /// Escala con la que la caja mide [ancho].
  double porAncho(double ancho) => ancho / box.width;
  double porAlto(double alto) => alto / box.height;

  Path path(Offset origen, double escala) {
    final p = Path();
    for (final (op, c) in _ops) {
      final v = _puntos(c, origen, escala);
      switch (op) {
        case 'M':
          p.moveTo(v[0], v[1]);
        case 'L':
          p.lineTo(v[0], v[1]);
        case 'Q':
          p.quadraticBezierTo(v[0], v[1], v[2], v[3]);
        case 'C':
          p.cubicTo(v[0], v[1], v[2], v[3], v[4], v[5]);
        case 'Z':
          p.close();
      }
    }
    return p;
  }

  /// `pathData` de un VectorDrawable, con dos decimales.
  String pathData(Offset origen, double escala) => _ops
      .map((o) => '${o.$1}${_puntos(o.$2, origen, escala).map(_n).join(',')}')
      .join();

  List<double> _puntos(List<double> c, Offset o, double s) => [
        for (var i = 0; i < c.length; i++)
          i.isEven ? o.dx + (c[i] - box.left) * s : o.dy + (c[i] - box.top) * s,
      ];

  static String _n(double v) {
    final s = v.toStringAsFixed(2);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }
}

/// Dónde cae el monograma en un cuadro: centrado, con su diagonal dentro de un
/// círculo de diámetro [diametro].
(Offset, double) encajar(Trazo t, Offset centro, double diametro) {
  final diagonal =
      math.sqrt(t.box.width * t.box.width + t.box.height * t.box.height);
  final s = diametro / diagonal;
  return (centro - Offset(t.box.width * s / 2, t.box.height * s / 2), s);
}

class Marca {
  Marca({String monograma = 'monograma'}) : mono = Trazo.leer(monograma);

  final Trazo mono;
  final Trazo logotipo = Trazo.leer('logotipo');
  final Trazo letrasQa = Trazo.leer('qa');

  // --- Piezas -------------------------------------------------------------

  static Paint _p(Color c) => Paint()
    ..color = c
    ..isAntiAlias = true;

  /// Losa: cuadrado redondeado de color con el monograma crema.
  void losa(Canvas c, Rect r, {bool qa = false}) {
    c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.width * 0.22)),
        _p(qa ? MarcaColor.qa : MarcaColor.terracota));
    motivo(c, r, qa: qa);
  }

  /// Monograma centrado; en QA, más arriba y con «QA» debajo.
  void motivo(Canvas c, Rect r, {bool qa = false, double escala = 1}) {
    for (final (t, o, s) in piezas(r, qa: qa, escala: escala)) {
      c.drawPath(t.path(o, s), _p(MarcaColor.crema));
    }
  }

  List<(Trazo, Offset, double)> piezas(Rect r,
      {bool qa = false, double escala = 1}) {
    final d = r.width * 0.82 * escala;
    if (!qa) {
      final (o, s) = encajar(mono, r.center, d);
      return [(mono, o, s)];
    }
    final (o, s) = encajar(mono, r.center.translate(0, -d * 0.18), d * 0.6);
    final h = d * 0.3;
    final sq = letrasQa.porAlto(h);
    return [
      (mono, o, s),
      (
        letrasQa,
        Offset(r.center.dx - letrasQa.box.width * sq / 2,
            r.center.dy + d * 0.13),
        sq,
      ),
    ];
  }

  /// Banner de Android TV, dibujado sobre 320×180.
  void banner(Canvas c, {bool qa = false}) {
    c.drawRect(const Rect.fromLTWH(0, 0, 320, 180), _p(MarcaColor.bg));
    const lado = 84.0;
    const hueco = 16.0;
    // La altura de la «R» del logotipo manda: 46 de 180.
    const s = 46 / 660;
    final ancho = logotipo.box.width * s;
    final x = (320 - lado - hueco - ancho) / 2;
    losa(c, Rect.fromLTWH(x, 90 - lado / 2, lado, lado), qa: qa);
    // Línea base común con el centro óptico de la losa.
    final top = 90 + 23 + logotipo.box.top * s;
    c.drawPath(logotipo.path(Offset(x + lado + hueco, top), s),
        _p(MarcaColor.crema));
  }

  /// Cabecera 1024×500 para la ficha de tienda (sin las carátulas).
  void cabecera(Canvas c) {
    c.drawRect(const Rect.fromLTWH(0, 0, 1024, 500), _p(MarcaColor.bg));
    losa(c, const Rect.fromLTWH(64, 182, 136, 136));
    const s = 74 / 660;
    c.drawPath(
        logotipo.path(Offset(226, 250 + 37 + logotipo.box.top * s), s),
        _p(MarcaColor.crema));
  }

  // --- VectorDrawable ------------------------------------------------------

  static const _aviso =
      '<!-- Generado por tool/marca (test/marca/generar_marca.dart). No editar. -->';

  String _vector(double dp, String cuerpo, {String nota = ''}) =>
      '<?xml version="1.0" encoding="utf-8"?>\n$_aviso\n$nota'
      '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
      '    android:width="${dp.toInt()}dp"\n'
      '    android:height="${dp.toInt()}dp"\n'
      '    android:viewportWidth="${dp.toInt()}"\n'
      '    android:viewportHeight="${dp.toInt()}">\n$cuerpo</vector>\n';

  static String _trazo(String color, String data) => '    <path\n'
      '        android:fillColor="$color"\n'
      '        android:pathData="$data" />\n';

  static const _hexCrema = '#F2EBE3';

  /// Primer plano del icono adaptativo: 108 dp con el motivo dentro del
  /// círculo de 66 dp que ningún lanzador recorta.
  String icono({bool qa = false}) => _vector(
        108,
        piezas(const Rect.fromLTWH(0, 0, 108, 108), qa: qa, escala: 62 / 88.56)
            .map((p) => _trazo(_hexCrema, p.$1.pathData(p.$2, p.$3)))
            .join(),
      );

  /// Arranque: lienzo de 288 dp con la losa dentro del círculo de 192 dp.
  String arranque({bool qa = false}) {
    const r = Rect.fromLTWH(72, 72, 144, 144);
    const q = 144 * 0.22;
    final losa = 'M${72 + q},72L${216 - q},72'
        'A$q,$q 0,0 1,216,${72 + q}L216,${216 - q}'
        'A$q,$q 0,0 1,${216 - q},216L${72 + q},216'
        'A$q,$q 0,0 1,72,${216 - q}L72,${72 + q}'
        'A$q,$q 0,0 1,${72 + q},72Z';
    return _vector(
      288,
      _trazo('@color/ic_launcher_background', losa) +
          piezas(r, qa: qa)
              .map((p) => _trazo(_hexCrema, p.$1.pathData(p.$2, p.$3)))
              .join(),
    );
  }

  /// Icono de notificación: 24 dp, blanco; Android lo tiñe.
  String notificacion() {
    final (o, s) = encajar(mono, const Offset(12, 12), 27);
    return _vector(24, _trazo('#FFFFFF', mono.pathData(o, s)));
  }

  // --- Lista completa ------------------------------------------------------

  /// Ruta → contenido de todo lo que se genera como texto.
  Map<String, String> vectores() {
    const main = 'android/app/src/main/res/drawable';
    const qa = 'android/app/src/qa/res/drawable';
    return {
      '$main/ic_launcher_foreground.xml': icono(),
      '$main/splash_icon.xml': arranque(),
      '$main/ic_stat_rensi.xml': notificacion(),
      '$qa/ic_launcher_foreground.xml': icono(qa: true),
      '$qa/splash_icon.xml': arranque(qa: true),
    };
  }

  /// Ruta → dibujo de cada PNG.
  List<Imagen> imagenes() {
    Imagen losaDe(String ruta, int lado, {bool qa = false, bool llena = false}) =>
        Imagen(ruta, lado, lado, (c) {
          final r = Rect.fromLTWH(0, 0, lado.toDouble(), lado.toDouble());
          if (llena) {
            // Sin transparencia ni esquinas: las recorta el sistema.
            c.drawRect(r, _p(MarcaColor.terracota));
            motivo(c, r, escala: 0.8);
          } else {
            losa(c, r.deflate(lado * 0.04), qa: qa);
          }
        }, opaca: llena);
    Imagen bannerDe(String ruta, int ancho, {bool qa = false}) =>
        Imagen(ruta, ancho, ancho * 9 ~/ 16, (c) {
          c.scale(ancho / 320);
          banner(c, qa: qa);
        }, opaca: true);

    const densidades = {
      'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192,
    };
    return [
      for (final qa in [false, true]) ...[
        for (final MapEntry(key: d, value: px) in densidades.entries)
          losaDe('android/app/src/${qa ? 'qa' : 'main'}/res/mipmap-$d/'
              'ic_launcher.png', px, qa: qa),
        for (final (d, w) in [('xhdpi', 320), ('xxhdpi', 480), ('xxxhdpi', 640)])
          bannerDe('android/app/src/${qa ? 'qa' : 'main'}/res/drawable-$d/'
              'tv_banner.png', w, qa: qa),
      ],
      losaDe('assets/logo_foreground.png', 256),
      losaDe('docs/marca/logo.png', 512),
      losaDe('docs/marca/play-icono-512.png', 512, llena: true),
      bannerDe('docs/marca/play-banner-tv-1280x720.png', 1280),
      // Otras plataformas de Flutter: mismo arte en los tamaños que ya había.
      losaDe('web/favicon.png', 32),
      for (final px in [192, 512]) ...[
        losaDe('web/icons/Icon-$px.png', px),
        losaDe('web/icons/Icon-maskable-$px.png', px, llena: true),
      ],
      for (final px in [16, 32, 64, 128, 256, 512, 1024])
        losaDe('macos/Runner/Assets.xcassets/AppIcon.appiconset/'
            'app_icon_$px.png', px),
      for (final (pt, escalas) in const [
        (20.0, [1, 2, 3]), (29.0, [1, 2, 3]), (40.0, [1, 2, 3]),
        (50.0, [1, 2]), (57.0, [1, 2]), (60.0, [2, 3]), (72.0, [1, 2]),
        (76.0, [1, 2]), (83.5, [2]), (1024.0, [1]),
      ])
        for (final e in escalas)
          losaDe(
              'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-'
              '${_pt(pt)}x${_pt(pt)}@${e}x.png',
              (pt * e).round(),
              llena: true),
    ];
  }

  static String _pt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';
}

class Imagen {
  Imagen(this.ruta, this.ancho, this.alto, this.dibujar, {this.opaca = false});

  final String ruta;
  final int ancho;
  final int alto;
  final void Function(Canvas) dibujar;
  final bool opaca;

  Future<Image> pintar() {
    final rec = PictureRecorder();
    dibujar(Canvas(rec));
    return rec.endRecording().toImage(ancho, alto);
  }

  Future<Uint8List> rgba() async {
    final img = await pintar();
    final data = await img.toByteData(format: ImageByteFormat.rawStraightRgba);
    img.dispose();
    return data!.buffer.asUint8List();
  }

  Future<Uint8List> png() async =>
      codificarPng(await rgba(), ancho, alto, alfa: !opaca);
}

/// PNG con filtro por fila elegido por suma mínima y compresión máxima. Las
/// imágenes son colores planos: sale bastante menor que el del motor.
Uint8List codificarPng(Uint8List rgba, int w, int h, {required bool alfa}) {
  final n = alfa ? 4 : 3;
  final crudo = BytesBuilder();
  var previa = Uint8List(w * n);
  for (var y = 0; y < h; y++) {
    final fila = Uint8List(w * n);
    for (var x = 0; x < w; x++) {
      for (var k = 0; k < n; k++) {
        fila[x * n + k] = rgba[(y * w + x) * 4 + k];
      }
    }
    Uint8List? mejor;
    var coste = 1 << 62;
    for (var f = 0; f < 3; f++) {
      final sal = Uint8List(w * n + 1)..[0] = f;
      var suma = 0;
      for (var i = 0; i < fila.length; i++) {
        final base = switch (f) { 1 => i < n ? 0 : fila[i - n], 2 => previa[i], _ => 0 };
        final v = (fila[i] - base) & 0xff;
        sal[i + 1] = v;
        suma += v < 128 ? v : 256 - v;
      }
      if (suma < coste) {
        coste = suma;
        mejor = sal;
      }
    }
    crudo.add(mejor!);
    previa = fila;
  }
  final out = BytesBuilder()
    ..add([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  void trozo(String tipo, List<int> datos) {
    final cuerpo = [...tipo.codeUnits, ...datos];
    out
      ..add(_u32(datos.length))
      ..add(cuerpo)
      ..add(_u32(_crc(cuerpo)));
  }

  trozo('IHDR', [..._u32(w), ..._u32(h), 8, alfa ? 6 : 2, 0, 0, 0]);
  trozo('IDAT', ZLibCodec(level: 9).encode(crudo.takeBytes()));
  trozo('IEND', const []);
  return out.takeBytes();
}

/// ICO de Windows con PNG dentro.
Uint8List codificarIco(Map<int, Uint8List> pngs) {
  final out = BytesBuilder()..add([0, 0, 1, 0, pngs.length, 0]);
  var pos = 6 + 16 * pngs.length;
  List<int> le(int v, int n) => [for (var i = 0; i < n; i++) (v >> (8 * i)) & 0xff];
  pngs.forEach((px, png) {
    out.add([px & 0xff, px & 0xff, 0, 0, 1, 0, 32, 0, ...le(png.length, 4), ...le(pos, 4)]);
    pos += png.length;
  });
  pngs.values.forEach(out.add);
  return out.takeBytes();
}

List<int> _u32(int v) => [for (var i = 3; i >= 0; i--) (v >> (8 * i)) & 0xff];

final List<int> _tabla = List.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = c.isOdd ? 0xedb88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> b) {
  var c = 0xffffffff;
  for (final v in b) {
    c = _tabla[(c ^ v) & 0xff] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}
