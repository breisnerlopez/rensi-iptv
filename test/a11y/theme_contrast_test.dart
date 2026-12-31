import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Contraste AA de lo que no mide `test/design/contrast_tokens_test.dart`: el
/// `ColorScheme` del que beben los widgets de Material y los papeles que el
/// reproductor da a los colores.
void main() {
  void min(String what, Color fg, Color bg, double ratio) {
    final r = rensiContrast(Color.alphaBlend(fg, bg), bg);
    expect(r, greaterThanOrEqualTo(ratio),
        reason: '$what mide ${r.toStringAsFixed(2)}:1, pide $ratio:1');
  }

  final themes = <String, ThemeData Function(AccentSet)>{
    'oscuro': (a) => AppThemes.themeFor(Brightness.dark, accent: a),
    'amoled': (a) =>
        AppThemes.themeFor(Brightness.dark, accent: a, amoled: true),
    'claro': (a) => AppThemes.themeFor(Brightness.light, accent: a),
  };
  for (final MapEntry(key: name, value: build) in themes.entries) {
    for (final a in AppThemes.accents) {
      test('tema $name · ${a.id}', () {
        final s = build(a).colorScheme;
        for (final (n, bg) in [
          ('surface', s.surface),
          ('surfaceContainerLowest', s.surfaceContainerLowest),
          ('surfaceContainerHigh', s.surfaceContainerHigh),
          ('surfaceContainerHighest', s.surfaceContainerHighest),
        ]) {
          min('onSurface/$n', s.onSurface, bg, 4.5);
          min('onSurfaceVariant/$n', s.onSurfaceVariant, bg, 4.5);
          min('primary (icono)/$n', s.primary, bg, 3);
          min('error (icono)/$n', s.error, bg, 3);
        }
        min('onPrimaryContainer', s.onPrimaryContainer, s.primaryContainer,
            4.5);
        min('onSecondaryContainer', s.onSecondaryContainer,
            s.secondaryContainer, 4.5);
        min('onTertiary', s.onTertiary, s.tertiary, 4.5);
        min('onInverseSurface', s.onInverseSurface, s.inverseSurface, 4.5);
        // Solo iconos y formas grandes: los botones con texto usan accentInk.
        min('onPrimary (icono)', s.onPrimary, s.primary, 3);
        min('onError (icono)', s.onError, s.error, 3);
      });
    }
  }

  test('reproductor: texto legible aunque debajo haya un fotograma blanco', () {
    const white = Colors.white;
    Color over(Color c) => Color.alphaBlend(c, white);
    for (final (n, bg) in [
      ('panel', over(PlayerTokens.overVideo)),
      ('botón', over(PlayerTokens.control)),
      ('velo inferior', over(PlayerTokens.bottomScrim.colors[1])),
      ('velo superior', over(PlayerTokens.topScrim.colors[1])),
    ]) {
      min('text/$n', PlayerTokens.text, bg, 4.5);
      min('text2/$n', PlayerTokens.text2, bg, 4.5);
      min('gold/$n', PlayerTokens.gold, bg, 4.5);
    }
    min('onFocus/focus', PlayerTokens.onFocus, PlayerTokens.focus, 7);
    min('onFocus2/focus', PlayerTokens.onFocus2, PlayerTokens.focus, 4.5);
    min('text/live', PlayerTokens.text, PlayerTokens.live, 4.5);
    for (final a in AppThemes.accents) {
      min('acento como texto/${a.id}', a.accent2, over(PlayerTokens.overVideo),
          4.5);
      min('acento/pista · ${a.id}', a.accent,
          over(PlayerTokens.bottomScrim.colors[3]), 3);
    }
  });
}
