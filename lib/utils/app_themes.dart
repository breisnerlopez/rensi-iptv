import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

// Los tokens viven en lib/design/; se reexportan para el código anterior.
export 'package:rensi_iptv/design/rensi_tokens.dart' show AccentSet, RensiColors;

class AppThemes {
  // F4 — Acento personalizable por PRESETS curados. Cada preset es una tupla
  // pre-validada (test/utils/contrast_test.dart la verifica en las 3 rampas):
  //  - accent: iconos/bordes/rieles/formas (barra WCAG 3:1 sobre cada surface).
  //  - accentInk: relleno de botones/chips que llevan TEXTO (onAccent encima
  //    ≥4.5:1; el accent crudo daría ~3.8:1, insuficiente para texto normal).
  //  - onAccent: texto sobre accentInk.
  //  - accent2: secundario (degradados/detalles), no crítico para texto.
  // La mayoría de los usos de colorScheme.primary son iconos/bordes/fondos
  // (3:1). Los pocos que llevan TEXTO (CTA "guardar", selector de fuente) usan
  // rensi.accentInk como relleno (onAccent encima ≥4.5), NUNCA el accent crudo.
  static const AccentSet defaultAccent = RensiAccents.terracotta;
  static const List<AccentSet> accents = RensiAccents.all;

  static final ThemeData darkTheme = _build(Brightness.dark);
  static final ThemeData lightTheme = _build(Brightness.light);
  // AMOLED: the dark theme with pure-black background and near-black surfaces
  // (true black saves power on OLED and is a common request). Text tokens are
  // unchanged — light text on black is trivially above AA — so no accent/contrast
  // retune is involved. Built once, selected via ThemeProvider.amoled.
  static final ThemeData amoledTheme = _build(Brightness.dark, amoled: true);

  /// Fábrica pública parametrizada por acento (F4): reconstruye el tema al
  /// cambiar el preset elegido. `darkTheme`/`lightTheme`/`amoledTheme` siguen
  /// siendo el default (terracota) para quien no pasa acento.
  static ThemeData themeFor(Brightness brightness,
          {bool amoled = false, AccentSet accent = defaultAccent}) =>
      _build(brightness, amoled: amoled, accent: accent);

  static ThemeData _build(Brightness brightness,
      {bool amoled = false, AccentSet accent = defaultAccent}) {
    final isDark = brightness == Brightness.dark;

    final rensi = isDark
        ? RensiColors.dark(accent: accent, amoled: amoled)
        : RensiColors.light(accent: accent);
    final RensiColors(
      :bg,
      :surface,
      :surface2,
      :surface3,
      :text,
      :text2,
      :text3,
      :hairline,
      :hairline2,
    ) = rensi;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent.accent,
      onPrimary: accent.onAccent,
      primaryContainer: Color.alphaBlend(
        accent.accent.withValues(alpha: isDark ? 0.22 : 0.16),
        surface,
      ),
      onPrimaryContainer: text,
      secondary: accent.accent2,
      onSecondary: accent.onAccent,
      secondaryContainer: surface2,
      onSecondaryContainer: text,
      tertiary: rensi.gold,
      onTertiary: isDark ? const Color(0xFF1B1813) : rensi.surface,
      error: rensi.error,
      onError: Colors.white,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: text2,
      surfaceContainerLowest: bg,
      surfaceContainerLow: rensi.surfaceLow,
      surfaceContainer: surface,
      surfaceContainerHigh: surface2,
      surfaceContainerHighest: surface3,
      outline: hairline2,
      outlineVariant: hairline,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: text,
      onInverseSurface: bg,
      inversePrimary: accent.accent,
    );

    final textTheme = _textTheme(brightness, text);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      fontFamily: RensiFonts.ui,
      textTheme: textTheme,
      extensions: [rensi],
      dividerColor: hairline,
      // Filled buttons carry text, so they need the darker accent: white on
      // accent.accent measures 3.9:1, below the 4.5:1 WCAG AA needs for normal text.
      // Icons and large shapes keep accent.accent (they only need 3:1).
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: _controlShape,
          backgroundColor: accent.accentInk,
          foregroundColor: accent.onAccent,
          // Without these an explicit backgroundColor makes the disabled state
          // resolve to null, i.e. a transparent button instead of the grey one.
          disabledBackgroundColor: text.withValues(alpha: 0.12),
          disabledForegroundColor: text.withValues(alpha: 0.38),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: _controlShape,
          elevation: 0,
          backgroundColor: surface2,
          foregroundColor: text,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: _controlShape,
          foregroundColor: text,
          side: BorderSide(color: hairline2),
        ),
      ),
      // El acento crudo no es texto: `accentText` sí pasa AA en cada rampa.
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: _controlShape,
          foregroundColor: rensi.accentText,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: surface3,
        contentTextStyle: textTheme.bodyMedium,
        actionTextColor: rensi.accentText,
        shape: RoundedRectangleBorder(
          borderRadius: RensiRadius.controlAll,
          side: BorderSide(color: hairline2),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: text,
        unselectedLabelColor: text3,
        indicatorColor: accent.accent,
        dividerColor: hairline,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: RensiRadius.containerAll,
          side: BorderSide(color: hairline),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
            color: surface3, borderRadius: RensiRadius.controlAll),
        textStyle: textTheme.bodySmall,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: _display(22, 600, text),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
            borderRadius: RensiRadius.containerAll),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface2,
        // Chip labels are normal-size text, so they need the AA-safe accent.
        selectedColor: accent.accentInk,
        side: BorderSide(color: hairline),
        labelStyle: TextStyle(color: text2, fontFamily: RensiFonts.ui),
        shape: const StadiumBorder(),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surface,
        // El rótulo es texto: el acento crudo no llega a 4,5:1.
        selectedItemColor: rensi.accentText,
        unselectedItemColor: text3,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        // Smaller labels so all 5 tabs (incl. "Configuración") fit without
        // truncation on narrow phones.
        selectedLabelStyle: const TextStyle(fontSize: 11),
        unselectedLabelStyle: const TextStyle(fontSize: 11),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: accent.accent.withValues(alpha: 0.18),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent.accent,
        thumbColor: accent.accent,
        inactiveTrackColor: hairline2,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent.accent),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? accent.onAccent : text3,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? accent.accent : surface3,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        elevation: 0,
        barrierColor: rensi.scrimDialog,
        shape: RoundedRectangleBorder(
          borderRadius: RensiRadius.containerAll,
          side: BorderSide(color: hairline),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        elevation: 0,
        modalBarrierColor: rensi.scrim,
        dragHandleColor: surface3,
        shape: const RoundedRectangleBorder(
            borderRadius: RensiRadius.sheetTopOnly),
      ),
    );
  }

  /// Roles de Material con las fuentes de Rensi. SIN eje `wght`: todo `Text`
  /// hereda estos estilos, y un eje heredado gana al `fontWeight` que escriba
  /// cada pantalla (la negrita desaparece).
  static TextTheme _textTheme(Brightness brightness, Color text) {
    final m3 = ThemeData(brightness: brightness)
        .textTheme
        .apply(fontFamily: RensiFonts.ui, bodyColor: text, displayColor: text);
    TextStyle? ui(TextStyle? s, int w) =>
        s?.copyWith(
          fontWeight: FontWeight.values[w ~/ 100 - 1],
          fontFamilyFallback: RensiFonts.fallback,
        );
    return m3.copyWith(
      displayLarge: _display(57, 700, text),
      displayMedium: _display(45, 700, text),
      displaySmall: _display(36, 700, text),
      headlineLarge: _display(32, 700, text),
      headlineMedium: _display(28, 700, text),
      headlineSmall: _display(24, 700, text),
      titleLarge: _display(22, 600, text),
      titleMedium: ui(m3.titleMedium, 600),
      titleSmall: ui(m3.titleSmall, 600),
      bodyLarge: ui(m3.bodyLarge, 400),
      bodyMedium: ui(m3.bodyMedium, 400),
      bodySmall: ui(m3.bodySmall, 400),
      labelLarge: ui(m3.labelLarge, 600),
      labelMedium: ui(m3.labelMedium, 500),
      labelSmall: ui(m3.labelSmall, 500),
    );
  }

  static TextStyle _display(double size, int weight, Color color) => TextStyle(
        fontFamily: RensiFonts.display,
        fontFamilyFallback: RensiFonts.fallback,
        fontSize: size,
        fontWeight: FontWeight.values[weight ~/ 100 - 1],
        fontVariations: rensiDisplayAxes(size, weight).withoutWeight,
        letterSpacing: -0.02 * size,
        color: color,
        height: 1.1,
      );

  static const OutlinedBorder _controlShape =
      RoundedRectangleBorder(borderRadius: RensiRadius.controlAll);

  /// The type scale, in dp. Seven steps, no half points.
  ///
  /// The app renders 22 distinct sizes today — 9, 9.5, 10, 10.5, 11, 11.5, 12,
  /// 12.5, 13, 13.5, 14, 14.5, 15, 16, 18, 19, 20, 22, 24, 26, 36, 64 — against
  /// 22 uses of the textTheme. The half points are the signature of tuning by
  /// eye. Netflix's TV UI runs on six or seven steps; this is that ladder.
  ///
  /// [tvBodyMin] is the floor for anything a viewer is expected to READ at
  /// three metres. Below it text is decoration, and the rail labels sat at 10.
  static const double displaySize = 52;
  static const double h1Size = 36;
  static const double h2Size = 28;
  static const double h3Size = 22;
  static const double bodySize = 18;
  static const double bodySmallSize = 16;
  static const double labelSize = 14;
  // SYS-M2: token para micro-etiquetas (antes un `11.5` suelto en
  // save_to_list_button) — entero, sin medios-puntos, y snap a la escala.
  static const double microSize = 12;
  static const double tvBodyMin = 14;

  /// PUENTE para pantallas antiguas: lleva un tamaño de móvil al escalón de TV
  /// que cumple el mismo papel; en móvil lo deja igual. Lo nuevo usa `RensiType`.
  ///
  /// Mira la DISTANCIA ([ResponsiveHelper.isTenFoot]) y no el ancho: un teléfono
  /// apaisado de 1010 dp se lee a 30 cm.
  ///
  /// Bajo [RensiLegacyTextScaler] devuelve el tamaño «de autor» que ese puente
  /// convierte en el mismo escalón, así que el resultado en pantalla es igual en
  /// una pantalla antigua y dentro de un `RensiScreen`.
  static double tenFoot(BuildContext context, double phone) {
    if (!ResponsiveHelper.isTenFoot(context)) return phone;
    final legacy = RensiLegacyTextBridge.activeIn(context);
    final (double target, double authored) = switch (phone) {
      <= 10 => (11, 11),
      <= 11 => (12, 12),
      <= 13 => (13, 14),
      <= 15 => (14, 18),
      <= 17 => (16, 22),
      <= 20 => (18, 24),
      <= 26 => (22, 28),
      _ => (32, 52),
    };
    return legacy ? authored : target;
  }

  /// Single content gutter for the 10-foot UI. Five different left margins
  /// (16 / 24 / 72 / 120 / 128) across four screens was the most immediate
  /// visual tell that this was a phone layout stretched onto a TV.
  static const double _tvGutter = 48;

  /// El color del foco en toda la app: crema en oscuro. En claro (sin mando) es
  /// el acento, que se ve sobre superficies blancas.
  static Color focusRing(Brightness brightness, Color accent) =>
      brightness == Brightness.dark ? RensiColors.dark().focus : accent;

  /// Returns [base] augmented with TV-grade focus visuals: a strong accent
  /// ring + tinted overlay on every interactive Material widget. Applied
  /// from `MaterialApp.builder` only on large screens / Android TV.
  static ThemeData applyTvOverrides(ThemeData base) {
    final scheme = base.colorScheme;
    // Single source of truth, shared with FocusHighlight so the two can never
    // drift into different dialects.
    final ring = focusRing(base.brightness, scheme.primary);
    final focusOverlay = ring.withValues(alpha: 0.18);

    return base.copyWith(
      focusColor: focusOverlay,
      // AppBars kept Material's phone defaults: a 16dp titleSpacing puts the
      // title — and the back arrow — inside the 5% a TV crops. One theme entry
      // aligns every screen's header with the body gutter.
      appBarTheme: base.appBarTheme.copyWith(
        titleSpacing: _tvGutter,
        toolbarHeight: 72,
      ),
      // Only on a REAL television. `isDesktopOrTV` also covers tablets and
      // desktop (>=900dp), where the handles are still draggable — hiding them
      // there would leave an invisible-but-live control, which is worse than
      // the artefact it removes.
      textSelectionTheme: ResponsiveHelper.isTelevisionDevice
          ? base.textSelectionTheme
              .copyWith(selectionHandleColor: Colors.transparent)
          : base.textSelectionTheme,
      // Botones de Material (pantallas y diálogos antiguos): velo y anillo
      // crema, tengan el color que tengan. No llevan la PLACA porque muchos hijos fijan su color
      // de texto y quedarían claros sobre crema; para eso está `RensiButton`.
      // Se MEZCLA con el estilo base: sustituirlo tiraba el relleno accesible.
      filledButtonTheme: FilledButtonThemeData(
        style: _tvButtonStyle(focusOverlay, ring).merge(base.filledButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _tvButtonStyle(focusOverlay, ring).merge(base.elevatedButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _tvButtonStyle(focusOverlay, ring)
            .merge(base.outlinedButtonTheme.style)
            .copyWith(
              side: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.focused)
                      ? BorderSide(
                          color: ring, width: RensiFocusSpec.ringWidth)
                      : base.outlinedButtonTheme.style?.side?.resolve(states)),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _tvButtonStyle(focusOverlay, ring).merge(base.textButtonTheme.style),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) return focusOverlay;
            return null;
          }),
        ),
      ),
      listTileTheme: ListTileThemeData(
        selectedTileColor: ring.withValues(alpha: 0.18),
      ),
      // Real Material chips (ChoiceChip/FilterChip/… in search filters, genre
      // pickers, playback speed) are NOT wrapped in FocusHighlight, so they need
      // their own strong D-pad focus ring, same colour as FocusHighlight. (RensiChip is a custom Container,
      // it doesn't read chipTheme, so there's no double ring.)
      chipTheme: base.chipTheme.copyWith(
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return BorderSide(color: ring, width: 3);
          }
          return BorderSide(color: scheme.outlineVariant, width: 1);
        }),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: ring, width: 3),
          borderRadius: RensiRadius.controlAll,
        ),
        // Con error, el anillo de siempre Y el rojo por dentro: solo en rojo, el
        // campo enfocado no se distinguía de los demás que también fallan.
        focusedErrorBorder: _FocusedErrorBorder(
          ring: ring,
          borderSide: BorderSide(color: scheme.error, width: 5),
          borderRadius: RensiRadius.controlAll,
        ),
      ),
    );
  }

  static final _insideRing = (Expando<ThemeData>(), Expando<ThemeData>());

  /// El tema para lo que ya va dentro de un `FocusHighlight`: enfocado, ningún
  /// botón de Material pinta borde, ni el del foco ni el suyo de reposo. En TV
  /// ([tenFoot]) mide lo que se ve: el margen para el dedo separaba el anillo por
  /// arriba y por abajo.
  static ThemeData insideRing(ThemeData base, {required bool tenFoot}) {
    ButtonStyle ringless(ButtonStyle? style) =>
        (style ?? const ButtonStyle()).copyWith(
          side: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.focused)
                  ? BorderSide.none
                  : style?.side?.resolve(states)),
          tapTargetSize: tenFoot ? MaterialTapTargetSize.shrinkWrap : null,
        );
    return (tenFoot ? _insideRing.$1 : _insideRing.$2)[base] ??= base.copyWith(
      filledButtonTheme:
          FilledButtonThemeData(style: ringless(base.filledButtonTheme.style)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ringless(base.elevatedButtonTheme.style)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: ringless(base.outlinedButtonTheme.style)),
      textButtonTheme:
          TextButtonThemeData(style: ringless(base.textButtonTheme.style)),
    );
  }

  /// Sin el anillo, en un diálogo parecía enfocado el botón relleno.
  static ButtonStyle _tvButtonStyle(Color overlay, Color ring) => ButtonStyle(
        side: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused)
                ? BorderSide(color: ring, width: RensiFocusSpec.ringWidth)
                : null),
        overlayColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused) ? overlay : null),
      );
}

/// Borde de un campo con error que además tiene el foco: rojo por dentro y el
/// anillo de foco (3 dp) encima, en el sitio del borde normal.
class _FocusedErrorBorder extends OutlineInputBorder {
  const _FocusedErrorBorder({
    required this.ring,
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
  });

  final Color ring;

  @override
  _FocusedErrorBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) =>
      _FocusedErrorBorder(
        ring: ring,
        borderSide: borderSide ?? this.borderSide,
        borderRadius: borderRadius ?? this.borderRadius,
        gapPadding: gapPadding ?? this.gapPadding,
      );

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    void draw(BorderSide side) => OutlineInputBorder(
          borderSide: side,
          borderRadius: borderRadius,
          gapPadding: gapPadding,
        ).paint(canvas, rect,
            gapStart: gapStart,
            gapExtent: gapExtent,
            gapPercentage: gapPercentage,
            textDirection: textDirection);
    draw(borderSide);
    draw(BorderSide(color: ring, width: 3));
  }

  @override
  bool operator ==(Object other) =>
      other is _FocusedErrorBorder && other.ring == ring && super == other;

  @override
  int get hashCode => Object.hash(super.hashCode, ring);
}
