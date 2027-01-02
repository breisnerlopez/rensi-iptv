// Presupuesto de «Detalles con alma»: 0 recursos nuevos y un tope de código
// fuente como alarma temprana del tamaño. El tamaño de verdad (APK +250 KB
// como máximo) lo mide `tool/perf/alma_tamano.py` con dos APK construidos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lo que hay en `assets/` y lo que declara `pubspec.yaml`. Un recurso nuevo
/// para «Detalles con alma» está prohibido (todo se dibuja con figuras y
/// texto). Si el recurso es de OTRA cosa, se añade aquí en el mismo commit,
/// a la vista de quien revisa.
const _archivos = [
  // La página del navegador de «Conectar el móvil» (no es de «Detalles con
  // alma»: la sirve la TV por la wifi).
  'assets/companion/app.css',
  'assets/companion/app.js',
  'assets/companion/enlace.js',
  'assets/companion/i18n/ar.json',
  'assets/companion/i18n/de.json',
  'assets/companion/i18n/en.json',
  'assets/companion/i18n/es.json',
  'assets/companion/i18n/fr.json',
  'assets/companion/i18n/hi.json',
  'assets/companion/i18n/pt.json',
  'assets/companion/i18n/ru.json',
  'assets/companion/i18n/tr.json',
  'assets/companion/i18n/zh.json',
  'assets/companion/icono.svg',
  'assets/companion/index.html',
  'assets/companion/manifest.json',
  'assets/companion/textos.js',
  'assets/companion/version.json',
  'assets/fonts/BricolageGrotesque.ttf',
  'assets/fonts/HankenGrotesk.ttf',
  'assets/fonts/OFL-BricolageGrotesque.txt',
  'assets/fonts/OFL-HankenGrotesk.txt',
  'assets/licencias/Apache-2.0.txt',
  'assets/licencias/GPL-2.0-CE.txt',
  'assets/licencias/GPL-3.0.txt',
  'assets/licencias/LGPL-2.1.txt',
  'assets/licencias/LGPL-3.0.txt',
  'assets/licencias/dav1d.txt',
  'assets/licencias/freetype.txt',
  'assets/licencias/harfbuzz.txt',
  'assets/licencias/hls.js.txt',
  'assets/licencias/libass.txt',
  'assets/licencias/libmpv-android.txt',
  'assets/licencias/libxml2.txt',
  'assets/logo_foreground.png',
  'assets/tmdb.png',
];

const _declarados = [
  'assets/logo_foreground.png',
  'assets/tmdb.png',
  'assets/licencias/',
  'assets/companion/',
  'assets/companion/i18n/',
  'assets/fonts/OFL-BricolageGrotesque.txt',
  'assets/fonts/OFL-HankenGrotesk.txt',
  'asset: assets/fonts/BricolageGrotesque.ttf',
  'asset: assets/fonts/HankenGrotesk.ttf',
];

const _aviso = '«Detalles con alma» tiene presupuesto de 0 recursos '
    '(docs/dev/detalles-con-alma.md). Si el recurso es de otra cosa, '
    'actualiza la lista de test/alma/presupuesto_test.dart en el mismo commit.';

int _bytes(String carpeta, {bool Function(String ruta)? donde}) {
  final dir = Directory(carpeta);
  if (!dir.existsSync()) return 0;
  var total = 0;
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    final ruta = f.path.replaceAll('\\', '/');
    if (donde == null || donde(ruta)) total += f.lengthSync();
  }
  return total;
}

void main() {
  test('no hay archivos nuevos en assets/', () {
    final hay = [
      for (final f
          in Directory('assets').listSync(recursive: true).whereType<File>())
        f.path.replaceAll('\\', '/'),
    ]..sort();
    expect(hay, [..._archivos]..sort(), reason: _aviso);
  });

  test('pubspec.yaml no declara recursos ni tipografías nuevos', () {
    final lineas = File('pubspec.yaml').readAsLinesSync();
    final desde = lineas.indexWhere((l) => l.startsWith('flutter:'));
    expect(desde, greaterThan(0));
    final declarados = <String>[];
    for (final l in lineas.skip(desde + 1)) {
      if (l.isNotEmpty && !l.startsWith(' ') && !l.startsWith('#')) break;
      final m = RegExp(r'^\s*-\s+((?:asset:\s+)?assets/\S+)').firstMatch(l);
      if (m != null) declarados.add(m[1]!);
    }
    expect(declarados, _declarados, reason: _aviso);
  });

  test('nada de lib/alma nombra un recurso', () {
    final dir = Directory('lib/alma');
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      final texto = f.readAsStringSync();
      expect(texto, isNot(contains("'assets/")), reason: '${f.path}: $_aviso');
      expect(texto, isNot(contains('"assets/')), reason: '${f.path}: $_aviso');
    }
  });

  // Alarma temprana, no medida: el código fuente no es el binario, pero un
  // salto aquí avisa antes de construir dos APK. Cifras holgadas (unas 3 veces
  // el presupuesto compilado de la sección D del diseño).
  test('el código fuente de lib/alma cabe en su tope', () {
    final comun = _bytes('lib/alma',
        donde: (r) => r.endsWith('.dart') && !r.contains('/juegos/'));
    expect(comun, lessThan(180 * 1024),
        reason: 'cimientos, detalles y huevos: $comun bytes de fuente');
    final juegos = Directory('lib/alma/juegos');
    if (juegos.existsSync()) {
      for (final j in juegos.listSync().whereType<Directory>()) {
        final b = _bytes(j.path, donde: (r) => r.endsWith('.dart'));
        expect(b, lessThan(150 * 1024), reason: '${j.path}: $b bytes');
      }
    }
  });

  test('los textos de los cimientos caben en su tope', () {
    final b = _bytes('lib/l10n/src/alma', donde: (r) => r.endsWith('.arb'));
    expect(b, lessThan(48 * 1024),
        reason: 'lib/l10n/src/alma pesa $b bytes en 10 idiomas; las frases de '
            'cada pieza van en el ARB de su flujo');
  });
}
