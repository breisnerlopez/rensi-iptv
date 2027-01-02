// Las marcas de «solo en la TV» y de «panel que sí se recorre desde fuera»,
// con las pantallas de VERDAD: lo que decide el registro (`TvOnlyPrompts`)
// cuando están puestas. Cómo contestan las órdenes a ese registro está en
// `test/services/commands/areas/companion_commands_test.dart`.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/screens/settings/settings_entry_list.dart';
import 'package:rensi_iptv/update/update_screen.dart';
import 'package:rensi_iptv/widgets/live/live_menus.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/settings/tv/tv_settings_screen.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';

import '../settings/settings_harness.dart';

NavigatorState navOf(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// Lo que contestaría una tecla de fuera ahora mismo (true = `busy`).
bool keyBlocked(WidgetTester tester, {bool back = false}) =>
    TvOnlyPrompts.active || TvOnlyScreens.blocksKey(back: back);

/// Hay una pregunta o una pantalla solo de la TV: ni enviar ni abrir fichas.
bool get closed => TvOnlyPrompts.active || TvOnlyScreens.active;

/// `text.set` contestaría `busy`.
bool get textBlocked => TvOnlyPrompts.active || TvOnlyScreens.blocksText;

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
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
      expect(TvOnlyScreens.reasons, ['listas:alta']);
      expect(keyBlocked(tester), isTrue);
      expect(keyBlocked(tester, back: true), isFalse);
      expect(textBlocked, isFalse);
      expect(closed, isTrue, reason: 'ni enviar ni abrir fichas');
      await tester.pumpWidget(const SizedBox());
      expect(TvOnlyScreens.reasons, isEmpty, reason: 'al salir se suelta');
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
        expect(TvOnlyScreens.reasons, ['listas:editar']);
        expect(keyBlocked(tester), isTrue);
        expect(keyBlocked(tester, back: true), isFalse);
        expect(textBlocked, isFalse);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        expect(TvOnlyScreens.reasons, isEmpty);
      });
    }

    final loc = lookupAppLocalizations(const Locale('es'));
    // Lista blanca: todo lo que no está en `remoteSettings` es solo de la TV
    // (cuentas y sus claves, copia, avanzado y actualización incluidos).
    for (final category in const [
      SettingsCategory.parental,
      SettingsCategory.casting,
      SettingsCategory.sources,
      SettingsCategory.accounts,
      SettingsCategory.backup,
      SettingsCategory.advanced,
    ]) {
      testWidgets('Ajustes › ${category.title(loc)}: con el foco dentro',
          (tester) async {
        await seedSource(tester);
        await pumpTv(tester, const SettingsScreen());
        watchPopups(tester);
        // En el índice, pasando por encima del apartado: aún se recorre.
        await up(tester, times: 14);
        await downTo(tester, category.title(loc));
        expect(closed, isFalse,
            reason: 'pasar por el índice no atrapa');
        await right(tester);
        expect(TvOnlyScreens.reasons, ['ajustes:${category.name}']);
        expect(keyBlocked(tester), isTrue);
        expect(keyBlocked(tester, back: true), isFalse);
        expect(textBlocked, isTrue,
            reason: 'aquí tampoco se escribe desde fuera');
        // De vuelta al índice se suelta.
        await left(tester);
        expect(closed, isFalse);
      });
    }

    test('la lista blanca de Ajustes es exactamente la decidida', () {
      expect(remoteSettings, {
        SettingsCategory.playback,
        SettingsCategory.audioSubtitles,
        SettingsCategory.live,
        SettingsCategory.appearance,
      });
    });

    for (final category in remoteSettings) {
      testWidgets('Ajustes › ${category.title(loc)} sí se recorre',
          (tester) async {
        await seedSource(tester);
        await pumpTv(tester, const SettingsScreen());
        watchPopups(tester);
        await enterSection(tester, category.title(loc));
        expect(closed, isFalse);
      });
    }

    testWidgets('el selector de un apartado solo-TV no se maneja desde fuera '
        'aunque el selector genérico sea de los que se recorren',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      watchPopups(tester);
      await enterSection(tester, SettingsCategory.advanced.title(loc));
      final context = tester.element(find.byType(SettingsEntryList));
      unawaited(askSettingChoice<int>(context,
          title: 'Cada cuánto', options: const [(1, 'Día'), (2, 'Semana')],
          current: 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyBlocked(tester), isTrue);
      expect(keyBlocked(tester, back: true), isFalse);
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
    });

    test('las pantallas del asistente, de «Mi grupo» y de los aparatos que '
        'actúan sin preguntar llevan la marca', () {
      // Gastar la clave del asistente, compartir con el grupo o sincronizar
      // se hacen con una sola pulsación, sin diálogo: sin la marca, un pase
      // del navegador las pulsaría con `nav.key`.
      const marked = {
        'lib/screens/assistant/assistant_screen.dart':
            "TvOnlyScreen(reason: 'asistente', allowsText: true",
        'lib/screens/groups/group_home_screen.dart':
            "TvOnlyScreen(reason: 'mi-grupo'",
        'lib/screens/groups/group_invite_screen.dart':
            "TvOnlyScreen(reason: 'mi-grupo-invitar'",
        'lib/screens/drive/drive_devices_screen.dart':
            "TvOnlyScreen(reason: 'drive-aparatos'",
      };
      for (final MapEntry(key: path, value: mark) in marked.entries) {
        expect(File(path).readAsStringSync(), contains(mark), reason: path);
      }
    });

    testWidgets('un formulario solo de la TV con la marca del asistente: se '
        'escribe desde fuera, pero ni se mueve ni se envía', (tester) async {
      await pumpTv(
          tester,
          const TvOnlyScreen(
              reason: 'asistente', allowsText: true, child: SizedBox()));
      expect(TvOnlyScreens.reasons, ['asistente']);
      expect(keyBlocked(tester), isTrue);
      expect(keyBlocked(tester, back: true), isFalse);
      expect(textBlocked, isFalse);
      expect(TvOnlyScreens.active, isTrue, reason: '`text.submit` da busy');
    });

    testWidgets('pantallas que actúan sin preguntar: copia', (tester) async {
      await pumpTv(tester, const BackupPage(title: 'Copia', children: []));
      expect(TvOnlyScreens.reasons, ['copia']);
      expect(keyBlocked(tester), isTrue);
      expect(textBlocked, isTrue);
    });

    testWidgets('…actualización', (tester) async {
      await pumpTv(tester, const UpdateScreen());
      expect(TvOnlyScreens.reasons, ['actualizacion']);
      expect(keyBlocked(tester), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('…descargas', (tester) async {
      await pumpTv(tester, const DownloadsScreen());
      expect(TvOnlyScreens.reasons, ['descargas']);
      expect(keyBlocked(tester), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('menú de la ficha: «descargar» y «abrir fuera» no se pulsan '
        'desde fuera, pero se pasa de largo', (tester) async {
      late BuildContext context;
      await pumpTv(tester, Builder(builder: (c) {
        context = c;
        return const Scaffold(body: Text('ficha'));
      }));
      watchPopups(tester);
      final picked = <String>[];
      DetailMenuItem item(String id) => DetailMenuItem(
          id: id,
          icon: RensiIcons.play,
          label: id,
          onSelected: () => picked.add(id));
      unawaited(showDetailMenu(context, title: 'Serie', items: [
        item('reproducir'),
        item('descargar'),
        item('descargar-temporada'),
        item('externo'),
        item('info'),
      ]));
      await tester.pump(const Duration(milliseconds: 600));
      bool ok() => TvOnlyPrompts.active || TvOnlyScreens.blocksKey(back: false);
      bool move() =>
          TvOnlyPrompts.active ||
          TvOnlyScreens.blocksKey(back: false, move: true);
      expect(ok(), isFalse, reason: '«reproducir» sí');
      for (final id in ['descargar', 'descargar-temporada', 'externo']) {
        await down(tester);
        expect(TvOnlyScreens.reasons, ['ficha:$id']);
        expect(ok(), isTrue, reason: '$id no se pulsa desde fuera');
        expect(move(), isFalse, reason: 'se pasa de largo');
        expect(keyBlocked(tester, back: true), isFalse);
      }
      await down(tester);
      expect(ok(), isFalse, reason: '«info» sí');
      expect(picked, isEmpty);
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
      expect(closed, isFalse);
    });

    testWidgets('menú de canal (ocultar, candado): entero es una pregunta',
        (tester) async {
      late BuildContext context;
      await pumpTv(tester, Builder(builder: (c) {
        context = c;
        return const Scaffold(body: Text('directo'));
      }));
      watchPopups(tester);
      unawaited(showLiveChannelMenu(context,
          name: 'Canal 1',
          favorite: false,
          locked: false,
          canStartOver: false,
          hasArchive: false,
          group: null));
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyBlocked(tester), isTrue);
      expect(TvOnlyScreens.navigable, isEmpty);
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('cuenta lo que se ve, no lo montado: oculta por el armazón '
        'o tapada por otra página no cierra nada; bajo un diálogo, sí',
        (tester) async {
      final tab = ValueNotifier(0);
      addTearDown(tab.dispose);
      await pumpScreen(
          tester,
          ValueListenableBuilder<int>(
            valueListenable: tab,
            builder: (_, i, __) => IndexedStack(index: i, children: const [
              TvOnlyScreen(
                  reason: 'conectar-movil',
                  child: Scaffold(body: Text('conectar'))),
              Scaffold(body: Text('inicio')),
            ]),
          ));
      watchPopups(tester);
      expect(TvOnlyScreens.reasons, ['conectar-movil']);
      // El armazón cambia de sección y la deja montada.
      tab.value = 1;
      await tester.pump();
      expect(find.text('conectar', skipOffstage: false), findsOneWidget);
      expect(closed, isFalse, reason: 'montada pero oculta: no cierra la app');
      tab.value = 0;
      await tester.pump();
      expect(TvOnlyScreens.reasons, ['conectar-movil']);
      // Un diálogo abierto desde ella: sigue siendo solo de la TV.
      final context = tester.element(find.text('conectar'));
      unawaited(showRensiDialog<bool>(context,
          title: '¿Olvidar este teléfono?',
          actions: const [RensiDialogAction(label: 'Olvidar', value: true)]));
      await tester.pump(const Duration(milliseconds: 600));
      expect(TvOnlyScreens.reasons, ['conectar-movil']);
      expect(keyBlocked(tester, back: true), isTrue);
      navOf(tester).pop();
      await tester.pump(const Duration(seconds: 1));
      // Otra página encima (el reproductor, una ficha): ya no se ve.
      unawaited(navOf(tester).push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('otra página')))));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(closed, isFalse, reason: 'tapada por otra página');
      navOf(tester).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(TvOnlyScreens.reasons, ['conectar-movil']);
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
      expect(closed, isFalse);
      inside.requestFocus();
      await tester.pump();
      expect(TvOnlyScreens.reasons, ['parental']);
      // Quien está delante abre un selector (de los que sí se recorren).
      final context = tester.element(find.text('dentro'));
      unawaited(remoteNavigable(
          context,
          () => showRensiChoice<int>(context,
              title: 'Pedir el PIN',
              options: const [(1, 'Siempre'), (2, 'Nunca')],
              current: 1)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(TvOnlyScreens.reasons, ['parental'],
          reason: 'el selector de un apartado solo-TV no se maneja desde fuera');
      navOf(tester).pop();
      await tester.pump(const Duration(milliseconds: 600));
      expect(TvOnlyScreens.reasons, ['parental']);
      outside.requestFocus();
      await tester.pump();
      expect(closed, isFalse);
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
      expect(TvOnlyScreens.navigable, isEmpty, reason: 'al cerrar se olvida');
      expect(closed, isFalse);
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
        expect(TvOnlyScreens.navigable, hasLength(1));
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
