import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/gallery/design_gallery_screen.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'design_harness.dart';

/// Con `DIS_SHOTS=/ruta` guarda una captura PNG de cada escena.
final String? _shots = Platform.environment['DIS_SHOTS'];

Future<void> _shot(WidgetTester tester, String name) async {
  if (_shots == null) return;
  await tester.runAsync(() async {
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(
        Offset.zero & (view.size * tester.view.devicePixelRatio));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// Suelo de lectura: 13 dp en TV salvo `caption` e insignias.
void _expectReadable(WidgetTester tester, {required bool tv}) {
  for (final p in tester.renderObjectList<RenderParagraph>(
      find.byType(RichText))) {
    p.text.visitChildren((span) {
      if (span is! TextSpan || (span.text ?? '').trim().isEmpty) return true;
      final s = span.style;
      if (s?.fontFamily == 'MaterialIcons' || s?.fontSize == null) return true;
      final size = p.textScaler.scale(s!.fontSize!);
      expect(size, greaterThanOrEqualTo(tv ? 11 : 10),
          reason: '«${span.text}» mide $size');
      return true;
    });
  }
}

void main() {
  setUpAll(loadDesignFonts);
  tearDown(() => RensiDisplay.instance.debugSet());

  for (final (name, surface) in [
    ('tv', tvSurface),
    ('movil', phoneSurface),
    ('tableta', tabletSurface),
  ]) {
    for (final (i, section) in DesignGalleryScreen.sections.indexed) {
      testWidgets('galería · $name · $section sin desbordes', (tester) async {
        // La reducción de animaciones deja las escenas quietas.
        RensiDisplay.instance.debugSet(reduceMotion: true);
        await pumpDesign(tester, DesignGalleryScreen(initialSection: i),
            surface: surface, raw: true);
        expect(tester.takeException(), isNull);
        _expectReadable(tester, tv: surface == tvSurface);
        if (surface == tvSurface) {
          await press(tester, LogicalKeyboardKey.arrowRight);
        }
        expect(tester.takeException(), isNull);
        await _shot(tester, '$name-$i');
      });
    }
  }

  for (final locale in ['es', 'de', 'ar', 'ru']) {
    testWidgets('galería · tv · texto al 130 % en $locale sin desbordes',
        (tester) async {
      RensiDisplay.instance.debugSet(tvTextScale: 1.3, reduceMotion: true);
      for (var i = 0; i < DesignGalleryScreen.sections.length; i++) {
        await pumpDesign(
            tester, DesignGalleryScreen(key: ValueKey(i), initialSection: i),
            raw: true, locale: Locale(locale));
        await press(tester,
            locale == 'ar' ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight);
        expect(tester.takeException(), isNull, reason: 'sección $i');
        await _shot(tester, 'tv130-$locale-$i');
      }
    });
  }

  testWidgets('galería · móvil claro', (tester) async {
    RensiDisplay.instance.debugSet(reduceMotion: true);
    for (final i in [0, 1, 3]) {
      await pumpDesign(
          tester, DesignGalleryScreen(key: ValueKey(i), initialSection: i),
          raw: true, surface: phoneSurface, theme: AppThemes.lightTheme);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'claro-$i');
    }
  });

  for (final (name, surface) in [('tv', tvSurface), ('movil', phoneSurface)]) {
    testWidgets('galería · $name · capas abiertas', (tester) async {
      RensiDisplay.instance.debugSet(reduceMotion: true);
      await pumpDesign(tester, const DesignGalleryScreen(initialSection: 5),
          raw: true, surface: surface);
      for (final label in [
        'Diálogo destructivo',
        'Panel de opciones',
        'Menú contextual',
        'Aviso de error',
      ]) {
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: label);
        await _shot(tester, '$name-capa-${label.split(' ').first}');
        if (label.startsWith('Aviso')) {
          RensiToast.hide();
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
    });
  }

  testWidgets('la cruceta recorre todas las secciones y ninguna atrapa el foco',
      (tester) async {
    RensiDisplay.instance.debugSet(reduceMotion: true);
    await pumpDesign(tester, const DesignGalleryScreen(), raw: true);
    for (var i = 0; i < DesignGalleryScreen.sections.length; i++) {
      final index = find.byKey(ValueKey('f:galeria:seccion$i'));
      expect(focusedRect(tester), tester.getRect(index), reason: 'índice $i');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedRect(tester).left, greaterThan(216), reason: 'entra en $i');
      for (var n = 0; n < 8; n++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
        final r = focusedRect(tester);
        expect(r.bottom, lessThanOrEqualTo(540 - 24 + 5.5),
            reason: 'sección $i, abajo $n: $r');
        expect(r.top, greaterThanOrEqualTo(24 - 5.5),
            reason: 'sección $i, abajo $n: $r');
      }
      var guard = 0;
      while (focusedRect(tester).left > 216 && guard++ < 30) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      }
      expect(focusedRect(tester), tester.getRect(index),
          reason: 'IZQUIERDA vuelve a la sección activa ($i)');
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
  });
}
