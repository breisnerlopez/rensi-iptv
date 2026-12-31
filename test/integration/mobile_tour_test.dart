// Recorrido de TODAS las pantallas de la app en teléfono y tableta: caben, se
// desplazan hasta el final y, con el teclado abierto, el campo que se escribe se
// ve. `mobile_sections_test` cubre las cinco secciones del armazón.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/downloads/download_settings.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_sources_screen.dart';
import 'package:rensi_iptv/screens/help/help_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/search/search_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/design/design.dart';

import 'harness.dart';
import 'seed.dart';

const _sizes = {
  '360x800': Size(360, 800),
  '412x915': Size(412, 915),
  '800x1280': Size(800, 1280),
  '800x360': Size(800, 360),
  '915x412': Size(915, 412),
  '1280x800': Size(1280, 800),
};

final Map<String, Widget Function()> _screens = {
  'bienvenida': () => const WelcomeScreen(),
  'tipo-lista': () => const PlaylistTypeScreen(),
  'alta-m3u': () => const NewM3uPlaylistScreen(),
  'alta-xtream': () => const NewXtreamCodePlaylistScreen(),
  'listas': () => const PlaylistScreen(),
  'tmdb': () => TmdbOnboardingScreen(onDone: () {}),
  'busqueda': () => SearchScreen(onOpen: (_) {}, initialQuery: 'a'),
  'ajustes': () => const SettingsScreen(),
  'descargas': () => const DownloadsScreen(),
  'descargas-ajustes': () => Builder(
    builder: (context) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => showDownloadSettings(context),
      );
      return const Scaffold();
    },
  ),
  'copia': () => const BackupScreen(),
  'restaurar': () => const RestoreScreen(),
  'guia-fuentes': () => EpgSourcesScreen(service: EpgRefreshService(harnessDb)),
  'ayuda': () => const HelpScreen(),
  'acerca': () => const AboutScreen(),
  'diagnostico': () => const DiagnosticsScreen(),
};

/// Deja contestar a la base y a los archivos, que van en tiempo real.
Future<void> _calm(WidgetTester t, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await t.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _open(
  WidgetTester t,
  Widget screen,
  Size size, {
  Locale locale = const Locale('es'),
  double text = 1,
}) async {
  t.view
    ..devicePixelRatio = 2
    ..physicalSize = size * 2
    // Barra de estado y barra de gestos, como en un teléfono de verdad.
    ..padding = const FakeViewPadding(top: 64, bottom: 48)
    ..viewPadding = const FakeViewPadding(top: 64, bottom: 48);
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await pumpScreen(t, screen, size: null, locale: locale);
  await _calm(t);
  for (var i = 0; i < 40; i++) {
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    await _calm(t, 2);
  }
}

Finder get _vertical => find.byWidgetPredicate(
  (w) =>
      w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical,
);

/// Hasta el final de la lista más grande de la pantalla.
Future<void> _toEnd(WidgetTester t, String where) async {
  for (var i = 0; i < 25; i++) {
    final all = _vertical.evaluate().toList();
    if (all.isEmpty) return;
    double area(Element e) {
      final s = (e.renderObject! as RenderBox).size;
      return s.width * s.height;
    }

    all.sort((a, b) => area(b).compareTo(area(a)));
    final p = t
        .state<ScrollableState>(find.byWidget(all.first.widget).first)
        .position;
    if (!p.hasContentDimensions || p.pixels >= p.maxScrollExtent - 1) return;
    p.jumpTo(
      (p.pixels + p.viewportDimension * 0.8).clamp(0, p.maxScrollExtent),
    );
    await t.pump(const Duration(milliseconds: 60));
    expect(t.takeException(), isNull, reason: '$where, al bajar');
  }
}

/// Textos de una fila de lista cortados con «…». Al tacto no hay marquesina que
/// los descubra: tienen que caber.
Set<String> cutRows(WidgetTester t) => {
  for (final e
      in find
          .descendant(
            of: find.byType(RensiListRow),
            matching: find.byType(RichText),
          )
          .evaluate())
    if (e.renderObject case final RenderParagraph p
        when p.hasSize && p.didExceedMaxLines)
      p.text.toPlainText(),
};

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness(tv: false));
  tearDown(tearDownHarness);

  for (final MapEntry(key: name, value: size) in _sizes.entries) {
    for (final MapEntry(key: screen, value: build) in _screens.entries) {
      testWidgets('$name · $screen', (t) async {
        await t.runAsync(
          () async =>
              AppState.currentPlaylist = await seedXtreamHome(harnessDb),
        );
        await _open(t, build(), size);
        expect(t.takeException(), isNull);
        await shot(t, 'recorrido/${screen}_$name.png');
        final cut = cutRows(t);
        await _toEnd(t, '$name $screen');
        await shot(t, 'recorrido/${screen}_${name}_fin.png');
        cut.addAll(cutRows(t));
        expect(cut, isEmpty, reason: 'cortado');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 40));
      });
    }
  }

  for (final (locale, text) in const [('de', 1.3), ('ru', 1.3), ('ar', 1.0)]) {
    testWidgets('360x640 en $locale con letra ×$text', (t) async {
      await t.runAsync(
        () async => AppState.currentPlaylist = await seedXtreamHome(harnessDb),
      );
      for (final MapEntry(key: screen, value: build) in _screens.entries) {
        await _open(
          t,
          KeyedSubtree(key: ValueKey(screen), child: build()),
          const Size(360, 640),
          locale: Locale(locale),
          text: text,
        );
        expect(t.takeException(), isNull, reason: screen);
        await _toEnd(t, '$locale $screen');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 40));
      }
    });
  }

  for (final MapEntry(key: name, value: size) in _sizes.entries) {
    for (final screen in const ['alta-m3u', 'alta-xtream', 'tmdb']) {
      testWidgets('$name · $screen: el teclado no tapa lo que se escribe', (
        t,
      ) async {
        await _open(t, _screens[screen]!(), size);
        final keyboard = size.height * 0.42;
        final n = find.byType(EditableText).evaluate().length;
        expect(n, greaterThan(0));
        for (var i = 0; i < n; i++) {
          final field = find.byType(EditableText).at(i);
          await t.ensureVisible(field);
          await _calm(t, 2);
          await t.showKeyboard(field);
          t.view
            ..viewInsets = FakeViewPadding(bottom: keyboard * 2)
            ..padding = const FakeViewPadding(top: 64);
          await _calm(t, 5);
          expect(t.takeException(), isNull, reason: 'campo $i');
          final r = t.getRect(field);
          expect(
            r.top >= 32 && r.bottom <= size.height - keyboard,
            isTrue,
            reason:
                'campo $i en $r con el teclado en '
                '${size.height - keyboard}',
          );
          if (i == n - 1)
            await shot(t, 'recorrido/${screen}_${name}_teclado.png');
          t.view
            ..viewInsets = FakeViewPadding.zero
            ..padding = const FakeViewPadding(top: 64, bottom: 48);
          await _calm(t, 2);
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 40));
      });
    }
  }

  testWidgets(
    'Ajustes en teléfono: cada sección en una columna, en todos los anchos',
    (t) async {
      await t.runAsync(
        () async => AppState.currentPlaylist = await seedXtreamHome(harnessDb),
      );
      for (final MapEntry(key: name, value: size) in _sizes.entries) {
        for (final c in SettingsCategory.values) {
          await _open(
            t,
            KeyedSubtree(
              key: ValueKey('$name$c'),
              child: SettingsScreen(initial: c),
            ),
            size,
          );
          expect(t.takeException(), isNull, reason: '$name ${c.name}');
          // Sin mando no se habla de sus teclas.
          expect(find.textContaining('IZQUIERDA y DERECHA'), findsNothing);
          await shot(t, 'recorrido/ajustes-${c.name}_$name.png');
          final cut = cutRows(t);
          await _toEnd(t, '$name ${c.name}');
          cut.addAll(cutRows(t));
          expect(cut, isEmpty, reason: 'cortado');
        }
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 40));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
