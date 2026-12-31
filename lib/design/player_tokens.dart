// Tokens de las capas del reproductor de TV (PLAN-MAESTRO §3.2–§3.5).
//
// El reproductor pinta SIEMPRE sobre vídeo con la rampa oscura, sea cual sea el
// tema de la app, y en dp reales del lienzo de TV (960×540). Solo el acento
// sale del tema, para respetar el color que eligió el usuario.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

abstract final class PlayerTokens {
  // Color
  static const Color text = Color(0xFFF3F1EE);
  static const Color text2 = Color(0xFFB9B2A8);
  static const Color textDisabled = Color(0xFF7A7067);
  static const Color overVideo = Color(0xF517130F);
  static const Color control = Color(0xE0221D18);
  static const Color controlDisabled = Color(0x8C221D18);
  static const Color hairline = Color(0x24FFFFFF);
  static const Color focus = Color(0xFFF2EBE3);
  static const Color onFocus = Color(0xFF14100D);
  static const Color onFocus2 = Color(0xFF4A4038);
  static const Color onFocusAccent = Color(0xFF8E3B22);
  static const Color live = Color(0xFFC2412B);
  static const Color gold = Color(0xFFD8A34A);
  static const Color trackRest = Color(0x47FFFFFF);
  static const Color trackBuffer = Color(0x73FFFFFF);

  static Color accent(BuildContext context) =>
      Theme.of(context).extension<RensiColors>()?.accent ??
      const Color(0xFFC75F41);

  /// El acento cuando es texto. En tema claro el del tema es oscuro y no se
  /// leería sobre vídeo: se usa el claro de la marca.
  static Color accentText(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Theme.of(context).extension<RensiColors>()?.accent2 ??
              const Color(0xFFDA8A56)
          : const Color(0xFFDA8A56);

  // Medidas
  static const double safeX = 32;
  static const double safeY = 24;
  static const double radius = 10;
  static const double panelRadius = 14;
  static const double panelWidth = 320;
  static const double listWidth = 360;
  static const double buttonSize = 44;
  static const double playSize = 52;
  static const double chipWidth = 132;
  static const double chipHeight = 52;

  static const Duration fade = Duration(milliseconds: 140);
  static const Duration scroll = Duration(milliseconds: 160);

  // Tipografía (dp; Bricolage solo en títulos, Hanken en todo lo que cambia)
  static const String _ui = 'Hanken Grotesk';
  static const List<String> _fallback = ['Noto Sans', 'sans-serif'];

  static const TextStyle title = TextStyle(
    fontFamily: 'Bricolage Grotesque',
    fontFamilyFallback: _fallback,
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.22,
    fontVariations: [FontVariation('opsz', 22), FontVariation('wdth', 100)],
    color: text,
  );
  static const TextStyle heading = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
    color: text,
  );
  static const TextStyle body = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
    color: text,
  );
  static const TextStyle bodyStrong = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w700,
    color: text,
  );
  static const TextStyle label = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w500,
    fontFeatures: [FontFeature.tabularFigures()],
    color: text,
  );
  static const TextStyle caption = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.12,
    color: text2,
  );
  static const TextStyle badge = TextStyle(
    fontFamily: _ui,
    fontFamilyFallback: _fallback,
    fontSize: 11,
    height: 14 / 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.66,
    color: text,
  );

  /// Velo inferior: 80 % donde empieza el texto, 90 % bajo la línea de tiempo.
  static const LinearGradient bottomScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0xCC000000), Color(0xE6000000), Color(0xE6000000)],
    stops: [0, 0.38, 0.5, 1],
  );
  static const double bottomScrimHeight = 240;
  static const LinearGradient topScrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xD9000000), Color(0xCC000000), Color(0x00000000)],
    stops: [0, 0.62, 1],
  );
  static const double topScrimHeight = 136;
}
