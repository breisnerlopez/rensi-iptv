import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

/// Reglas de contraste de los tokens, en las tres rampas × los seis acentos.
void main() {
  final ramps = <String, RensiColors Function(AccentSet)>{
    'oscuro': (a) => RensiColors.dark(accent: a),
    'amoled': (a) => RensiColors.dark(accent: a, amoled: true),
    'claro': (a) => RensiColors.light(accent: a),
  };

  for (final MapEntry(key: name, value: build) in ramps.entries) {
    for (final a in RensiAccents.all) {
      test('$name · ${a.id}', () {
        final c = build(a);
        final surfaces = {
          'bg': c.bg,
          'surfaceLow': c.surfaceLow,
          'surface': c.surface,
          'surface2': c.surface2,
          'surface3': c.surface3,
        };
        void min(String what, Color fg, Color bg, double ratio) {
          final r = rensiContrast(fg, bg);
          expect(r, greaterThanOrEqualTo(ratio),
              reason: '$what mide ${r.toStringAsFixed(2)}:1, pide $ratio:1');
        }

        for (final MapEntry(key: s, value: bg) in surfaces.entries) {
          min('text/$s', c.text, bg, 7);
          min('text2/$s', c.text2, bg, 4.5);
          min('text3/$s', c.text3, bg, 4.5);
          min('accent/$s', c.accent, bg, 3);
          min('accentText/$s', c.accentText, bg, 4.5);
          min('errorText/$s', c.errorText, bg, 4.5);
          if (name != 'claro') {
            min('focus/$s', c.focus, bg, 7);
            min('gold/$s', c.gold, bg, 4.5);
            if (s != 'surface3') min('textDisabled/$s', c.textDisabled, bg, 3);
          }
        }
        min('onAccent/accentInk', c.onAccent, c.accentInk, 4.5);
        min('blanco/errorInk', Colors.white, c.errorInk, 4.5);
        min('blanco/liveInk', Colors.white, c.liveInk, 4.5);
        min('onFocus/focus', c.onFocus, c.focus, 7);
        min('onFocus2/focus', c.onFocus2, c.focus, 4.5);
        min('onFocusAccent/focus', c.onFocusAccent, c.focus, 4.5);
        min('goldInk/focus', c.goldInk, c.focus, 4.5);
        min('errorInk/focus', c.errorInk, c.focus, 4.5);

        // Sobre vídeo, el peor caso es un fotograma blanco debajo.
        for (final panel in [c.overVideo, c.controlOverVideo]) {
          final worst = Color.alphaBlend(panel, Colors.white);
          final d = RensiColors.dark();
          min('texto sobre vídeo', d.text, worst, 7);
          min('texto secundario sobre vídeo', d.text2, worst, 4.5);
        }
      });
    }
  }

  test('las superficies son cálidas (R > G > B) y suben de luz', () {
    for (final c in [RensiColors.dark(), RensiColors.dark(amoled: true)]) {
      final ramp = [c.bg, c.surfaceLow, c.surface, c.surface2, c.surface3];
      for (final s in ramp.skip(c.bg == const Color(0xFF000000) ? 1 : 0)) {
        expect(s.r, greaterThan(s.g));
        expect(s.g, greaterThan(s.b));
      }
      for (var i = 1; i < ramp.length; i++) {
        expect(ramp[i].computeLuminance(),
            greaterThan(ramp[i - 1].computeLuminance()));
      }
    }
  });

  test('la escala de TV respeta los suelos y no hay medios puntos', () {
    for (final type in [RensiType.tv, RensiType.phone, RensiType.tablet]) {
      for (final MapEntry(key: name, value: s) in type.all.entries) {
        expect(s.fontSize, s.fontSize!.roundToDouble(), reason: name);
        final axes = {for (final v in s.fontVariations!) v.axis: v.value};
        expect(axes['wght'], s.fontWeight!.value.toDouble(), reason: name);
        if (s.fontFamily == RensiFonts.display) {
          expect(s.fontSize, greaterThanOrEqualTo(20), reason: name);
          expect(axes['opsz'], s.fontSize, reason: name);
        }
      }
    }
    for (final MapEntry(key: name, value: s) in RensiType.tv.all.entries) {
      final floor = switch (name) { 'badge' => 11, 'caption' => 12, _ => 13 };
      expect(s.fontSize, greaterThanOrEqualTo(floor), reason: name);
    }
  });
}
