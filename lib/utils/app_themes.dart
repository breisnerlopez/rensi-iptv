import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

// Los tokens viven en lib/design/; se reexportan para el código anterior.
export 'package:rensi_iptv/design/rensi_tokens.dart' show AccentSet, RensiColors;

class AppThemes {
  static const String _displayFont = 'Bricolage Grotesque';
  static const String _uiFont = 'Hanken Grotesk';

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

    final baseText = ThemeData(brightness: brightness).textTheme;
    final textTheme = baseText
        .apply(
          fontFamily: _uiFont,
          bodyColor: text,
          displayColor: text,
        )
        .copyWith(
          displayLarge: _display(57, FontWeight.w800, text),
          displayMedium: _display(45, FontWeight.w800, text),
          displaySmall: _display(36, FontWeight.w700, text),
          headlineLarge: _display(32, FontWeight.w700, text),
          headlineMedium: _display(28, FontWeight.w700, text),
          headlineSmall: _display(24, FontWeight.w700, text),
          titleLarge: _display(22, FontWeight.w700, text),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      fontFamily: _uiFont,
      textTheme: textTheme,
      extensions: [rensi],
      dividerColor: hairline,
      // Filled buttons carry text, so they need the darker accent: white on
      // accent.accent measures 3.9:1, below the 4.5:1 WCAG AA needs for normal text.
      // Icons and large shapes keep accent.accent (they only need 3:1).
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent.accentInk,
          foregroundColor: accent.onAccent,
          // Without these an explicit backgroundColor makes the disabled state
          // resolve to null, i.e. a transparent button instead of the grey one.
          disabledBackgroundColor: text.withValues(alpha: 0.12),
          disabledForegroundColor: text.withValues(alpha: 0.38),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: _display(22, FontWeight.w700, text),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface2,
        // Chip labels are normal-size text, so they need the AA-safe accent.
        selectedColor: accent.accentInk,
        side: BorderSide(color: hairline),
        labelStyle: TextStyle(color: text2, fontFamily: _uiFont),
        shape: const StadiumBorder(),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surface,
        selectedItemColor: accent.accent,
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
      dialogTheme: DialogThemeData(backgroundColor: surface),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface),
    );
  }

  static TextStyle _display(double size, FontWeight weight, Color color) {
    return TextStyle(
      fontFamily: _displayFont,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: -0.02 * size,
      color: color,
      height: 1.05,
    );
  }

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

  /// The one focus-ring colour for the whole product.
  ///
  /// Before this existed the app had five: white on cards, terracotta on text
  /// fields, terracotta on text/outlined buttons, #FFF5F0 on filled buttons
  /// (contrast 1.03:1 against their white fill — i.e. invisible) and a filled
  /// terracotta background on the nav rail. On a 10-foot UI the user navigates
  /// by tracking a single bright point; five dialects break that contract.
  /// El anillo de foco en claro es el acento (F4: parametrizado, se pasa el
  /// `colorScheme.primary` del tema activo). En oscuro es blanco (un único punto
  /// brillante en la UI de 10 pies).
  static Color focusRing(Brightness brightness, Color accent) =>
      brightness == Brightness.dark ? const Color(0xFFFFFFFF) : accent;

  /// Returns [base] augmented with TV-grade focus visuals: a strong accent
  /// ring + tinted overlay on every interactive Material widget. Applied
  /// from `MaterialApp.builder` only on large screens / Android TV.
  static ThemeData applyTvOverrides(ThemeData base) {
    final scheme = base.colorScheme;
    // Single source of truth, shared with FocusHighlight so the two can never
    // drift into different dialects.
    final ring = focusRing(base.brightness, scheme.primary);
    final focusOverlay = ring.withValues(alpha: 0.28);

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
      // Filled / elevated buttons paint a primary fill, so a primary ring
      // would be invisible on them — use onPrimary for contrast there.
      // MERGE, don't replace: `copyWith` swaps the whole theme, and rebuilding
      // it here silently threw away the base style's accessible background —
      // on TV the filled buttons fell back to colorScheme.primary at 3.81:1,
      // i.e. the contrast fix did not exist on the target platform.
      filledButtonTheme: FilledButtonThemeData(
        style: (base.filledButtonTheme.style ?? const ButtonStyle())
            .merge(_tvButtonStyle(scheme.onPrimary, focusOverlay)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: (base.elevatedButtonTheme.style ?? const ButtonStyle())
            .merge(_tvButtonStyle(scheme.onPrimary, focusOverlay)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _tvButtonStyle(ring, focusOverlay),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _tvButtonStyle(ring, focusOverlay),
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
      // their own strong D-pad focus ring. Match the FocusHighlight language:
      // white on dark, brand accent on light. (RensiChip is a custom Container,
      // it doesn't read chipTheme, so there's no double ring.)
      chipTheme: base.chipTheme.copyWith(
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            final ring = scheme.brightness == Brightness.dark
                ? const Color(0xFFFFFFFF)
                : scheme.primary;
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

  /// Overlay only. The ring belongs to [FocusHighlight]; painting one here too
  /// produced two concentric-ish rings with a dark gap between them, and on a
  /// StadiumBorder button the theme's rectangular radius did not even match the
  /// pill it was drawn around.
  static ButtonStyle _tvButtonStyle(Color ring, Color overlay) {
    return ButtonStyle(
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) return overlay;
        return null;
      }),
    );
  }
}
