// Las marcas de «solo en la TV» y de «panel que sí se recorre desde fuera»,
// con las pantallas de VERDAD: lo que decide el registro (`TvOnlyPrompts`)
// cuando están puestas. Cómo contestan las órdenes a ese registro está en
// `test/services/commands/areas/companion_commands_test.dart`.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/settings/tv/tv_settings_screen.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';

import '../settings/settings_harness.dart';

NavigatorState navOf(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// Lo que contestaría una tecla de fuera ahora mismo (true = `busy`).
bool keyBlocked(WidgetTester tester, {bool back = false}) =>
    TvOnlyPrompts.blocksKey(back: back);

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    TvOnlyPrompts.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    await tearDownHarness();
  });

  /// La comprobación de la app («hay algo emergente encima»), con el
  /// navegador de la prueba.
  void watchPopups(WidgetTester tester) =>
      TvOnlyPrompts.checks.add(() => tvDialogOnTop(navOf(tester)));

  group('pantallas que solo se manejan delante de la TV', () {
    testWidgets('alta de una lista: teclas no, «atrás» sí, escribir sí',
        (tester) async {
      await pumpTv(tester, const PlaylistTypeScreen());
      watchPopups(tester);
      expect(TvOnlyPrompts.reasons, ['listas:alta']);
      expect(keyBlocked(tester), isTrue);
      expect(keyBlocked(tester, back: true), isFalse);
      expect(TvOnlyPrompts.blocksText, isFalse);
      expect(TvOnlyPrompts.active, isTrue, reason: 'ni enviar ni abrir fichas');
      await tester.pumpWidget(const SizedBox());
      expect(TvOnlyPrompts.reasons, isEmpty, reason: 'al salir se suelta');
    });

    for (final type in [PlaylistType.xtream, PlaylistType.m3u]) {
      testWidgets('editar una lista (${type.name})', (tester) async {
        final list = Playlist(
          id: 'lista',
          name: 'Mi lista',
          type: type,
          url: 'http://lista.example/get.php',
          username: type == PlaylistType.xtream ? 'u' : null,
          password: type == PlaylistType.xtream ? 'p' : null,
          createdAt: DateTime(2026),
        );
        await pumpTv(tester, playlistEditor(list));
        watchPopups(tester);
        expect(TvOnlyPrompts.reasons, ['listas:editar']);
        expect(keyBlocked(tester), isTrue);
        expect(keyBlocked(tester, back: true), isFalse);
        expect(TvOnlyPrompts.blocksText, isFalse);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        expect(TvOnlyPrompts.reasons, isEmpty);
      });
    }

    final loc = lookupAppLocalizations(const Locale('es'));
    for (final category in tvOnlySettings) {
      testWidgets('Ajustes › ${category.title(loc)}: con el foco dentro',
          (tester) async {
        await seedSource(tester);
        await pumpTv(tester, const SettingsScreen());
        watchPopups(tester);
        // En el índice, pasando por encima del apartado: aún se recorre.
        await up(tester, times: 14);
        await downTo(tester, category.title(loc));
        expect(TvOnlyPrompts.active, isFalse,
            reason: 'pasar por el índice no atrapa');
        await right(tester);
        expect(TvOnlyPrompts.reasons, ['ajustes:${category.name}']);
        expect(keyBlocked(tester), isTrue);
        expect(keyBlocked(tester, back: true), isFalse);
        expect(TvOnlyPrompts.blocksText, isTrue,
            reason: 'aquí tampoco se escribe desde fuera');
        // De vuelta al índice se suelta.
        await left(tester);
        expect(TvOnlyPrompts.active, isFalse);
      });
    }

    testWidgets('un apartado corriente de Ajustes sí se recorre',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      watchPopups(tester);
      await enterSection(tester, SettingsCategory.playback.title(loc));
      expect(TvOnlyPrompts.active, isFalse);
    });

    testWidgets('marca con foco: sigue contando mientras hay algo abierto '
        'encima (un selector), y se suelta al volver', (tester) async {
      final inside = FocusNode(), outside = FocusNode();
      addTearDown(inside.dispose);
      addTearDown(outside.dispose);
      await pumpScreen(
          tester,
          Scaffold(
            body: Column(children: [
              TextButton(
                  focusNode: outside,
                  onPressed: () {},
                  child: const Text('fuera')),
              TvOnlyScreen(
                reason: 'parental',
                whileFocused: true,
                child: TextButton(
                    focusNode: inside,
                    onPressed: () {},
                    child: const Text('dentro')),
              ),
            ]),
          ));
      outside.requestFocus();
      await tester.pump();
      expect(TvOnlyPrompts.active, isFalse);
      inside.requestFocus();
      await tester.pump();
      expect(TvOnlyPrompts.reasons, ['parental']);
      // Quien está delante abre un selector (de los que sí se recorren).
      final context = tester.element(find.text('dentro'));
      unawaited(remoteNavigable(
          context,
          () => showRensiChoice<int>(context,
              title: 'Pedir el PIN',
              options: const [(1, 'Siempre'), (2, 'Nunca')],
              current: 1)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(TvOnlyPrompts.reasons, ['parental'],
          reason: 'el selector de un apartado solo-TV no se maneja desde fuera');
      navOf(tester).pop();
      await tester.pump(const Duration(milliseconds: 600));
      expect(TvOnlyPrompts.reasons, ['parental']);
      outside.requestFocus();
      await tester.pump();
      expect(TvOnlyPrompts.active, isFalse);
    });
  });

  group('ventanas emergentes', () {
    late BuildContext context;
    Future<void> home(WidgetTester tester) async {
      await pumpScreen(tester, Builder(builder: (c) {
        context = c;
        return const Scaffold(body: Text('inicio'));
      }));
      watchPopups(tester);
    }

    Future<void> close(WidgetTester tester) async {
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
      expect(TvOnlyPrompts.navigable, isEmpty, reason: 'al cerrar se olvida');
      expect(TvOnlyPrompts.active, isFalse);
    }

    const options = [(1, 'Hoy'), (2, 'Mañana')];
    final openers = <String, Future<Object?> Function()>{
      'showRensiDialog': () => showRensiDialog<bool>(context,
          title: '¿Seguir viendo?',
          actions: const [RensiDialogAction(label: 'Sí', value: true)]),
      'showRensiChoice': () => showRensiChoice<int>(context,
          title: 'Día', options: options, current: 1),
      'showRensiMenu': () => showRensiMenu<int>(context,
          title: 'Canal',
          items: const [RensiMenuItem(value: 1, label: 'Ver')]),
      'showRensiPanel': () => showRensiPanel<int>(context,
          title: 'Grupos', builder: (_) => const Text('grupos')),
      'showDialog': () => showDialog<int>(
          context: context, builder: (_) => const Text('número')),
      'showGeneralDialog': () => showGeneralDialog<int>(
          context: context,
          pageBuilder: (_, __, ___) => const Text('fuentes')),
      'showModalBottomSheet': () => showModalBottomSheet<int>(
          context: context, builder: (_) => const Text('hoja')),
    };

    for (final MapEntry(key: name, value: open) in openers.entries) {
      testWidgets('$name: sin marca es una pregunta; con `remoteNavigable`, '
          'se recorre', (tester) async {
        await home(tester);
        unawaited(open());
        await tester.pump(const Duration(milliseconds: 600));
        expect(keyBlocked(tester), isTrue, reason: 'sin marca');
        expect(keyBlocked(tester, back: true), isTrue,
            reason: 'en una pregunta, ni «atrás»');
        await close(tester);

        unawaited(remoteNavigable(context, open));
        await tester.pump(const Duration(milliseconds: 600));
        expect(TvOnlyPrompts.navigable, hasLength(1));
        expect(keyBlocked(tester), isFalse, reason: 'marcada');
        await close(tester);
      });
    }

    testWidgets('`RemoteNavigable` dentro del panel vale igual',
        (tester) async {
      await home(tester);
      unawaited(showRensiPanel<int>(context,
          title: 'Enviar a…',
          builder: (_) => const RemoteNavigable(child: Text('teles'))));
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyBlocked(tester), isFalse);
      await close(tester);
    });

    testWidgets('una pregunta abierta ENCIMA de un panel que se recorre '
        'vuelve a cerrar el paso', (tester) async {
      await home(tester);
      unawaited(remoteNavigable(
          context,
          () => showRensiPanel<int>(context,
              title: 'Recordatorios', builder: (_) => const Text('lista'))));
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyBlocked(tester), isFalse);
      unawaited(showRensiDialog<bool>(context,
          title: '¿Borrar el recordatorio?',
          actions: const [RensiDialogAction(label: 'Borrar', value: true)]));
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyBlocked(tester), isTrue);
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
      expect(keyBlocked(tester), isFalse);
      await close(tester);
    });
  });
}
