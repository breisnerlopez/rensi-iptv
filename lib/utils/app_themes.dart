import 'package:flutter/material.dart';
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
      onTertiary: const Color(0xFF1B1813),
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

  /// Roles de Material con las fuentes de Rensi. Cada peso fija también el eje
  /// `wght`: `fontWeight` solo produce una negrita sintética.
  static TextTheme _textTheme(Brightness brightness, Color text) {
    final m3 = ThemeData(brightness: brightness)
        .textTheme
        .apply(fontFamily: RensiFonts.ui, bodyColor: text, displayColor: text);
    TextStyle? ui(TextStyle? s, int w) =>
        s?.weight(w).copyWith(fontFamilyFallback: RensiFonts.fallback);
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
        fontVariations: rensiDisplayAxes(size, weight),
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

  /// Promotes a phone-tuned size onto the 10-foot scale, leaving phones alone.
  ///
  /// The legacy surfaces — the player overlay and the whole settings tab — are
  /// reachable on Android TV and were written at phone sizes: a sleep-timer
  /// countdown at 9dp, an "EN VIVO" badge at 12, a channel position indicator at
  /// 12. Those are correct on a handset held at 30 cm and unreadable on a panel
  /// at three metres.
  ///
  /// Raising them outright would bloat the phone; a blanket multiplier would
  /// just mint a new set of arbitrary numbers. So each phone size SNAPS to the
  /// step of the scale that carries the same role — caption becomes label,
  /// secondary becomes body-small — and there is one place to argue with the
  /// mapping instead of forty-six.
  static double tenFoot(BuildContext context, double phone) {
    // isTenFoot, not isDesktopOrTV: the latter also says yes to any 900dp
    // window, which includes a large phone in landscape — where the player
    // overlay lives, and where the viewer is still 30 cm away.
    if (!ResponsiveHelper.isTenFoot(context)) return phone;
    if (phone <= 11) return labelSize; // captions, badges, counters
    if (phone <= 13) return bodySmallSize; // secondary text
    // Everything below the body step lands ON it. Written as `< bodySize`
    // rather than `<= 16` so the mapping cannot dip: with a 16 cutoff, 16
    // promoted to 18 while 17 stayed 17, and a function that sometimes returns
    // LESS for a larger input silently inverts whatever hierarchy the caller
    // wrote. Nothing in lib/ passes 17 today, which is exactly why it would
    // have gone unnoticed.
    if (phone < bodySize) return bodySize; // primary text
    return phone; // already at or above the scale: leave it alone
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
      // Botones de Material (pantallas antiguas): velo crema + el anillo de
      // [FocusHighlight]. No llevan la PLACA porque muchos hijos fijan su color
      // de texto y quedarían claros sobre crema; para eso está `RensiButton`.
      // Se MEZCLA con el estilo base: sustituirlo tiraba el relleno accesible.
      filledButtonTheme: FilledButtonThemeData(
        style: _tvButtonStyle(focusOverlay).merge(base.filledButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _tvButtonStyle(focusOverlay).merge(base.elevatedButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _tvButtonStyle(focusOverlay).merge(base.outlinedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _tvButtonStyle(focusOverlay).merge(base.textButtonTheme.style),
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
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  static ButtonStyle _tvButtonStyle(Color overlay) => ButtonStyle(
        overlayColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused) ? overlay : null),
      );
}
