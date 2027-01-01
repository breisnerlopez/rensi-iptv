import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/remote/remote_context_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_guide_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_settings_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_test_screen.dart';
import 'package:rensi_iptv/screens/settings/remote_settings_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../input/support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  Finder k(String id) => find.byKey(ValueKey(id));
  const vod = RemoteContext.vodPlayer;

  Future<void> openOver(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(remoteApp(Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => screen)),
          child: const Text('abrir'),
        ),
      ),
    )));
    await tester.pump();
    await tester.tapKey(RemoteKeys.ok);
    await tester.pumpAndSettle();
  }

  group('Probar mando', () {
    testWidgets('al salir deja la tabla en el registro de Diagnóstico',
        (tester) async {
      tester.useTv();
      await setUpRemote(model: 'Hisense A');
      await store.recordPress(
          const RawKeyPress(
              key: RemoteKeys.guide, keyCode: 172, scanCode: 365, down: true),
          long: false);
      await tester.pumpWidget(remoteApp(const RemoteTestScreen()));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      final entry = DiagnosticLog.instance.entries
          .lastWhere((e) => e.tag == 'Mando');
      expect(entry.message, contains('guide (172/365) corta'));
    });

    testWidgets('enseña cada botón con su nombre y su código', (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteTestScreen());
      expect(find.text('Pulsa cualquier botón del mando'), findsOneWidget);

      await tester.tapKey(RemoteKeys.guide);
      expect(find.text('TV/guía'), findsOneWidget);
      expect(find.textContaining('Pulsación corta'), findsOneWidget);
      expect(find.textContaining('Código 172'), findsOneWidget);

      await tester.hold(RemoteKeys.netflix);
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.textContaining('Pulsación larga'), findsOneWidget);

      await tester.pumpAndSettle();
      final row = store.table[RemoteKeys.netflix]!;
      expect((row.short, row.long), (false, true));
      expect(store.table[RemoteKeys.guide]!.short, isTrue);
      expect(find.text('Detectados: 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cruceta, OK y ATRÁS también se prueban sin salir',
        (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteTestScreen());
      for (final key in [
        RemoteKeys.up, RemoteKeys.down, RemoteKeys.ok, RemoteKeys.back, //
      ]) {
        await tester.tapKey(key);
        expect(store.table.contains(key), isTrue, reason: key.id);
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.tapKey(RemoteKeys.back);
      expect(find.byType(RemoteTestScreen), findsOneWidget);
      expect(find.textContaining('mantén Atrás'), findsOneWidget,
          reason: 'dos ATRÁS separados no son un doble');
    });

    testWidgets('doble ATRÁS termina, y el siguiente ATRÁS o Cerrar sale',
        (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteTestScreen());
      await tester.tapKey(RemoteKeys.back);
      await tester.tapKey(RemoteKeys.back);
      await tester.pump();
      expect(tester.hasFocus(k('remoteTestClose')), isTrue);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(find.byType(RemoteTestScreen), findsNothing);
      expect(find.text('abrir'), findsOneWidget);
    });

    testWidgets('ATRÁS mantenido termina y su «soltar» no sale de la pantalla',
        (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteTestScreen());
      final back = RemoteButton.of(RemoteKeys.back)..down();
      await tester.pump(const Duration(milliseconds: 500));
      expect(k('remoteTestClose'), findsOneWidget);
      expect(back.up(), isTrue, reason: 'consumido: Android no hace nada más');
      await tester.pumpAndSettle();
      expect(find.byType(RemoteTestScreen), findsOneWidget);
      // Y a partir de aquí el mando vuelve a ser normal.
      final next = RemoteButton.of(RemoteKeys.back);
      expect(next.down(), isFalse);
      expect(next.up(), isFalse);
    });

    testWidgets('con lado nativo: código, exploración, mando y baliza',
        (tester) async {
      tester.useTv();
      final log = await setUpRemote(model: 'Hisense A');
      await openOver(tester, const RemoteTestScreen());

      Future<void> native(int code, int scan, bool down) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          rawKeysChannel.name,
          rawKeysChannel.codec.encodeMethodCall(MethodCall('onKey', {
            'keyCode': code,
            'scanCode': scan,
            'down': down,
            'repeatCount': 0,
            'longPress': false,
            'name': 'KEYCODE_$code',
            'device': 'RC-Prueba',
          })),
          (_) {},
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      await native(0, 745, true);
      await native(0, 745, false);
      await tester.pumpAndSettle();
      expect(find.text('Botón s745'), findsOneWidget);
      expect(find.textContaining('Exploración 745'), findsOneWidget);
      expect(find.textContaining('RC-Prueba'), findsWidgets);

      // El mismo botón visto por Flutter se consume, pero no se cuenta dos veces.
      await tester.tapKey(RemoteKeys.guide);
      expect(store.table.contains(RemoteKeys.guide), isFalse);

      expect(log.first, startsWith('OPEN {"model":"Hisense A"'));
      final key = log.singleWhere((l) => l.startsWith('KEY '));
      final data = jsonDecode(key.substring(4)) as Map;
      expect(data['scan'], 745);
      expect(data['press'], 'short');

      await native(4, 158, true);
      await tester.pump(const Duration(milliseconds: 500));
      await native(4, 158, false);
      await tester.pumpAndSettle();
      expect(log, contains('TABLE_END'));
      expect(log.where((l) => l.startsWith('ROW ')), hasLength(2));
    });

    testWidgets('en teléfono cabe y se termina con el dedo', (tester) async {
      tester.usePhone();
      await setUpRemote();
      await openOver(tester, const RemoteTestScreen());
      await tester.tap(find.text('Terminar prueba'));
      await tester.pumpAndSettle();
      expect(k('remoteTestClose'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Remapeo por acción', () {
    Future<void> openVod(WidgetTester tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteContextScreen(remoteContext: vod));
    }

    Future<void> chooseAction(WidgetTester tester, RensiAction a) async {
      await tester.focusDownTo(k('remoteByAction:${a.name}'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pump();
      expect(find.text('Pulsa el botón'), findsOneWidget);
    }

    testWidgets('OK → pulsa el botón → asignado y guardado', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.streamInfo);
      await tester.tapKey(RemoteKeys.netflix);
      await tester.pumpAndSettle();
      expect(store.bindings.actionOf(vod, RemoteKeys.netflix, KeyPress.short),
          RensiAction.streamInfo);
      expect(await UserPreferences.getRemoteBindings(),
          contains('"netflix":{"short":"streamInfo"}'));
      expect(tester.hasFocus(k('remoteByAction:streamInfo')), isTrue,
          reason: 'el foco vuelve a la fila');
      expect(
          find.descendant(
              of: k('remoteByAction:streamInfo'),
              matching: find.text('Netflix')),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('mantener el botón asigna la pulsación larga', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.sleepTimer);
      await tester.hold(RemoteKeys.star);
      await tester.pumpAndSettle();
      expect(store.bindings.actionOf(vod, RemoteKeys.star, KeyPress.long),
          RensiAction.sleepTimer);
      expect(store.bindings.actionOf(vod, RemoteKeys.star, KeyPress.short),
          RensiAction.toggleMyList);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('conflicto: avisa y permite intercambiar', (tester) async {
      await openVod(tester);
      // «Elegir audio» está en TV/guía; se pulsa la estrella (Mi lista).
      await chooseAction(tester, RensiAction.audioPicker);
      await tester.tapKey(RemoteKeys.star);
      await tester.pumpAndSettle();
      expect(find.text('Ese botón ya se usa'), findsOneWidget);
      expect(find.text('Estrella ahora hace «Añadir o quitar de Mi lista».'),
          findsOneWidget);
      expect(tester.hasFocus(find.text('Cancelar')), isTrue);
      await tester.tapKey(RemoteKeys.right);
      expect(tester.hasFocus(k('remoteConflictSwap')), isTrue);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.actionOf(vod, RemoteKeys.star, KeyPress.short),
          RensiAction.audioPicker);
      expect(store.bindings.actionOf(vod, RemoteKeys.guide, KeyPress.short),
          RensiAction.toggleMyList);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('conflicto: reemplazar o dejarlo', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.sleepTimer);
      await tester.tapKey(RemoteKeys.star);
      await tester.pumpAndSettle();
      await tester.tapKey(RemoteKeys.ok); // Cancelar
      await tester.pumpAndSettle();
      expect(store.bindings.hasUserChanges, isFalse);

      await tester.tapKey(RemoteKeys.ok);
      await tester.pump();
      await tester.tapKey(RemoteKeys.star);
      await tester.pumpAndSettle();
      expect(k('remoteConflictSwap'), findsNothing,
          reason: 'la acción no estaba en ningún botón');
      await tester.tapKey(RemoteKeys.right);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.actionOf(vod, RemoteKeys.star, KeyPress.short),
          RensiAction.sleepTimer);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('OK y ATRÁS cancelan; las flechas avisan', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.sleepTimer);
      await tester.tapKey(RemoteKeys.left);
      expect(find.textContaining('se cambian desde «Por botón»'),
          findsOneWidget);
      await tester.tapKey(RemoteKeys.back);
      await tester.pumpAndSettle();
      expect(find.text('Pulsa el botón'), findsNothing);
      expect(find.byType(RemoteContextScreen), findsOneWidget);
      expect(store.bindings.hasUserChanges, isFalse);
    });

    testWidgets('si en 10 s no llega nada, lo explica', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.sleepTimer);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('no entrega ese botón'), findsOneWidget);
      expect(tester.hasFocus(find.text('Cerrar')), isTrue);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('un botón desconocido se añade solo', (tester) async {
      await openVod(tester);
      await chooseAction(tester, RensiAction.sleepTimer);
      await tester.pressButton(RemoteButton(291));
      await tester.pumpAndSettle();
      final key = RemoteKey.fromAndroid(291, 0);
      expect(store.bindings.customKeys, [key]);
      expect(store.bindings.actionOf(vod, key, KeyPress.short),
          RensiAction.sleepTimer);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('Remapeo por botón', () {
    Future<void> openKeys(WidgetTester tester, RemoteContext c) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, RemoteContextScreen(remoteContext: c));
      expect(tester.hasFocus(k('remoteTabAction')), isTrue);
      await tester.tapKey(RemoteKeys.right);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
    }

    testWidgets('elige acción de la lista, y vuelve al valor original',
        (tester) async {
      await openKeys(tester, vod);
      await tester.focusDownTo(k('remoteByKey:guide:short'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(tester.hasFocus(k('remoteAction:audioPicker')), isTrue,
          reason: 'el foco entra en la acción actual');
      await tester.tapKey(RemoteKeys.down);
      expect(tester.hasFocus(k('remoteAction:subtitlePicker')), isTrue);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.actionOf(vod, RemoteKeys.guide, KeyPress.short),
          RensiAction.subtitlePicker);

      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      for (var i = 0;
          i < 60 && !tester.hasFocus(k('remoteAction:default'));
          i++) {
        await tester.tapKey(RemoteKeys.up);
      }
      expect(find.text('Original: Elegir audio'), findsOneWidget);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.hasUserChanges, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('las protegidas salen con candado y explican por qué',
        (tester) async {
      await openKeys(tester, RemoteContext.navigation);
      await tester.focusDownTo(k('remoteByKey:ok:short'));
      expect(
          find.descendant(
              of: k('remoteByKey:ok:short'),
              matching: find.byIcon(RensiIcons.lock)),
          findsOneWidget);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(find.textContaining('nunca te quedes sin salida'), findsOneWidget);
    });

    testWidgets('no deja al reproductor sin ATRÁS', (tester) async {
      await openKeys(tester, vod);
      await tester.focusDownTo(k('remoteByKey:back:short'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      for (var i = 0; i < 10 && !tester.hasFocus(k('remoteAction:none')); i++) {
        await tester.tapKey(RemoteKeys.up);
      }
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(find.textContaining('necesita un botón para volver atrás'),
          findsOneWidget);
      expect(store.bindings.hasUserChanges, isFalse);
    });

    testWidgets('ofrece las del reproductor y ninguna de otro sitio', (tester) async {
      await openKeys(tester, vod);
      await tester.focusDownTo(k('remoteByKey:guide:short'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(k('remoteAction:videoLooksWrong'), findsOneWidget);
      expect(k('remoteAction:guideNow'), findsNothing);
      expect(k('remoteAction:markWatched'), findsNothing);
      expect(k('remoteAction:showOptions'), findsOneWidget);
    });

    testWidgets('restablecer el apartado pide confirmación', (tester) async {
      await openKeys(tester, vod);
      store.assign(
          vod, RemoteKeys.star, KeyPress.short, RensiAction.sleepTimer);
      await tester.pump();
      await tester.focusDownTo(k('remoteResetContext'), max: 160);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(tester.hasFocus(find.text('Cancelar')), isTrue);
      await tester.tapKey(RemoteKeys.right);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.hasUserChanges, isFalse);
    });
  });

  group('Pantalla principal', () {
    testWidgets('se recorre entera con ABAJO y sin desbordes', (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteSettingsScreen());
      expect(tester.hasFocus(k('remoteOpenTest')), isTrue);
      for (final id in [
        'remoteOpenGuide', 'remoteOpen:navigation', 'remoteOpen:vodPlayer', //
        'remoteOpen:livePlayer', 'remoteOpen:guide', 'remoteOpen:global',
        'remoteAdd', 'remoteResetAll',
      ]) {
        await tester.tapKey(RemoteKeys.down);
        expect(tester.hasFocus(k(id)), isTrue, reason: id);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('añadir un botón y decir que es la estrella', (tester) async {
      tester.useTv();
      await setUpRemote();
      await openOver(tester, const RemoteSettingsScreen());
      await tester.focusDownTo(k('remoteAdd'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pump();
      await tester.pressButton(RemoteButton(291));
      await tester.pumpAndSettle();
      expect(find.text('¿Qué botón es?'), findsOneWidget);
      await tester.focusDownTo(k('remoteAlias:star'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(find.text('Añadido: Estrella'), findsOneWidget);
      expect(store.bindings.canonical(RemoteKey.fromAndroid(291, 0)),
          RemoteKeys.star);
      expect(store.bindings.actionOf(
              vod, RemoteKey.fromAndroid(291, 0), KeyPress.short),
          RensiAction.toggleMyList);
    });

    testWidgets('cuenta los cambios y restablece todo', (tester) async {
      tester.useTv();
      await setUpRemote();
      store.assign(
          vod, RemoteKeys.star, KeyPress.short, RensiAction.sleepTimer);
      await openOver(tester, const RemoteSettingsScreen());
      expect(find.text('Cambios: 1'), findsOneWidget);
      await tester.focusDownTo(k('remoteResetAll'));
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      await tester.tapKey(RemoteKeys.right);
      await tester.tapKey(RemoteKeys.ok);
      await tester.pumpAndSettle();
      expect(store.bindings.hasUserChanges, isFalse);
      expect(find.text('Cambios: 1'), findsNothing);
    });
  });

  testWidgets('Guía rápida: recorre y enciende el botón', (tester) async {
    tester.useTv();
    await setUpRemote();
    await openOver(tester, const RemoteGuideScreen());
    // Muchas TV se quedan estos dos: no se prometen hasta verlos llegar.
    expect(find.text('TV/guía'), findsNothing);
    await tester.tapKey(RemoteKeys.down);
    await tester.tapKey(RemoteKeys.down);
    expect(tester.takeException(), isNull);
  });

  /// Lo que la guía dice de la TV en vivo, recorriendo toda la lista.
  Future<Set<String>> liveRows(WidgetTester tester) async {
    final seen = <String>{};
    for (var i = 0; i < 14; i++) {
      for (final w in tester.widgetList<Text>(find.byType(Text))) {
        for (final line in (w.data ?? '').split('\n')) {
          if (line.startsWith('Viendo TV en vivo: ')) seen.add(line);
        }
      }
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pump();
    }
    return seen;
  }

  testWidgets('Guía rápida: con el retroceso en directo encendido (de '
      'fábrica), IZQUIERDA y DERECHA en la TV en vivo son retroceder y '
      'avanzar', (tester) async {
    tester.useTv();
    await setUpRemote();
    await openOver(tester, const RemoteGuideScreen());
    await tester.pumpAndSettle();
    final rows = await liveRows(tester);
    expect(rows, contains('Viendo TV en vivo: Retroceder'));
    expect(rows, contains('Viendo TV en vivo: Avanzar'));
    expect(rows, isNot(contains('Viendo TV en vivo: Lista de canales')));
    expect(rows, isNot(contains('Viendo TV en vivo: Último canal')));
  });

  testWidgets('Guía rápida: con el retroceso apagado, la cruceta sigue '
      'siendo lista y último canal', (tester) async {
    tester.useTv();
    await setUpRemote();
    await liveShiftLevel.write(0);
    await openOver(tester, const RemoteGuideScreen());
    await tester.pumpAndSettle();
    final rows = await liveRows(tester);
    expect(rows, contains('Viendo TV en vivo: Lista de canales'));
    expect(rows, contains('Viendo TV en vivo: Último canal'));
    expect(rows, isNot(contains('Viendo TV en vivo: Retroceder')));
  });

  testWidgets('«TV/guía» y «Live TV»: Probar mando avisa de que son de la TV',
      (tester) async {
    tester.useTv();
    await setUpRemote();
    await openOver(tester, const RemoteTestScreen());
    expect(k('remoteTestTvOwned'), findsOneWidget);
    for (final key in RemoteKeys.tvOwned) {
      await store.recordPress(RawKeyPress(
          key: key, keyCode: key.code, scanCode: null, down: true),
          long: false);
    }
    await tester.pump();
    expect(k('remoteTestTvOwned'), findsNothing, reason: 'aquí sí llegan');
  });

  testWidgets('Guía rápida: si «TV/guía» llega, se enseña', (tester) async {
    tester.useTv();
    await setUpRemote();
    await store.recordPress(
        RawKeyPress(
            key: RemoteKeys.guide,
            keyCode: RemoteKeys.guide.code,
            scanCode: null,
            down: true),
        long: false);
    await openOver(tester, const RemoteGuideScreen());
    expect(find.text('TV/guía'), findsOneWidget);
    expect(find.textContaining('Viendo películas y series: Elegir audio'),
        findsOneWidget);
    await tester.tapKey(RemoteKeys.down);
    await tester.tapKey(RemoteKeys.down);
    expect(tester.takeException(), isNull);
  });

  group('tarjeta de Ajustes', () {
    testWidgets('en TV abre la pantalla del mando', (tester) async {
      tester.useTv();
      await setUpRemote();
      await tester.pumpWidget(remoteApp(const Scaffold(
          body: SingleChildScrollView(child: RemoteSettingsCard()))));
      await tester.pump();
      await tester.tap(k('settingsRemote'));
      await tester.pumpAndSettle();
      expect(find.byType(RemoteSettingsScreen), findsOneWidget);
    });

    testWidgets('en un teléfono sin mando no aparece', (tester) async {
      tester.usePhone();
      await setUpRemote();
      await tester
          .pumpWidget(remoteApp(const Scaffold(body: RemoteSettingsCard())));
      await tester.pump();
      expect(k('settingsRemote'), findsNothing);
    });
  });

  for (final locale in [
    'ar', 'de', 'en', 'es', 'fr', 'hi', 'pt', 'ru', 'tr', 'zh', //
  ]) {
    testWidgets('ninguna pantalla desborda en $locale', (tester) async {
      for (final tv in [true, false]) {
        tv ? tester.useTv() : tester.usePhone();
        await setUpRemote();
        for (final screen in [
          const RemoteSettingsScreen(),
          const RemoteContextScreen(remoteContext: vod),
          const RemoteGuideScreen(),
          const RemoteTestScreen(),
        ]) {
          await tester.pumpWidget(remoteApp(screen, locale: locale));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$screen tv=$tv');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  group('copia de seguridad', () {
    test('el mapa viaja y la aplicación en marcha lo recoge', () async {
      await setUpRemote(model: 'Hisense A');
      store.assign(
          vod, RemoteKeys.netflix, KeyPress.short, RensiAction.resumeLast);
      await Future<void>.delayed(Duration.zero);
      final exported = await UserPreferences.exportSettings();
      expect(exported, contains('remote_bindings_v1'));
      expect(exported, isNot(contains('remote_keys_seen_v1')));

      SharedPreferences.setMockInitialValues({});
      await store.reload();
      expect(store.bindings.hasUserChanges, isFalse);
      await UserPreferences.importSettings(Map<String, dynamic>.from(exported));
      await store.refreshIfChanged();
      expect(store.bindings.actionOf(vod, RemoteKeys.netflix, KeyPress.short),
          RensiAction.resumeLast);
    });

    test('un mapa ilegible en la copia no pisa el actual', () async {
      await setUpRemote();
      store.assign(
          vod, RemoteKeys.netflix, KeyPress.short, RensiAction.resumeLast);
      await Future<void>.delayed(Duration.zero);
      for (final bad in ['x', 7, ['a'], '{"v":99}']) {
        await UserPreferences.importSettings({'remote_bindings_v1': bad});
        await store.refreshIfChanged();
        expect(store.bindings.hasUserChanges, isTrue, reason: '$bad');
      }
    });
  });
}
