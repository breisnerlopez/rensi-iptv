import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/playback/video_surface_setting_tile.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/settings_entry_list.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/settings/category_settings_section.dart';
import 'package:rensi_iptv/screens/settings/overscan_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';

import 'package:rensi_iptv/screens/settings/sections/subtitles_section.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'settings_harness.dart';

// Ajustes en la TV SOLO con cruceta, OK y ATRÁS (960×540 dp, dpr 2).

const _sections = [
  'Fuentes',
  'Cuentas',
  'Reproducción',
  'Audio y subtítulos',
  'TV en vivo y guía',
  'Apariencia',
  'Control parental',
  'Mando',
  'Enviar a la TV',
  'Descargas',
  'Copia de seguridad',
  'Ayuda y acerca de',
];

Finder _index(String name) => find.byKey(ValueKey('f:ajustes:indice:$name'));
Finder _row(String id) => find.byKey(ValueKey('f:ajustes:$id'));

String _helpText(WidgetTester tester) => tester
    .widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('ajustes:ayuda')),
        matching: find.byType(Text)))
    .data!;

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    ParentalService.instance.relock();
    SettingsRegistry.debugReset();
    SettingsAppFrame.overscan.value = 0;
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  group('dos paneles', () {
    testWidgets('enfocar una sección enseña su detalle sin pulsar OK',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      expect(focusedLabel(), 'Fuentes');
      expect(_row('sources_manage'), findsOneWidget);

      for (final s in _sections.skip(1)) {
        await down(tester);
        expect(focusedLabel(), s);
        expect(find.text(s), findsAtLeastNWidgets(2),
            reason: 'índice y título');
        expect(tester.takeException(), isNull, reason: s);
      }
      await down(tester);
      expect(focusedLabel(), _sections.last, reason: 'sin vuelta circular');
      await up(tester, times: 20);
      expect(focusedLabel(), 'Fuentes');
    });

    testWidgets('con ABAJO mantenida el panel espera a que se pare', (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      const key = LogicalKeyboardKey.arrowDown;
      Finder title(String s) => find.text(s);
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 500));
      expect(title('Cuentas'), findsNWidgets(2), reason: 'la primera, enseguida');
      final seen = <String>{};
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyRepeatEvent(key);
        await tester.pump(const Duration(milliseconds: 50));
        seen.add(focusedLabel()!);
        // La primera repetición llega con el dedo ya parado 500 ms: aún se monta.
        if (seen.length > 2) {
          expect(title(focusedLabel()!), findsOneWidget,
              reason: 'su panel no está montado');
        }
      }
      expect(seen.length, greaterThan(4), reason: 'el índice no espera');
      final last = focusedLabel()!;
      await tester.sendKeyUpEvent(key);
      await tester.pump(const Duration(milliseconds: 150));
      expect(title(last), findsNWidgets(2));
    });

    testWidgets('la primera repetición no monta el panel por el que pasa',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      const key = LogicalKeyboardKey.arrowDown;
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyRepeatEvent(key);
      await tester.pump(const Duration(milliseconds: 50));
      expect(focusedLabel(), 'Reproducción');
      expect(find.text('Reproducción'), findsOneWidget);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
    });

    testWidgets('una sección larga se monta por tandas, y DERECHA no espera a la '
        'última', (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      int rows() => find
          .descendant(
              of: find.byType(GradualColumn), matching: find.byType(KeyedSubtree))
          .evaluate()
          .where((e) => '${e.widget.key}'.contains('f:ajustes:'))
          .length;
      await down(tester, times: 2);
      expect(focusedLabel(), 'Reproducción');
      final all = rows();
      expect(all, greaterThan(GradualColumn.first + GradualColumn.more));
      await up(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final steps = <int>[rows()];
      expect(steps.first, lessThanOrEqualTo(GradualColumn.first));
      while (tester.binding.hasScheduledFrame) {
        await tester.pump(const Duration(milliseconds: 16));
        steps.add(rows());
      }
      expect(steps.last, all);
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i] - steps[i - 1], lessThanOrEqualTo(GradualColumn.more));
      }

      await up(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await right(tester);
      expect(rows(), all);
      expect(focusedLabel(), isNot('Reproducción'), reason: 'ya está dentro');
    });

    testWidgets('las filas que aparecen después del montaje también salen',
        (tester) async {
      Future<int> show(int n) async {
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            child: GradualColumn(children: [
              for (var i = 0; i < n; i++) SizedBox(key: ValueKey(i), height: 9),
            ]),
          ),
        ));
        return find.byType(SizedBox).evaluate().length;
      }

      expect(await show(6), GradualColumn.first);
      await show(8); // crece a medio montar
      await tester.pumpAndSettle();
      expect(find.byType(SizedBox), findsNWidgets(8));
      expect(await show(12), 12, reason: 'ya estaban todas');
      expect(await show(3), 3);
      expect(await show(7), 7);
    });

    testWidgets('DERECHA antes de que se monte entra en la sección enfocada, '
        'no en la anterior', (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      const key = LogicalKeyboardKey.arrowDown;
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 20 && focusedLabel() != 'Audio y subtítulos'; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      expect(focusedLabel(), 'Audio y subtítulos');
      await right(tester);
      expect(focusedLabel(), 'Audio preferido');
      await left(tester);
      expect(focusedLabel(), 'Audio y subtítulos');
    });

    testWidgets('DERECHA u OK entran; IZQUIERDA o ATRÁS vuelven a la sección',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      await downTo(tester, 'Reproducción');
      await right(tester);
      await downTo(tester, 'Velocidad');
      expect(focusedLabel(), 'Velocidad');

      await left(tester);
      expect(focusedLabel(), 'Reproducción');
      await ok(tester);
      expect(focusedLabel(), 'Velocidad', reason: 'vuelve a donde estaba');
      await back(tester);
      expect(focusedLabel(), 'Reproducción');

      // Cada sección recuerda la suya.
      await down(tester);
      await right(tester);
      expect(focusedLabel(), 'Audio preferido');
      await left(tester);
      await up(tester);
      await right(tester);
      expect(focusedLabel(), 'Velocidad');
    });

    testWidgets('«Salida de vídeo»: se llega con la cruceta y vuelve a textura',
        (tester) async {
      await seedSource(tester);
      await pumpTv(tester, const SettingsScreen());
      await downTo(tester, 'Reproducción');
      await right(tester);
      bool onRow() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<VideoSurfaceSettingTile>() !=
          null;
      for (var i = 0; i < 12 && !onRow(); i++) {
        await down(tester);
      }
      expect(onRow(), isTrue);
      await ok(tester); // abre las opciones en «Automático»
      await down(tester);
      await down(tester);
      await ok(tester);
      await letDataIn(tester);
      expect(await UserPreferences.getVideoSurface(), 'textura');
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ATRÁS del sistema: detalle → índice → quien aloja',
        (tester) async {
      await seedSource(tester);
      final scope = FocusScopeNode(), rail = FocusNode();
      addTearDown(scope.dispose);
      addTearDown(rail.dispose);
      await pumpTv(
          tester, ConfirmExitScope(child: inShell(scope: scope, rail: rail)));
      await ok(tester);
      await right(tester);
      expect(focusedLabel(), 'Listas');
      // La tecla se atiende aquí: no llega a ser un ATRÁS de ruta.
      await back(tester);
      expect(focusedLabel(), 'Fuentes');
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      await systemBack(tester);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsOneWidget,
          reason: 'en el índice, ATRÁS ya no es de Ajustes');
    });

    testWidgets('como ruta propia, ATRÁS del sistema sube y luego cierra',
        (tester) async {
      await seedSource(tester);
      await pumpTv(
        tester,
        Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              autofocus: true,
              onPressed: () =>
                  openSettings(c, category: SettingsCategory.appearance),
              child: const Text('abrir'),
            ),
          ),
        ),
      );
      await ok(tester);
      await letDataIn(tester);
      expect(focusedLabel(), 'Apariencia');
      await right(tester);
      expect(focusedLabel(), 'Idioma de la app');
      await systemBack(tester);
      expect(focusedLabel(), 'Apariencia');
      await systemBack(tester);
      expect(focusedLabel(), 'abrir');
    });

    testWidgets('el armazón da el foco al ámbito: va a la última sección',
        (tester) async {
      await seedSource(tester);
      final scope = FocusScopeNode(), rail = FocusNode();
      addTearDown(scope.dispose);
      addTearDown(rail.dispose);
      await pumpTv(tester, inShell(scope: scope, rail: rail));
      await ok(tester);
      expect(focusedLabel(), 'Fuentes');
      await downTo(tester, 'Apariencia');
      rail.requestFocus();
      await settle(tester);
      await ok(tester);
      expect(focusedLabel(), 'Apariencia');

      // Y también tras cerrar la app.
      await tester.pumpWidget(const SizedBox());
      await pumpTv(tester, const SettingsScreen());
      expect(focusedLabel(), 'Apariencia');
    });

    testWidgets('el armazón enfoca la primera fila: se queda en la última '
        'sección', (tester) async {
      await seedSource(tester);
      await tester.runAsync(() => settingsLastSection.write('appearance'));
      final scope = FocusScopeNode(), rail = FocusNode();
      addTearDown(scope.dispose);
      addTearDown(rail.dispose);
      await pumpTv(tester, inShell(scope: scope, rail: rail));

      // Lo que hace `HomeShell._focusFirst`: el primer foco del ámbito.
      final first = FocusTraversalGroup.of(
              tester.element(find.byType(SettingsScreen)))
          .findFirstFocus(scope, ignoreCurrentFocus: true)!;
      expect(first.debugLabel, 'ajustes:indice:sources');
      first.requestFocus();
      await settle(tester);
      expect(focusedLabel(), 'Apariencia');
      expect(await settingsLastSection.read(), 'appearance');

      // Y desde ahí se mueve con normalidad.
      await up(tester);
      expect(focusedLabel(), 'TV en vivo y guía');
      expect(await settingsLastSection.read(), 'live');
    });

    testWidgets('el índice no sale de la zona segura; si no cabe, lo dice',
        (tester) async {
      await seedSource(tester);
      TvHomeService.instance.supportedForTest = true;
      addTearDown(TvHomeService.instance.resetForTest);
      const mark = ValueKey('ajustes:indice:sigue');
      for (final margin in [0.0, tvOverscanMax]) {
        addTearDown(() => SettingsAppFrame.overscan.value = 0);
        await tester.pumpWidget(const SizedBox());
        await pumpTv(tester, const SettingsAppFrame(child: SettingsScreen()));
        SettingsAppFrame.overscan.value = margin;
        await settle(tester);
        expect(find.byKey(mark), findsOneWidget, reason: '13 secciones');
        if (focusedLabel() != 'Fuentes') await up(tester, times: 14);
        final seen = <String?>[focusedLabel()];
        while (true) {
          final edge = 24 + 540 * margin / 100;
          expect(primary.rect.bottom, lessThanOrEqualTo(540 - edge),
              reason: focusedInfo());
          expect(primary.rect.top, greaterThanOrEqualTo(edge),
              reason: focusedInfo());
          if (find.byKey(mark).evaluate().isNotEmpty) {
            expect(primary.rect.bottom,
                lessThanOrEqualTo(tester.getRect(find.byKey(mark)).top),
                reason: 'la flecha no tapa la fila');
          }
          await down(tester);
          if (focusedLabel() == seen.last) break;
          seen.add(focusedLabel());
        }
        expect(seen, hasLength(13));
        expect(seen, containsAll(['Inicio de Google TV', 'Mando']));
        expect(seen.last, 'Ayuda y acerca de');
        expect(find.byKey(mark), findsNothing);
      }
    });

    testWidgets('todas las filas se alcanzan con ABAJO, a la vista y sin saltos',
        (tester) async {
      await seedSource(tester);
      await setPin(tester, '1234', unlocked: true);
      await pumpTv(tester, const SettingsScreen());
      for (final s in _sections) {
        await enterSection(tester, s);
        final seen = <FocusNode>[primary];
        for (var i = 0; i < 60; i++) {
          final rect = primary.rect;
          expect(rect.left, greaterThan(264), reason: '$s: ${focusedInfo()}');
          expect(rect.right, lessThanOrEqualTo(960 - 27),
              reason: '$s: ${focusedInfo()}');
          expect(rect.top, greaterThanOrEqualTo(24),
              reason: '$s: ${focusedInfo()}');
          expect(rect.bottom, lessThanOrEqualTo(540 - 24),
              reason: '$s: ${focusedInfo()}');
          expect(keyboardOpen, isFalse);
          await down(tester);
          expectFocused();
          if (primary == seen.last) break;
          expect(seen, isNot(contains(primary)), reason: '$s da vueltas');
          seen.add(primary);
        }
        // Tantas paradas como controles enfocables tiene el panel.
        final all = primary.enclosingScope!.traversalDescendants
            .where((n) => n.rect.left > 264 + 20);
        expect(seen.toSet(), all.toSet(), reason: s);
        await left(tester);
        expect(focusedLabel(), s);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('la ayuda de la fila enfocada sale al pie', (tester) async {
      await pumpTv(tester, const SettingsScreen());
      expect(_helpText(tester), isEmpty);
      await enterSection(tester, 'Reproducción');
      await downTo(tester, 'Velocidad');
      expect(_helpText(tester), startsWith('Velocidad con la que'));
      await left(tester);
      expect(_helpText(tester), isEmpty);
    });

    testWidgets('árabe: el índice queda a la derecha e IZQUIERDA entra',
        (tester) async {
      await pumpTv(tester, const SettingsScreen(),
          locale: const Locale('ar'));
      final index = primary;
      expect(index.rect.left, greaterThan(480));
      await right(tester);
      expect(primary, same(index));
      await left(tester);
      expect(primary, isNot(same(index)));
      await right(tester);
      expect(primary, same(index));
      expect(tester.takeException(), isNull);
    });
  });

  group('cambiar valores', () {
    testWidgets('lista: abre en la opción activa, guarda y vuelve a la fila',
        (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Reproducción');
      await downTo(tester, 'Velocidad');
      expect(find.text('1×'), findsOneWidget, reason: 'el valor está a la vista');
      await ok(tester);
      expect(focusedLabel(), '1×');
      await down(tester);
      await ok(tester);
      expect(await UserPreferences.getPlaybackSpeed(), 1.25);
      expect(focusedLabel(), 'Velocidad');
      expect(find.text('1.25×'), findsOneWidget);

      await ok(tester);
      await systemBack(tester);
      expect(await UserPreferences.getPlaybackSpeed(), 1.25);
      expect(focusedLabel(), 'Velocidad');
    });

    testWidgets('número: IZQUIERDA y DERECHA, sin atrapar ARRIBA/ABAJO',
        (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Audio y subtítulos');
      await downTo(tester, 'Tamaño de la letra');
      await right(tester, times: 2);
      expect(await UserPreferences.getSubtitleFontSize(), 40);
      await left(tester, times: 20);
      expect(await UserPreferences.getSubtitleFontSize(), 24);
      expect(focusedLabel(), 'Tamaño de la letra');
      await down(tester);
      expect(focusedLabel(), 'Color del texto');

      await downTo(tester, 'Altura de línea');
      await right(tester);
      expect(await UserPreferences.getSubtitleHeight(), 1.5);

      await downTo(tester, 'Volver al aspecto original');
      await ok(tester);
      await right(tester);
      expect(focusedLabel(), 'Restablecer');
      await ok(tester);
      await settle(tester);
      expect(await UserPreferences.getSubtitleFontSize(), 32);
      expect(await UserPreferences.getSubtitleHeight(), 1.4);
      await tester.pump(const Duration(seconds: 7)); // caduca el aviso
    });

    testWidgets('color: el panel empieza en el actual', (tester) async {
      await UserPreferences.setSubtitleTextColor(const Color(0xFFF44336));
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Audio y subtítulos');
      await downTo(tester, 'Color del texto');
      await ok(tester);
      expect(focusedLabel(), 'Rojo');
      await down(tester);
      await ok(tester);
      expect((await UserPreferences.getSubtitleTextColor()).toARGB32(),
          0xff4caf50);
      expect(focusedLabel(), 'Color del texto');
    });

    testWidgets('tamaño del texto se aplica en vivo', (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Apariencia');
      double height() => tester.getSize(find.text('Color de acento')).height;
      final before = height();
      await downTo(tester, 'Tamaño del texto');
      await ok(tester);
      await down(tester, times: 2);
      await ok(tester);
      expect(await UserPreferences.getTvTextScale(), 1.3);
      expect(height(), greaterThan(before));
      expect(focusedLabel(), 'Tamaño del texto');
      expect(tester.takeException(), isNull);
    });

    testWidgets('texto: no abre el teclado hasta OK, valida y guarda',
        (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'TV en vivo y guía');
      expect(focusedLabel(), 'URL de guía XMLTV');
      final row = primary;
      await ok(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(keyboardOpen, isFalse);
      await ok(tester);
      expect(keyboardOpen, isTrue);
      tester.testTextInput.enterText('ftp://no');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(keyboardOpen, isFalse);
      await down(tester);
      await right(tester);
      expect(focusedLabel(), 'Guardar');
      await ok(tester);
      expect(find.textContaining('empiece por http'), findsOneWidget);
      expect(await UserPreferences.getXmltvUrl(), '');
      await systemBack(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(primary, same(row));
    });
  });

  testWidgets('en TV no hay «Tema» y AMOLED funciona aunque se guardara claro',
      (tester) async {
    await tester.runAsync(() async =>
        (await SharedPreferences.getInstance()).setString('theme_mode', 'light'));
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Apariencia');
    expect(find.text('Tema'), findsNothing);
    await downTo(tester, 'AMOLED (negro puro)');
    await ok(tester);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('amoled_enabled'), isTrue);
  });

  testWidgets('la muestra de subtítulos no se va al cambiar su aspecto',
      (tester) async {
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Audio y subtítulos');
    final at = tester.getRect(find.byType(SubtitlePreview));
    await downTo(tester, 'Volver al aspecto original');
    expect(tester.getRect(find.byType(SubtitlePreview)), at);
    await shot(tester, 'ajustes_subtitulos_tv.png');
    await ok(tester);
    expect(focusedLabel(), 'Cancelar');
    await systemBack(tester);
    expect(tester.takeException(), isNull);
  });

  group('Fuentes', () {
    testWidgets('datos de acceso: con PIN se piden, y en TV no se copian',
        (tester) async {
      final p = await seedSource(tester);
      await setPin(tester, '1234', unlocked: true);
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Fuentes');
      expect(find.text(p.password!), findsNothing);
      await downTo(tester, 'Datos de acceso');
      await ok(tester);
      expect(find.text(p.password!), findsNothing);
      await typePin(tester, '1234');
      expect(find.text(p.password!), findsOneWidget);
      expect(find.text(p.url!), findsOneWidget);
      expectFocused();
      await ok(tester);
      expect(find.text(p.password!), findsOneWidget);
      await shot(tester, 'ajustes_acceso_tv.png');
      await systemBack(tester);
      await shot(tester, 'ajustes_fuentes_tv.png');
      expect(focusedLabel(), 'Datos de acceso');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('en TV no hay opciones táctiles ni del teléfono', (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    for (final s in _sections) {
      await downTo(tester, s);
      for (final id in [
        'background_play',
        'auto_pip_on_home',
        'brightness_gesture',
        'volume_gesture',
        'seek_gesture',
        'speed_up_on_long_press',
        'seek_on_double_tap',
        'github',
        'tv_standalone_allowed',
        'pause_cast_on_call',
      ]) {
        expect(_row(id), findsNothing, reason: '$s · $id');
      }
    }
  });

  testWidgets('tarjeta de otro flujo: se recorre, se ve y se recuerda',
      (tester) async {
    SettingsRegistry.add(CardEntry(
      id: 'remote', // sustituye a la tarjeta del mando
      category: SettingsCategory.remote,
      title: (_) => 'Ajena',
      builder: (_, __) => Column(children: [
        for (var i = 0; i < 14; i++)
          ListTile(title: Text('ajena $i'), onTap: () {}),
        Row(children: [
          TextButton(onPressed: () {}, child: const Text('izq')),
          TextButton(onPressed: () {}, child: const Text('der')),
        ]),
      ]),
    ));
    await pumpTv(tester, const SettingsScreen());
    expect(_index('remote'), findsOneWidget, reason: 'la sección ya no es vacía');
    await enterSection(tester, 'Mando');
    expect(focusedLabel(), 'ajena 0');
    await down(tester, times: 13);
    expect(focusedLabel(), 'ajena 13');
    expect(primary.rect.bottom, lessThanOrEqualTo(540 - 24));
    await down(tester);
    expect(focusedLabel(), 'der');
    await left(tester);
    expect(focusedLabel(), 'izq', reason: 'IZQUIERDA dentro de la tarjeta');
    await left(tester);
    expect(focusedLabel(), 'Mando');
    await right(tester);
    expect(focusedLabel(), 'izq');
  });

  testWidgets('las licencias se alcanzan y se abren con el mando',
      (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Ayuda y acerca de');
    await downTo(tester, 'Acerca de Rensi y licencias');
    await ok(tester);
    expect(find.byType(AboutScreen), findsOneWidget);
  });

  testWidgets('las secciones de otros flujos son filas como las demás',
      (tester) async {
    await pumpTv(tester, const SettingsScreen());
    for (final (section, row) in [
      ('Mando', 'Probar mando'),
      // La lista de teléfonos vive en «Conectar el móvil»: aquí, su fila.
      ('Enviar a la TV', 'Conectar el móvil'),
      ('Reproducción', 'Decodificación de vídeo'),
      ('Cuentas', 'Subtítulos en línea'),
    ]) {
      await enterSection(tester, section);
      await letDataIn(tester);
      expect(find.descendant(
              of: find.byType(SettingsEntryList), matching: find.byType(ListTile)),
          findsNothing, reason: section);
      expect(
          find.descendant(
              of: find.byType(SettingsEntryList),
              matching: find.widgetWithText(RensiListRow, row)),
          findsOneWidget, reason: section);
      // Placa crema, no un anillo sobre gris.
      await downTo(tester, row);
      expect(
          tester.renderObject(find.widgetWithText(RensiFocusable, row).last),
          paints..rrect(
              color: RensiColors.of(tester.element(find.text(row))).focus),
          reason: section);
      // El nombre de la sección sale en el índice y en la cabecera: ni uno más.
      expect(find.text(section), findsNWidgets(2), reason: section);
      await left(tester);
    }
  });

  testWidgets('borrar el historial pregunta con el foco en Cancelar',
      (tester) async {
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Ayuda y acerca de');
    await downTo(tester, 'Borrar todo el historial');
    final row = primary;
    await ok(tester);
    expect(focusedLabel(), 'Cancelar');
    await ok(tester);
    expect(primary, same(row));
  });

  group('márgenes de pantalla', () {
    testWidgets('sin el marco en la app no se ofrecen', (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await downTo(tester, 'Apariencia');
      expect(_row('tv_overscan'), findsNothing);
    });

    testWidgets('mueven toda la app en vivo y se guardan', (tester) async {
      await pumpTv(tester, const SettingsAppFrame(child: OverscanScreenHost()));
      expect(focusedLabel(), 'abrir');
      await ok(tester);
      expect(find.byType(OverscanScreen), findsOneWidget);
      await down(tester, times: 4);
      expect(focusedLabel(), '2 %');
      final area = tester.getRect(find.byType(OverscanScreen));
      expect(area.left, closeTo(960 * .02, .1));
      expect(area.top, closeTo(540 * .02, .1));
      await up(tester);
      await ok(tester);
      expect(find.byType(OverscanScreen), findsNothing);
      expect(await tvOverscan.read(), 1.5);
      await dpad(tester, LogicalKeyboardKey.select);
      await down(tester, times: 30);
      expect(focusedLabel(), '6 %', reason: 'tope');
    });
  });

  group('categorías', () {
    testWidgets('ver, bloquear y ocultar con el mando', (tester) async {
      final p = await seedSource(tester);
      await pumpTv(tester, CategorySettingsScreen(playlist: p));
      expect(focusedLabel(), 'Contenido');
      expect(find.text('__ALL__', skipOffstage: false), findsNothing);
      await downTo(tester, 'Deportes');
      await ok(tester);
      expect(focusedLabel(), 'Visible');
      await down(tester);
      await ok(tester);
      expect(await UserPreferences.getLockedCategories(), ['live_1']);
      expect(await UserPreferences.getHiddenCategories(), isEmpty);
      expect(find.textContaining('hasta que crees un PIN'), findsOneWidget);
      expect(focusedLabel(), 'Deportes');

      await down(tester);
      expect(focusedLabel(), 'Noticias');
      await ok(tester);
      await down(tester, times: 2);
      expect(focusedLabel(), 'Oculta');
      await ok(tester);
      expect(await UserPreferences.getHiddenCategories(), ['live_2']);

      // Otro tipo de contenido.
      await up(tester, times: 10);
      expect(focusedLabel(), 'Contenido');
      await ok(tester);
      await down(tester);
      await ok(tester);
      expectFocused();
      await downTo(tester, 'Acción');
      await tester.pump(const Duration(seconds: 7)); // caduca el aviso
      expect(tester.takeException(), isNull);
    });

    testWidgets('enseña el nombre original: aquí hay que saber cuál es cuál',
        (tester) async {
      final p = await seedSource(tester);
      await tester.runAsync(() async {
        for (final (id, name) in [
          ('live_1', '★VOD-ACCION★'),
          ('live_2', 'ACCION'),
        ]) {
          await harnessDb.customStatement(
              "UPDATE categories SET category_name = '$name' "
              "WHERE category_id = '$id'");
        }
      });
      await pumpTv(tester, CategorySettingsScreen(playlist: p));
      expect(find.text('★VOD-ACCION★'), findsOneWidget);
      expect(find.text('ACCION'), findsOneWidget);
    });

    test('reconoce las categorías de adultos por su nombre', () {
      for (final n in [
        'XXX | Movies', 'ADULTOS', 'Adult 18+', '+18 Películas', 'For Adults',
        'ES: Adultos +18', 'Взрослые', '成人', 'Playboy TV', 'PORNSTARS',
        'DE Erotik', 'XXX+18',
      ]) {
        expect(looksAdult(n), isTrue, reason: n);
      }
      for (final n in [
        'Acción', 'Adulting comedies', '2018+', 'Sexto sentido', 'Drama 1980',
        'Adult Swim', 'Young Adult', 'Canal+ 18',
      ]) {
        expect(looksAdult(n), isFalse, reason: n);
      }
    });
  });
}

class OverscanScreenHost extends StatelessWidget {
  const OverscanScreenHost({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const OverscanScreen())),
              child: const Text('abrir'),
            ),
          ),
        ),
      );
}
