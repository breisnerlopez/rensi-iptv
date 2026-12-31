// Tipografía de Rensi: DOS escalas explícitas (TV y móvil, con un retoque para
// tableta) y ningún multiplicador oculto.
//
//   final t = RensiType.of(context);
//   Text(nombre, style: t.display)
//
// Los estilos no llevan color: lo pone el entorno (`RensiTone`, o
// `RensiColors`). Para cambiar el grosor usa `estilo.weight(700)`.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Familias tipográficas empaquetadas.
abstract final class RensiFonts {
  /// Solo nombres de obras y de pantallas, ≥ 20 dp. Nunca números vivos.
  static const String display = 'Bricolage Grotesque';

  /// Todo lo demás. Sus cifras son tabulares.
  static const String ui = 'Hanken Grotesk';
  static const List<String> fallback = ['Noto Sans', 'sans-serif'];
}

/// La escala tipográfica de una superficie.
@immutable
class RensiType {
  const RensiType._({
    required this.display,
    required this.title,
    required this.heading,
    required this.bodyLarge,
    required this.body,
    required this.bodyStrong,
    required this.label,
    required this.caption,
    required this.badge,
  });

  /// Título de ficha y de franja de contexto. TV 32/36, máx. 2 líneas.
  final TextStyle display;

  /// Pantalla, panel, diálogo, estado vacío, título sobre vídeo. TV 22/28.
  final TextStyle title;

  /// Cabecera de carril, tecla, reloj. TV 18/24.
  final TextStyle heading;

  /// Sinopsis, cuerpo de diálogo, botón, raíl expandido. TV 16/22.
  final TextStyle bodyLarge;

  /// Filas, nombres, celdas de guía. TV 14/20.
  final TextStyle body;

  /// `body` marcado: enfocado, seleccionado, número de episodio. TV 14/20.
  final TextStyle bodyStrong;

  /// Rótulo de póster, metadatos, valor de ajuste, tiempos. TV 13/18.
  /// Es el SUELO de cualquier texto necesario en TV.
  final TextStyle label;

  /// Ayuda y sobretítulo; nunca único portador de un dato. TV 12/16.
  final TextStyle caption;

  /// Insignias. Escribe el texto en mayúsculas. TV 11/14.
  final TextStyle badge;

  /// Todos, con su nombre (galería y tests).
  Map<String, TextStyle> get all => {
    'display': display,
    'title': title,
    'heading': heading,
    'bodyLarge': bodyLarge,
    'body': body,
    'bodyStrong': bodyStrong,
    'label': label,
    'caption': caption,
    'badge': badge,
  };

  static RensiType of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    return forFactor(
      RensiFormFactor.of(context),
      languageCode: locale?.languageCode,
    );
  }

  static RensiType forFactor(RensiFormFactor factor, {String? languageCode}) {
    final base = switch (factor) {
      RensiFormFactor.tv => tv,
      RensiFormFactor.phone => phone,
      RensiFormFactor.tablet => tablet,
    };
    // Bricolage solo cubre el alfabeto latino.
    return _systemTitles.contains(languageCode)
        ? base._withSystemTitles()
        : base;
  }

  static const Set<String> _systemTitles = {'ru', 'ar', 'hi', 'zh'};

  static final RensiType tv = RensiType._(
    display: _display(32, 36, 700, tracking: -0.02),
    title: _display(22, 28, 600, tracking: -0.01),
    heading: _ui(18, 24, 600),
    bodyLarge: _ui(16, 22, 500),
    body: _ui(14, 20, 500),
    bodyStrong: _ui(14, 20, 700),
    label: _ui(13, 18, 500),
    caption: _ui(12, 16, 500, tracking: 0.01),
    badge: _ui(11, 14, 700, tracking: 0.06),
  );

  static final RensiType phone = RensiType._(
    display: _display(28, 32, 700, tracking: -0.02),
    title: _display(22, 28, 600, tracking: -0.01),
    heading: _ui(17, 22, 600),
    bodyLarge: _ui(16, 24, 400),
    body: _ui(14, 20, 400),
    bodyStrong: _ui(14, 20, 600),
    label: _ui(13, 18, 500),
    caption: _ui(12, 16, 400),
    badge: _ui(10, 12, 700, tracking: 0.06),
  );

  static final RensiType tablet = RensiType._(
    display: _display(34, 40, 700, tracking: -0.02),
    title: _display(24, 30, 600, tracking: -0.01),
    heading: phone.heading,
    bodyLarge: phone.bodyLarge,
    body: phone.body,
    bodyStrong: phone.bodyStrong,
    label: phone.label,
    caption: phone.caption,
    badge: phone.badge,
  );

  RensiType _withSystemTitles() {
    TextStyle system(TextStyle s) => TextStyle(
      inherit: s.inherit,
      fontSize: s.fontSize,
      height: s.height,
      leadingDistribution: s.leadingDistribution,
      fontWeight: FontWeight.w700,
      fontFamily: RensiFonts.fallback.last,
      fontFamilyFallback: RensiFonts.fallback,
    );
    return RensiType._(
      display: system(display),
      title: system(title),
      heading: heading,
      bodyLarge: bodyLarge,
      body: body,
      bodyStrong: bodyStrong,
      label: label,
      caption: caption,
      badge: badge,
    );
  }

  static TextStyle _display(
    double size,
    double line,
    int weight, {
    double tracking = 0,
  }) => TextStyle(
    fontFamily: RensiFonts.display,
    fontFamilyFallback: RensiFonts.fallback,
    fontSize: size,
    height: line / size,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: tracking * size,
    fontWeight: _weight(weight),
    fontVariations: rensiDisplayAxes(size, weight),
  );

  static TextStyle _ui(
    double size,
    double line,
    int weight, {
    double tracking = 0,
  }) => TextStyle(
    fontFamily: RensiFonts.ui,
    fontFamilyFallback: RensiFonts.fallback,
    fontSize: size,
    height: line / size,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: tracking * size,
    fontWeight: _weight(weight),
    fontVariations: [FontVariation('wght', weight.toDouble())],
  );
}

FontWeight _weight(int w) => FontWeight.values[(w ~/ 100 - 1).clamp(0, 8)];

/// Ejes variables de Bricolage para [size]. Sin `opsz` la fuente se pinta
/// siempre con el corte óptico de 96, demasiado apretado para 22 dp.
List<FontVariation> rensiDisplayAxes(double size, int weight) => [
  FontVariation('opsz', size.clamp(12, 96).toDouble()),
  const FontVariation('wdth', 100),
  FontVariation('wght', weight.toDouble()),
];

extension RensiFontAxesX on List<FontVariation> {
  /// Los mismos ejes sin `wght`, para estilos que otros HEREDAN: el eje heredado
  /// ganaría al `fontWeight` de quien los hereda.
  List<FontVariation> get withoutWeight => [
    for (final v in this)
      if (v.axis != 'wght') v,
  ];
}

extension RensiTextStyleX on TextStyle {
  /// Este estilo para un `DefaultTextStyle` (ver [RensiFontAxesX.withoutWeight]).
  TextStyle get heritable => copyWith(
    fontVariations: (fontVariations ?? const <FontVariation>[]).withoutWeight,
  );


  /// Cambia el grosor en los dos sitios que importan: `fontWeight` y el eje
  /// `wght` de la fuente variable (cambiar solo el primero no basta).
  TextStyle weight(int w) => copyWith(
    fontWeight: _weight(w),
    fontVariations: [
      for (final v in fontVariations ?? const <FontVariation>[])
        if (v.axis != 'wght') v,
      FontVariation('wght', w.toDouble()),
    ],
  );
}

/// Pone el tamaño de texto CORRECTO bajo este punto, sin el puente de las
/// pantallas antiguas ([RensiLegacyTextScaler]): un `fontSize: 16` mide 16 dp.
///
/// Aplica encima lo que eligió el usuario: en TV, sistema × «Tamaño del texto»,
/// entre 1,0 y 1,3; en móvil, el tamaño del sistema entre 0,85 y 1,3.
///
/// Toda pantalla, diálogo u hoja NUEVA debe ir dentro (lo más cómodo es
/// [RensiScreen], que ya lo incluye). Se puede anidar: solo actúa el de fuera.
class RensiTextScale extends StatelessWidget {
  const RensiTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (_RensiTextScaleApplied.isIn(context)) return child;
    return ListenableBuilder(
      listenable: RensiDisplay.instance,
      builder: (context, _) {
        final inherited = MediaQuery.textScalerOf(context);
        return MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: _resolve(context, inherited)),
          child: _RensiTextScaleApplied(child: child),
        );
      },
    );
  }

  static TextScaler _resolve(BuildContext context, TextScaler inherited) {
    if (inherited is RensiLegacyTextScaler) {
      return TextScaler.linear(inherited.userFactor);
    }
    if (!RensiFormFactor.of(context).isTv) {
      return inherited.clamp(minScaleFactor: 0.85, maxScaleFactor: 1.3);
    }
    return TextScaler.linear(rensiTvUserTextFactor(inherited));
  }
}

/// Lo que el usuario eligió para el texto en TV: sistema × ajuste propio,
/// entre 1,0 y 1,3.
double rensiTvUserTextFactor(TextScaler system) {
  final s = system.scale(100) / 100;
  return ((s < 1 ? 1.0 : s) * RensiDisplay.instance.tvTextScale).clamp(
    1.0,
    1.3,
  );
}

/// PUENTE para las pantallas de TV anteriores al sistema de diseño.
///
/// Escribieron sus tamaños para un lienzo mayor (52, 36, 28, 22, 18, 16, 14) y
/// un multiplicador global de 0,65 los dejaba en 9–12 dp, ilegibles a 3 m. En
/// vez de multiplicar, cada tamaño cae en el escalón de [RensiType.tv] que
/// cumple el mismo papel, y nada necesario baja de 13. Es monótono: conserva la
/// jerarquía que escribió cada pantalla.
///
/// Las pantallas nuevas no lo notan: [RensiTextScale] lo sustituye por el
/// factor del usuario.
@immutable
class RensiLegacyTextScaler extends TextScaler {
  const RensiLegacyTextScaler({this.userFactor = 1});

  final double userFactor;

  static double step(double authored) {
    if (authored < 6) return authored; // medidas sueltas, no texto
    if (authored <= 11) return 11;
    if (authored <= 12) return 12;
    if (authored <= 17) return 13;
    if (authored <= 19) return 14;
    if (authored <= 22) return 16;
    if (authored <= 27) return 18;
    if (authored <= 36) return 22;
    if (authored <= 52) return 32;
    return authored * 32 / 52;
  }

  @override
  double scale(double fontSize) => step(fontSize) * userFactor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is RensiLegacyTextScaler && other.userFactor == userFactor;

  @override
  int get hashCode => userFactor.hashCode;
}

/// Aplica [RensiLegacyTextScaler] bajo `MaterialApp.builder` en TV; en teléfono
/// y tableta manda el tamaño de texto del sistema, sin límites. Cuando
/// todas las pantallas usen `RensiScreen`, se cambia por [RensiTextScale].
class RensiLegacyTextBridge extends StatelessWidget {
  const RensiLegacyTextBridge({super.key, required this.child});

  final Widget child;

  /// ¿El texto de aquí abajo pasa por el puente?
  static bool activeIn(BuildContext context) =>
      MediaQuery.maybeTextScalerOf(context) is RensiLegacyTextScaler;

  @override
  Widget build(BuildContext context) {
    if (!ResponsiveHelper.isTenFoot(context)) return child;
    return ListenableBuilder(
      listenable: RensiDisplay.instance,
      builder: (context, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: RensiLegacyTextScaler(
            userFactor: rensiTvUserTextFactor(MediaQuery.textScalerOf(context)),
          ),
        ),
        child: child,
      ),
    );
  }
}

class _RensiTextScaleApplied extends InheritedWidget {
  const _RensiTextScaleApplied({required super.child});

  static bool isIn(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_RensiTextScaleApplied>() != null;

  @override
  bool updateShouldNotify(_RensiTextScaleApplied oldWidget) => false;
}
