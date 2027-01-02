// El interruptor «Usar el asistente» (Ajustes › Cuentas). Sale APAGADO de
// fábrica, y apagado el asistente no existe: no hay entrada en el menú ni
// botón en el teléfono, ninguna puerta lo abre, no se lee el almacén seguro
// al arrancar y no se crea nada suyo.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Viene con flutter_secure_storage: es por donde se vigila el almacén.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/mobile/phone_bars.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';

import '../../navigation/nav_harness.dart';

/// Un almacén seguro que apunta cada vez que alguien lo toca.
class _WatchedStore extends FlutterSecureStoragePlatform {
  _WatchedStore(this.data);
  final Map<String, String> data;
  final calls = <String>[];

  @override
  Future<String?> read(
      {required String key, required Map<String, String> options}) async {
    calls.add('read');
    return data[key];
  }

  @override
  Future<Map<String, String>> readAll(
      {required Map<String, String> options}) async {
    calls.add('readAll');
    return {...data};
  }

  @override
  Future<bool> containsKey(
      {required String key, required Map<String, String> options}) async {
    calls.add('containsKey');
    return data.containsKey(key);
  }

  @override
  Future<void> write(
      {required String key,
      required String value,
      required Map<String, String> options}) async {
    calls.add('write');
    data[key] = value;
  }

  @override
  Future<void> delete(
      {required String key, required Map<String, String> options}) async {
    calls.add('delete');
    data.remove(key);
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    calls.add('deleteAll');
    data.clear();
  }
}

/// Pone el almacén vigilado (después de `setUpHarness`, que pone el suyo).
List<String> _watchSecureStore(Map<String, String> data) {
  final store = _WatchedStore({...data});
  FlutterSecureStoragePlatform.instance = store;
  return store.calls;
}

Widget _shell() => HomeShell(
      playlist: Playlist(
        id: 'p1',
        name: 'Casa',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
      ),
      sections: AppSection.values,
      initialSection: AppSection.home,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (_, s) => Material(child: Text('página ${s.name}')),
    );

final _railEntry = find.byKey(const ValueKey('f:rail:assistant'));
final _phoneButton = find.descendant(
    of: find.byType(PhoneTopBar), matching: find.byIcon(RensiIcons.assistant));

void main() {
  final settings = AssistantSettings.instance;

  setUpAll(loadFonts);
  void off() {
    settings.on.value = false;
    settings.enabled.value = false;
  }

  tearDown(() async {
    off();
    await tearDownHarness();
  });

  group('al arrancar', () {
    test('sale apagado de fábrica', () async {
      await setUpHarness();
      expect(assistantOn.defaultValue, isFalse);
      expect(settings.on.value, isFalse);
    });

    test('apagado: ni una lectura del almacén seguro, aunque haya una clave '
        'guardada', () async {
      await setUpHarness();
      final calls = _watchSecureStore(
          {'assistant.api_key.deepseek': 'sk-prueba-0123456789'});
      await settings.start();
      expect(calls, isEmpty, reason: 'apagado no se toca el almacén seguro');
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
    });

    test('encendido: entonces sí mira si hay clave', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      final calls = _watchSecureStore(
          {'assistant.api_key.deepseek': 'sk-prueba-0123456789'});
      await settings.start();
      expect(calls, contains('read'));
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isTrue);
    });

    test('encendido sin clave: está, pero aún no se puede pedir', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore({});
      await settings.start();
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isFalse);
    });

    test('apagarlo lo guarda y lo quita aunque haya clave', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore({'assistant.api_key.deepseek': 'sk-prueba-0123456789'});
      await settings.start();
      await settings.setOn(false);
      expect(await assistantOn.read(), isFalse);
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      // Una clave guardada no lo vuelve a «activar» por detrás.
      await settings.load();
      expect(settings.enabled.value, isFalse);
    });

    test('restaurar una copia con el interruptor en otra posición lo aplica '
        'sin reiniciar', () async {
      await setUpHarness();
      RestoreHooks.debugReset();
      settings.debugForgetStart();
      addTearDown(() {
        RestoreHooks.debugReset();
        settings.debugForgetStart();
      });
      final calls = _watchSecureStore(
          {'assistant.api_key.deepseek': 'sk-prueba-0123456789'});
      await settings.start();
      expect(settings.on.value, isFalse);
      var changed = 0;
      void count() => changed++;
      settings.on.addListener(count);
      addTearDown(() => settings.on.removeListener(count));

      // Lo que hace una restauración: escribe la preferencia y avisa.
      await assistantOn.write(true);
      await RestoreHooks.markRestored();
      await RestoreHooks.notify();
      expect(settings.on.value, isTrue, reason: 'el menú lo ve al momento');
      expect(settings.enabled.value, isTrue);
      expect(changed, 1);

      // Y al revés: una copia con él apagado lo quita.
      calls.clear();
      await assistantOn.write(false);
      await RestoreHooks.markRestored();
      await RestoreHooks.notify();
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      expect(calls, isEmpty);
    });

    test('main.dart arranca por start(), no leyendo la clave', () async {
      await setUpHarness();
      final main = await rootBundleFreeRead('lib/main.dart');
      expect(main, contains('AssistantSettings.instance.start()'));
      expect(main, isNot(contains('AssistantSettings.instance.load()')));
      // Y apunta en el tope del día las llamadas de probar la clave.
      expect(main, contains('AssistantSettings.instance.onServiceCall ='));
    });
  });

  group('en la TV', () {
    testWidgets('apagado no hay entrada en el menú; al encender aparece y al '
        'apagar se va', (tester) async {
      await setUpHarness();
      _watchSecureStore({});
      await pumpAt(tester, _shell(), tv960);
      expect(find.byKey(const ValueKey('f:rail:home')), findsOneWidget);
      expect(_railEntry, findsNothing);

      await tester.runAsync(() => settings.setOn(true));
      await tester.pump();
      expect(_railEntry, findsOneWidget);

      await tester.runAsync(() => settings.setOn(false));
      await tester.pump();
      expect(_railEntry, findsNothing);
    });
  });

  group('en el teléfono', () {
    testWidgets('apagado no hay botón en la barra; al encender aparece',
        (tester) async {
      await setUpHarness(tv: false);
      _watchSecureStore({});
      await pumpAt(tester, _shell(), phone390);
      expect(find.byType(PhoneTopBar), findsOneWidget);
      expect(_phoneButton, findsNothing);

      await tester.runAsync(() => settings.setOn(true));
      await tester.pump();
      expect(_phoneButton, findsOneWidget);
    });
  });

  group('Ajustes', () {
    test('apagado se ve el interruptor y no la tarjeta de la clave; '
        'encendido, los dos', () async {
      await setUpHarness();
      final store = SettingsStore();
      addTearDown(store.dispose);
      bool visible(String id) => SettingsRegistry.entries
          .singleWhere((e) => e.id == id)
          .isVisible(store, tv: true);
      expect(visible(assistantOn.name), isTrue);
      expect(visible('assistant'), isFalse);
      settings.on.value = true;
      expect(visible(assistantOn.name), isTrue);
      expect(visible('assistant'), isTrue);
    });

    testWidgets('el asistente no se enciende ni se apaga a sí mismo',
        (tester) async {
      await setUpHarness();
      settings.on.value = true;
      late BuildContext ctx;
      await pumpAt(
          tester,
          Builder(builder: (c) {
            ctx = c;
            return const SizedBox();
          }),
          tv960);
      final host = AssistantAppHost(() => ctx);
      addTearDown(host.dispose);
      await tester.runAsync(host.prepare);
      final ids = host.settings().map((s) => s.id).toSet();
      expect(ids, isNotEmpty);
      expect(ids, isNot(contains(assistantOn.name)));
      expect(await host.applySetting(assistantOn.name, false), isFalse);
      expect(settings.on.value, isTrue);
    });
  });

  group('el mando', () {
    test('apagado, «Asistente» no está entre las acciones asignables; '
        'encendido, sí', () {
      final before = KeyBindings.unavailable;
      addTearDown(() => KeyBindings.unavailable = before);
      KeyBindings.unavailable = assistantUnavailableActions;
      bool offered() => RemoteContext.values.any((c) =>
          KeyBindings.actionsFor(c).contains(RensiAction.goAssistant));
      settings.on.value = false;
      expect(offered(), isFalse);
      // Lo demás sigue ahí.
      expect(
          RemoteContext.values.any((c) =>
              KeyBindings.actionsFor(c).contains(RensiAction.goSearch)),
          isTrue);
      settings.on.value = true;
      expect(offered(), isTrue);
      expect(File('lib/main.dart').readAsStringSync(),
          contains('KeyBindings.unavailable = assistantUnavailableActions;'));
    });
  });

  group('las puertas', () {
    testWidgets('apagado, ninguna abre el asistente ni crea sus órdenes',
        (tester) async {
      await setUpHarness();
      final calls = _watchSecureStore(
          {'assistant.api_key.deepseek': 'sk-prueba-0123456789'});
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        navigatorKey: appNavigatorKey,
        home: Builder(builder: (c) {
          ctx = c;
          return const Text('inicio');
        }),
      ));
      openAssistantFromAnywhere(); // la tecla del mando
      await openAssistant(ctx, request: 'pon algo'); // menú, buscador
      await openAssistantPanel(ctx); // el panel del reproductor
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AssistantScreen), findsNothing);
      expect(find.text('inicio'), findsOneWidget);
      expect(AppCommands.instance.namesFor(CommandRole.assistant), isEmpty,
          reason: 'sin abrirse no apunta ninguna orden en el registro');
      expect(calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

/// Lee un archivo del repositorio (los tests corren en su raíz).
Future<String> rootBundleFreeRead(String path) async =>
    File(path).readAsString();
