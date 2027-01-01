import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/design/design.dart' show RensiButton, RensiListRow, RensiSwitchMark;
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/drive/drive_passphrase.dart';
import 'package:rensi_iptv/screens/epg/epg_text_field.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/search/tmdb_key_screen.dart';
import 'package:rensi_iptv/screens/settings/opensubtitles_key_card.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

import '../integration/harness.dart';

// Todo campo de texto que se ve en una TV, solo con el mando: OK abre el
// teclado; al cerrarlo (ATRÁS, el propio sistema o «Hecho») el foco sigue en el
// campo, OK lo vuelve a abrir y ABAJO llega a un botón.

/// Archivos con campos que NO se ven en una TV, y por qué.
const _notOnTv = {
  'lib/screens/assistant/assistant_screen.dart':
      'campo del teléfono; en TV se dicta o se escribe con su diálogo',
  'lib/widgets/cast/cast_flow.dart': 'enviar es cosa del teléfono',
  'lib/widgets/cast/cast_remote_screen.dart': 'el teléfono como mando',
  'lib/screens/settings/settings_search.dart': 'Ajustes del teléfono',
  'lib/screens/detail/detail_match.dart': 'en TV usa TvKeyboard',
  'lib/redesign/live_redesign.dart': 'en TV usa TvKeyboard',
  'lib/screens/catalog/catalog_screen.dart': 'hoja de categorías del teléfono',
  'lib/screens/search/search_screen.dart':
      'en TV usa TvKeyboard; el del sistema tiene su prueba propia',
};

enum _Close { back, system, done }

bool get _keyboardOpen =>
    TestWidgetsFlutterBinding.instance.testTextInput.isVisible &&
    TestWidgetsFlutterBinding.instance.testTextInput.hasAnyClients;

Finder get _fields => find.byType(TvFieldTraversal);

/// En qué campo está el foco, o -1.
int _focusedField() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return -1;
  final all = _fields.evaluate().toList();
  var at = all.indexOf(context as Element);
  context.visitAncestorElements((e) {
    if (at < 0) at = all.indexOf(e);
    return at < 0;
  });
  return at;
}

bool _onButton() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (context == null || node is FocusScopeNode) return false;
  if (_focusedField() >= 0) return false;
  // Un interruptor no abre ningún campo: OK solo lo cambiaría.
  if (context.findAncestorWidgetOfExactType<RensiListRow>()?.trailing
      is RensiSwitchMark) {
    return false;
  }
  return context.findAncestorWidgetOfExactType<RensiButton>() != null ||
      context.findAncestorWidgetOfExactType<RensiListRow>() != null ||
      context.findAncestorWidgetOfExactType<InkWell>() != null ||
      context.widget is InkWell ||
      context.findAncestorStateOfType<State<ButtonStyleButton>>() != null;
}

Future<void> _closeKeyboard(WidgetTester tester, _Close how) async {
  switch (how) {
    case _Close.back:
      await tester.binding.handlePopRoute();
    case _Close.system:
      tester.view.viewInsets = const FakeViewPadding(bottom: 540);
      await tester.pump();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump(const Duration(milliseconds: 500));
    case _Close.done:
      await tester.testTextInput.receiveAction(TextInputAction.done);
  }
  await settle(tester);
}

typedef _Open = FutureOr<void> Function(BuildContext context);

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  Future<void> pumpTv(WidgetTester tester, Widget screen) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    await pumpScreen(tester, screen, size: null);
  }

  Widget page(Widget child) => Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(48),
          child: child,
        ),
      );

  Widget launcher(_Open open) => Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => open(context),
            child: const Text('abrir'),
          ),
        ),
      );

  final screens = <String, (Widget Function(), {bool opens})>{
    'Nombre de esta TV': (
      () => page(const CastSettingsSection()),
      opens: true,
    ),
    'ajuste de texto': (
      () => launcher((c) => askSettingText(c, title: 'Texto')),
      opens: true,
    ),
    'ajuste de dirección': (
      () => launcher((c) => askSettingText(c, title: 'Guía', url: true)),
      opens: true,
    ),
    'texto de Trakt': (
      () => launcher((c) => askTraktText(c, title: 'Código')),
      opens: true,
    ),
    'contraseña nueva de la copia': (
      () => launcher((c) => askNewBackupPassword(c, recommended: true)),
      opens: true,
    ),
    'contraseña de la copia': (
      () => launcher((c) => askBackupPassword(c)),
      opens: true,
    ),
    'dirección de la copia': (() => launcher(askBackupUrl), opens: true),
    'clave de cifrado de Drive': (
      () => launcher(askNewDrivePassphrase),
      opens: true,
    ),
    'clave de TMDb': (() => const TmdbKeyScreen(), opens: false),
    'bienvenida de TMDb': (
      () => TmdbOnboardingScreen(onDone: () {}),
      opens: false,
    ),
    'clave de OpenSubtitles': (
      () => page(const OpenSubtitlesKeyCard()),
      opens: true,
    ),
    'alta Xtream': (() => const NewXtreamCodePlaylistScreen(), opens: false),
    'alta M3U': (() => const NewM3uPlaylistScreen(), opens: false),
    'campos de la guía': (
      () => page(Column(children: [
            EpgTextField(
                controller: TextEditingController(),
                label: 'Buscar',
                autofocus: true),
            TextButton(onPressed: () {}, child: const Text('Seguir')),
          ])),
      opens: false,
    ),
  };

  for (final MapEntry(key: name, value: (build, :opens)) in screens.entries) {
    for (final how in _Close.values) {
      testWidgets('$name: cerrar el teclado (${how.name}) no atrapa el foco',
          (tester) async {
        Future<void> start() async {
          await tester.pumpWidget(const SizedBox());
          await pumpTv(
              tester,
              ChangeNotifierProvider(
                  create: (_) => PlaylistController(), child: build()));
          if (opens) {
            for (var i = 0; i < 3 && _onButton() == false; i++) {
              await down(tester);
            }
            await ok(tester);
            // Una pregunta antes del campo: se acepta.
            if (_fields.evaluate().isEmpty) await ok(tester);
          }
          await settle(tester);
          expect(_keyboardOpen, isFalse, reason: 'el teclado espera a OK');
        }

        await start();
        final count = _fields.evaluate().length;
        expect(count, greaterThan(0));
        for (var field = 0; field < count; field++) {
          if (field > 0) await start();
          for (var i = 0; i < 12 && _focusedField() != field; i++) {
            await down(tester);
          }
          expect(_focusedField(), field, reason: 'ABAJO llega al campo $field');

          for (var time = 0; time < 2; time++) {
            await ok(tester);
            expect(_keyboardOpen, isTrue,
                reason: 'OK abre el teclado (campo $field, vez ${time + 1})');
            await _closeKeyboard(tester, how);
            // «Hecho» puede aceptar y cerrar, o pasar al campo siguiente.
            if (how == _Close.done && _focusedField() != field) break;
            expect(_focusedField(), field, reason: 'el foco sigue en el campo');
            expect(_keyboardOpen, isFalse);
          }
          if (_fields.evaluate().isEmpty) continue; // aceptado y cerrado
          for (var i = 0; i < 12 && !_onButton(); i++) {
            await down(tester);
          }
          expect(_onButton(), isTrue,
              reason: 'del campo $field no se llega a ningún botón');
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });
    }
  }

  testWidgets('el anillo no pisa el nombre de la TV ni su contador',
      (tester) async {
    await pumpTv(tester, page(const CastSettingsSection()));
    await tester.pump();
    for (var i = 0; i < 3 && !_onButton(); i++) {
      await down(tester);
    }
    await ok(tester);
    await settle(tester);
    final ring = tester.getRect(find
        .ancestor(
            of: find.byType(TextField),
            matching: find.byWidgetPredicate((w) =>
                w is DecoratedBox &&
                w.position == DecorationPosition.foreground &&
                w.decoration is ShapeDecoration))
        .first);
    final text = tester.getRect(find.byType(EditableText));
    final counter = tester.getRect(find.textContaining('/40'));
    expect(text.left - ring.left, greaterThanOrEqualTo(6));
    expect(ring.right - counter.right, greaterThanOrEqualTo(6));
    expect(ring.bottom - counter.bottom, greaterThanOrEqualTo(3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  test('ningún campo de TV va sin TvFieldTraversal', () {
    final bare = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (_notOnTv.containsKey(f.path)) continue;
      final lines = f.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        if (!RegExp(r'(?<![\w.])(TextField|TextFormField)\(').hasMatch(line)) {
          continue;
        }
        final before = lines.sublist(i < 6 ? 0 : i - 6, i + 1).join('\n');
        if (before.contains('TvFieldTraversal') ||
            before.contains('(context, field) =>')) {
          continue;
        }
        bare.add('${f.path}:${i + 1}');
      }
    }
    // El PIN nuevo: en TV se escribe en `_TvNewPinDialog`.
    bare.removeWhere((b) => b.startsWith('lib/widgets/parental_pin_dialog.dart'));
    // El enlace de Drive: en TV se manda desde el teléfono con un QR.
    bare.removeWhere((b) => b.startsWith('lib/screens/drive/drive_link_screen'));
    expect(bare, isEmpty,
        reason: 'envuélvelo en TvFieldTraversal, o añádelo a _notOnTv');
  });
}
