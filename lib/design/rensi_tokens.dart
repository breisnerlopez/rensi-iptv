// Tokens del sistema de diseño de Rensi: color, espaciado, radios, medidas,
// capas y movimiento. Es el ÚNICO sitio donde se escriben esos valores.
//
// Uso habitual dentro de un `build`:
//   final c = RensiColors.of(context);     // colores del tema activo
//   final m = RensiMetrics.of(context);    // medidas TV / móvil / tableta
//   Padding(padding: EdgeInsets.all(RensiSpace.s4), ...)
//
// Dentro de un `RensiFocusable` los colores de TEXTO e ICONO se leen de
// `RensiTone.of(context)` (rensi_focus.dart), nunca de `RensiColors`: sobre la
// placa crema del foco un `text2` claro sería ilegible.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

// ---------------------------------------------------------------------------
// Acentos
// ---------------------------------------------------------------------------

/// Un preset de acento curado. Se valida en `test/design/contrast_tokens_test`
/// y `test/utils/contrast_test` contra las tres rampas de superficie.
@immutable
class AccentSet {
  const AccentSet({
    required this.id,
    required this.accent,
    required this.accentInk,
    required this.onAccent,
    required this.accent2,
  });

  /// Clave estable que se guarda en preferencias (no el índice).
  final String id;

  /// Formas e iconos (≥ 3:1 sobre cada superficie). Nunca texto.
  final Color accent;

  /// Relleno que lleva texto encima (`onAccent` ≥ 4,5:1).
  final Color accentInk;
  final Color onAccent;

  /// Acento claro; en rampa oscura es el color del TEXTO de acento.
  final Color accent2;
}

/// Los seis presets de acento. Terracota es el de la marca y el valor inicial.
abstract final class RensiAccents {
  static const AccentSet terracotta = AccentSet(
    id: 'terracotta',
    accent: Color(0xFFC75F41),
    accentInk: Color(0xFFB04C2E),
    onAccent: Color(0xFFFFF5F0),
    accent2: Color(0xFFDA8A56),
  );

  static const List<AccentSet> all = [
    terracotta,
    AccentSet(
      id: 'teal',
      accent: Color(0xFF2E857C),
      accentInk: Color(0xFF2C7B74),
      onAccent: Color(0xFFF2FFFD),
      accent2: Color(0xFF6FD0C6),
    ),
    AccentSet(
      id: 'violet',
      accent: Color(0xFF8A6AD0),
      accentInk: Color(0xFF5E44A8),
      onAccent: Color(0xFFF7F4FF),
      accent2: Color(0xFFB9A2F2),
    ),
    AccentSet(
      id: 'rose',
      accent: Color(0xFFCB5074),
      accentInk: Color(0xFFB84666),
      onAccent: Color(0xFFFFF4F8),
      accent2: Color(0xFFEE93AE),
    ),
    AccentSet(
      id: 'amber',
      accent: Color(0xFFA9761F),
      accentInk: Color(0xFF7E5713),
      onAccent: Color(0xFFFFFBF2),
      accent2: Color(0xFFE7BE72),
    ),
    AccentSet(
      id: 'ocean',
      accent: Color(0xFF4380D0),
      accentInk: Color(0xFF356FBE),
      onAccent: Color(0xFFF3F8FF),
      accent2: Color(0xFF83B4EF),
    ),
  ];
}

// ---------------------------------------------------------------------------
// Color
// ---------------------------------------------------------------------------

/// Colores semánticos de Rensi. Viajan en el tema como [ThemeExtension].
///
/// Tres papeles que no se mezclan: PENUMBRA (superficies cálidas), LUZ (crema:
/// solo el foco) y BRASA (acento: progreso, «estás aquí», botón primario).
@immutable
class RensiColors extends ThemeExtension<RensiColors> {
  const RensiColors._({
    required this.brightness,
    required this.bg,
    required this.surfaceLow,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.text,
    required this.text2,
    required this.text3,
    required this.textDisabled,
    required this.hairline,
    required this.hairline2,
    required this.accent,
    required this.accentInk,
    required this.onAccent,
    required this.accent2,
    required this.accentText,
    required this.accentSoft,
    required this.accentGlow,
    required this.focus,
    required this.onFocus,
    required this.onFocus2,
    required this.onFocusAccent,
    required this.focusTrackOff,
    required this.gold,
    required this.goldInk,
    required this.live,
    required this.liveInk,
    required this.error,
    required this.errorText,
    required this.errorInk,
    required this.ok,
    required this.scrim,
    required this.scrimDialog,
    required this.overVideo,
    required this.controlOverVideo,
    required this.pressed,
  });

  /// Rampa oscura (la de la marca) o AMOLED.
  factory RensiColors.dark({
    AccentSet accent = RensiAccents.terracotta,
    bool amoled = false,
  }) {
    return RensiColors._(
      brightness: Brightness.dark,
      bg: amoled ? const Color(0xFF000000) : const Color(0xFF0C0A09),
      surfaceLow: amoled ? const Color(0xFF0D0B0A) : const Color(0xFF120F0D),
      surface: amoled ? const Color(0xFF14110E) : const Color(0xFF17130F),
      surface2: amoled ? const Color(0xFF1E1A16) : const Color(0xFF221D18),
      surface3: amoled ? const Color(0xFF2E2822) : const Color(0xFF332C25),
      text: const Color(0xFFF3F1EE),
      text2: const Color(0xFFB9B2A8),
      text3: const Color(0xFF9D9488),
      textDisabled: const Color(0xFF7A7067),
      hairline: Colors.white.withValues(alpha: 0.09),
      hairline2: Colors.white.withValues(alpha: 0.14),
      accent: accent.accent,
      accentInk: accent.accentInk,
      onAccent: accent.onAccent,
      accent2: accent.accent2,
      accentText: accent.accent2,
      accentSoft: accent.accent.withValues(alpha: 0.16),
      accentGlow: accent.accent.withValues(alpha: 0.45),
      focus: _focus,
      onFocus: const Color(0xFF14100D),
      onFocus2: const Color(0xFF4A4038),
      onFocusAccent: _deepAccent(accent),
      focusTrackOff: const Color(0xFFD9CFC3),
      gold: const Color(0xFFD8A34A),
      goldInk: const Color(0xFF7A5410),
      live: const Color(0xFFE0563E),
      liveInk: const Color(0xFFC2412B),
      error: const Color(0xFFE5484D),
      errorText: const Color(0xFFFF8F8A),
      errorInk: const Color(0xFFA3262B),
      ok: const Color(0xFF7FB77E),
      scrim: Colors.black.withValues(alpha: 0.60),
      scrimDialog: Colors.black.withValues(alpha: 0.72),
      overVideo: (amoled ? const Color(0xFF0D0B0A) : const Color(0xFF17130F))
          .withValues(alpha: 0.96),
      controlOverVideo: const Color(0xFF221D18).withValues(alpha: 0.88),
      pressed: Colors.white.withValues(alpha: 0.10),
    );
  }

  /// Rampa clara. Solo móvil y tableta: en TV siempre es oscuro o AMOLED.
  factory RensiColors.light({AccentSet accent = RensiAccents.terracotta}) {
    final dark = RensiColors.dark(accent: accent);
    final deep = _deepAccent(accent);
    return RensiColors._(
      brightness: Brightness.light,
      bg: const Color(0xFFF4F1EC),
      surfaceLow: const Color(0xFFF4F1EC),
      surface: const Color(0xFFFFFFFF),
      surface2: const Color(0xFFF3EFE8),
      surface3: const Color(0xFFE8E2D8),
      text: const Color(0xFF1B1813),
      text2: const Color(0xFF59534B),
      text3: const Color(0xFF696359),
      textDisabled: const Color(0xFF9A9288),
      hairline: const Color(0xFF1C1612).withValues(alpha: 0.10),
      hairline2: const Color(0xFF1C1612).withValues(alpha: 0.16),
      accent: accent.accent,
      accentInk: accent.accentInk,
      onAccent: accent.onAccent,
      accent2: accent.accent2,
      accentText: deep,
      accentSoft: accent.accent.withValues(alpha: 0.16),
      accentGlow: accent.accent.withValues(alpha: 0.45),
      focus: dark.focus,
      onFocus: dark.onFocus,
      onFocus2: dark.onFocus2,
      onFocusAccent: deep,
      focusTrackOff: dark.focusTrackOff,
      gold: const Color(0xFF7A5410),
      goldInk: const Color(0xFF7A5410),
      live: const Color(0xFFC2412B),
      liveInk: const Color(0xFFC2412B),
      error: const Color(0xFFA3262B),
      errorText: const Color(0xFFA3262B),
      errorInk: const Color(0xFFA3262B),
      ok: const Color(0xFF2F6B3A),
      scrim: Colors.black.withValues(alpha: 0.40),
      scrimDialog: Colors.black.withValues(alpha: 0.56),
      overVideo: dark.overVideo,
      controlOverVideo: dark.controlOverVideo,
      pressed: Colors.black.withValues(alpha: 0.08),
    );
  }

  /// Los del tema activo. Sin tema de Rensi (tests sueltos), la rampa oscura.
  static RensiColors of(BuildContext context) =>
      Theme.of(context).extension<RensiColors>() ?? RensiColors.dark();

  final Brightness brightness;

  /// Superficies, de más honda a más alta.
  final Color bg, surfaceLow, surface, surface2, surface3;

  /// Texto principal, secundario, terciario y deshabilitado.
  /// `text3` nunca sobre `surface3` por debajo de 13 dp.
  final Color text, text2, text3, textDisabled;

  /// Filos: normal y marcado.
  final Color hairline, hairline2;

  /// Acento para FORMAS (progreso, barra de brasa, interruptor). Nunca texto.
  final Color accent;

  /// Relleno de acento que lleva texto (`onAccent`) encima.
  final Color accentInk;
  final Color onAccent;

  /// Acento claro del preset. Para texto usa [accentText].
  final Color accent2;

  /// Texto o icono de acento sobre cualquier superficie del tema.
  final Color accentText;
  final Color accentSoft, accentGlow;

  /// El foco (crema) y lo que se pinta ENCIMA de la placa crema.
  final Color focus, onFocus, onFocus2, onFocusAccent;

  /// Pista de un interruptor apagado cuando está sobre la placa crema.
  final Color focusTrackOff;

  /// Solo la nota (estrella). `goldInk` es su versión sobre placa.
  final Color gold, goldInk;

  /// Solo lo que está en directo. `liveInk` es el relleno que lleva texto.
  final Color live, liveInk;

  /// Forma de error, texto de error y relleno destructivo.
  final Color error, errorText, errorInk;
  final Color ok;

  /// Velos bajo un panel y bajo un diálogo.
  final Color scrim, scrimDialog;

  /// Panel y control sobre vídeo (siempre de la rampa oscura).
  final Color overVideo, controlOverVideo;

  /// Capa de pulsación táctil.
  final Color pressed;

  static const Color _focus = Color(0xFFF2EBE3);

  /// Acento oscurecido que se lee (≥ 4,5:1) sobre el foco crema y sobre toda la
  /// rampa clara. Terracota lleva el valor fijado en el plan; el resto se
  /// deriva bajando hacia negro.
  static Color _deepAccent(AccentSet a) {
    if (a.id == RensiAccents.terracotta.id) return const Color(0xFF8E3B22);
    const hardest = Color(0xFFE8E2D8); // surface3 clara: la más exigente
    var c = a.accentInk;
    for (var t = 0.0; t <= 0.8; t += 0.04) {
      c = Color.lerp(a.accentInk, Colors.black, t)!;
      if (rensiContrast(c, hardest) >= 4.6 && rensiContrast(c, _focus) >= 4.6) {
        break;
      }
    }
    return c;
  }

  @override
  RensiColors copyWith() => this;

  @override
  RensiColors lerp(ThemeExtension<RensiColors>? other, double t) {
    if (other is! RensiColors || t == 0) return this;
    if (t == 1) return other;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return RensiColors._(
      brightness: t < 0.5 ? brightness : other.brightness,
      bg: l(bg, other.bg),
      surfaceLow: l(surfaceLow, other.surfaceLow),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      surface3: l(surface3, other.surface3),
      text: l(text, other.text),
      text2: l(text2, other.text2),
      text3: l(text3, other.text3),
      textDisabled: l(textDisabled, other.textDisabled),
      hairline: l(hairline, other.hairline),
      hairline2: l(hairline2, other.hairline2),
      accent: l(accent, other.accent),
      accentInk: l(accentInk, other.accentInk),
      onAccent: l(onAccent, other.onAccent),
      accent2: l(accent2, other.accent2),
      accentText: l(accentText, other.accentText),
      accentSoft: l(accentSoft, other.accentSoft),
      accentGlow: l(accentGlow, other.accentGlow),
      focus: l(focus, other.focus),
      onFocus: l(onFocus, other.onFocus),
      onFocus2: l(onFocus2, other.onFocus2),
      onFocusAccent: l(onFocusAccent, other.onFocusAccent),
      focusTrackOff: l(focusTrackOff, other.focusTrackOff),
      gold: l(gold, other.gold),
      goldInk: l(goldInk, other.goldInk),
      live: l(live, other.live),
      liveInk: l(liveInk, other.liveInk),
      error: l(error, other.error),
      errorText: l(errorText, other.errorText),
      errorInk: l(errorInk, other.errorInk),
      ok: l(ok, other.ok),
      scrim: l(scrim, other.scrim),
      scrimDialog: l(scrimDialog, other.scrimDialog),
      overVideo: l(overVideo, other.overVideo),
      controlOverVideo: l(controlOverVideo, other.controlOverVideo),
      pressed: l(pressed, other.pressed),
    );
  }
}

/// Contraste WCAG 2.x entre dos colores opacos.
double rensiContrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Pinta su contenido con la rampa OSCURA aunque el tema sea claro. Lo usan el
/// reproductor, sus capas y el receptor de casting.
class RensiDarkScope extends StatelessWidget {
  const RensiDarkScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final current = RensiColors.of(context);
    if (current.brightness == Brightness.dark) return child;
    final accent = RensiAccents.all.firstWhere(
      (a) => a.accent == current.accent,
      orElse: () => RensiAccents.terracotta,
    );
    // El tema ENTERO, no solo los tokens: iconos y widgets de Material sobre el
    // vídeo leen `colorScheme` e `iconTheme`.
    final dark = AppThemes.themeFor(Brightness.dark, accent: accent);
    return Theme(
      data: ResponsiveHelper.isTenFoot(context)
          ? AppThemes.applyTvOverrides(dark)
          : dark,
      child: child,
    );
  }
}

// ---------------------------------------------------------------------------
// Espaciado, radios, medidas
// ---------------------------------------------------------------------------

/// Escala de espaciado (base 4).
abstract final class RensiSpace {
  static const double s0 = 2;
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 24;
  static const double s6 = 32;
  static const double s7 = 48;
  static const double s8 = 64;
}

/// Radios de esquina, por papel.
abstract final class RensiRadius {
  static const double badge = 4;
  static const double image = 6;
  static const double control = 10;
  static const double container = 14;
  static const double sheetTop = 20;
  static const double full = 999;

  static const BorderRadius badgeAll = BorderRadius.all(Radius.circular(badge));
  static const BorderRadius imageAll = BorderRadius.all(Radius.circular(image));
  static const BorderRadius controlAll =
      BorderRadius.all(Radius.circular(control));
  static const BorderRadius containerAll =
      BorderRadius.all(Radius.circular(container));
  static const BorderRadius sheetTopOnly =
      BorderRadius.vertical(top: Radius.circular(sheetTop));
  static const BorderRadius fullAll = BorderRadius.all(Radius.circular(full));
}

/// Para qué superficie se dibuja. Decide medidas y tipografía.
enum RensiFormFactor {
  tv,
  phone,
  tablet;

  bool get isTv => this == RensiFormFactor.tv;

  /// TV = «se mira a 3 m y se maneja con mando» ([ResponsiveHelper.isTenFoot]),
  /// NO «es ancho»: un teléfono apaisado de 1010 dp no es una TV.
  static RensiFormFactor of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (ResponsiveHelper.isTelevisionDevice) return RensiFormFactor.tv;
    if (ResponsiveHelper.isTenFoot(context) && size.width >= 600) {
      return RensiFormFactor.tv;
    }
    return size.shortestSide >= 600
        ? RensiFormFactor.tablet
        : RensiFormFactor.phone;
  }
}

/// Medidas que cambian entre TV, móvil y tableta.
@immutable
class RensiMetrics {
  const RensiMetrics._({
    required this.formFactor,
    required this.marginH,
    required this.marginV,
    required this.cardGap,
    required this.sectionGap,
    required this.rowHeight,
    required this.rowHeightTall,
    required this.rowPadding,
    required this.containerPadding,
    required this.buttonHeight,
    required this.chipHeight,
    required this.minTarget,
    required this.iconSize,
    required this.posterWidth,
    required this.landscapeWidth,
  });

  final RensiFormFactor formFactor;

  /// Margen de pantalla. En TV es la zona segura: nada fuera de ella.
  final double marginH, marginV;

  /// Hueco visible entre tarjetas y entre secciones (carriles).
  final double cardGap, sectionGap;

  /// Alto de fila de una línea y de fila con ayuda.
  final double rowHeight, rowHeightTall;
  final double rowPadding, containerPadding;
  final double buttonHeight, chipHeight, minTarget, iconSize;

  /// Ancho de la IMAGEN en carril: póster 2:3 y tarjeta 16:9.
  final double posterWidth, landscapeWidth;

  double get posterHeight => posterWidth * 1.5;
  double get landscapeHeight => landscapeWidth * 9 / 16;

  EdgeInsets get screenPadding =>
      EdgeInsets.symmetric(horizontal: marginH, vertical: marginV);

  bool get isTv => formFactor.isTv;

  static RensiMetrics of(BuildContext context) =>
      forFactor(RensiFormFactor.of(context));

  static RensiMetrics forFactor(RensiFormFactor f) => switch (f) {
        RensiFormFactor.tv => tv,
        RensiFormFactor.phone => phone,
        RensiFormFactor.tablet => tablet,
      };

  static const RensiMetrics tv = RensiMetrics._(
    formFactor: RensiFormFactor.tv,
    marginH: 32,
    marginV: 24,
    cardGap: 13,
    sectionGap: 20,
    rowHeight: 44,
    rowHeightTall: 60,
    rowPadding: 12,
    containerPadding: 24,
    buttonHeight: 44,
    chipHeight: 32,
    minTarget: 40,
    iconSize: 20,
    posterWidth: 110,
    landscapeWidth: 200,
  );

  static const RensiMetrics phone = RensiMetrics._(
    formFactor: RensiFormFactor.phone,
    marginH: 16,
    marginV: 16,
    cardGap: 8,
    sectionGap: 24,
    rowHeight: 56,
    rowHeightTall: 72,
    rowPadding: 16,
    containerPadding: 16,
    buttonHeight: 48,
    chipHeight: 36,
    minTarget: 48,
    iconSize: 24,
    posterWidth: 112,
    landscapeWidth: 224,
  );

  static const RensiMetrics tablet = RensiMetrics._(
    formFactor: RensiFormFactor.tablet,
    marginH: 24,
    marginV: 24,
    cardGap: 12,
    sectionGap: 28,
    rowHeight: 56,
    rowHeightTall: 72,
    rowPadding: 16,
    containerPadding: 24,
    buttonHeight: 48,
    chipHeight: 36,
    minTarget: 48,
    iconSize: 24,
    posterWidth: 128,
    landscapeWidth: 256,
  );
}

/// Anchos de panel en TV.
abstract final class RensiPanelWidth {
  /// Margen del 5 % (48) + icono (24); el contenido deja su propio aire.
  static const double rail = 72;
  static const double railExpanded = 264;
  static const double categories = 224;
  static const double settingsIndex = 264;
  static const double settingsDetail = 560;
  static const double side = 360;
  static const double playerSelector = 320;
  static const double contextMenu = 216;
  static const double dialog = 440;
  static const double searchKeyboard = 260;

  /// Hoja inferior centrada en tableta.
  static const double tabletSheet = 560;
}

/// Orden de apilado, de abajo arriba. Sirve para ordenar un `Stack`.
enum RensiLayer { content, rail, scrim, sidePanel, dialog, toast }

/// Orden de apilado sobre vídeo.
enum RensiVideoLayer { video, subtitles, gradients, transport, selector, toast }

/// Sombras. En TV no hay NINGUNA: la jerarquía es tonal.
abstract final class RensiElevation {
  static const List<BoxShadow> none = [];

  /// Única sombra de la app: minirreproductor y minicontrol de casting (móvil).
  static const List<BoxShadow> mini = [
    BoxShadow(color: Color(0x66000000), offset: Offset(0, 8), blurRadius: 16),
  ];
}

// ---------------------------------------------------------------------------
// Movimiento
// ---------------------------------------------------------------------------

/// Duraciones y curvas. Solo se animan opacidad y traslación.
///
/// Pasa SIEMPRE las duraciones por [resolve]: devuelve cero si el usuario
/// redujo las animaciones (ajuste propio o del sistema).
abstract final class RensiMotion {
  static const Duration focus = Duration(milliseconds: 90);
  static const Duration fade = Duration(milliseconds: 140);
  static const Duration image = Duration(milliseconds: 120);
  static const Duration backdrop = Duration(milliseconds: 160);

  /// Espera antes de cambiar fondo y franja al mover el foco.
  static const Duration backdropDelay = Duration(milliseconds: 250);
  static const Duration panelIn = Duration(milliseconds: 200);
  static const Duration panelOut = Duration(milliseconds: 140);
  static const Duration panelInTouch = Duration(milliseconds: 240);
  static const Duration panelOutTouch = Duration(milliseconds: 180);
  static const Duration scroll = Duration(milliseconds: 160);
  static const Duration skeleton = Duration(milliseconds: 1200);

  /// OK mantenido este tiempo = pulsación larga (menú contextual).
  static const Duration longPress = Duration(milliseconds: 500);
  static const Duration toast = Duration(seconds: 4);
  static const Duration toastError = Duration(seconds: 6);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;

  static bool reduced(BuildContext context) =>
      RensiDisplay.instance.reduceMotion ||
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  static Duration resolve(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;
}
