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
    return forFactor(RensiFormFactor.of(context),
        languageCode: locale?.languageCode);
  }

  static RensiType forFactor(RensiFormFactor factor, {String? languageCode}) {
    final base = switch (factor) {
      RensiFormFactor.tv => tv,
      RensiFormFactor.phone => phone,
      RensiFormFactor.tablet => tablet,
    };
    // Bricolage solo cubre el alfabeto latino.
    return _systemTitles.contains(languageCode) ? base._withSystemTitles() : base;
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

  static TextStyle _display(double size, double line, int weight,
          {double tracking = 0}) =>
      TextStyle(
        fontFamily: RensiFonts.display,
        fontFamilyFallback: RensiFonts.fallback,
        fontSize: size,
        height: line / size,
        leadingDistribution: TextLeadingDistribution.even,
        letterSpacing: tracking * size,
        fontWeight: _weight(weight),
        fontVariations: rensiDisplayAxes(size, weight),
      );

  static TextStyle _ui(double size, double line, int weight,
          {double tracking = 0}) =>
      TextStyle(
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

extension RensiTextStyleX on TextStyle {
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

/// Pone el tamaño de texto CORRECTO bajo este punto, sin el antiguo escalado
/// global de TV (0,65): un `fontSize: 16` mide 16 dp.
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
          data: MediaQuery.of(context)
              .copyWith(textScaler: _resolve(context, inherited)),
          child: _RensiTextScaleApplied(child: child),
        );
      },
    );
  }

  static TextScaler _resolve(BuildContext context, TextScaler inherited) {
    if (!RensiFormFactor.of(context).isTv) {
      return inherited.clamp(minScaleFactor: 0.85, maxScaleFactor: 1.3);
    }
    // Menos de 1 en TV solo puede ser el antiguo escalado global: se anula.
    final system = inherited.scale(100) / 100;
    final factor =
        (system < 1 ? 1.0 : system) * RensiDisplay.instance.tvTextScale;
    return TextScaler.linear(factor.clamp(1.0, 1.3));
  }
}

class _RensiTextScaleApplied extends InheritedWidget {
  const _RensiTextScaleApplied({required super.child});

  static bool isIn(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_RensiTextScaleApplied>() != null;

  @override
  bool updateShouldNotify(_RensiTextScaleApplied oldWidget) => false;
}
