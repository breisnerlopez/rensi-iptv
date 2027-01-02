// «El asistente estará apagado hasta que se ponga la clave». Sin clave está
// apagado y no existe: no hay entrada en el menú ni botón en el teléfono,
// ninguna puerta lo abre, no se lee el almacén seguro al arrancar, no hay
// red y no se crea nada suyo. Guardar una clave que el servicio acepta lo
// enciende sin más pasos; quitarla lo apaga; y entre medias manda el
// interruptor «Usar el asistente» (Ajustes › Cuentas).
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
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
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

const _clave = 'sk-prueba-0123456789';
const _guardada = {'assistant.api_key.deepseek': _clave};

/// El servicio, de mentira: acepta la clave o la rechaza con [fails].
class _Servicio implements AssistantProvider {
  _Servicio(this.fails);
  final AssistantErrorKind? fails;
  static int calls = 0;

  @override
  Future<void> test() async {
    calls++;
    final kind = fails;
    if (kind != null) throw AssistantException(kind);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<KeyCheck> _guardar(String key, {AssistantErrorKind? fails}) =>
    checkAndSaveAssistantKey('deepseek', key,
        providerFor: (_) => _Servicio(fails));

/// Cualquier intento de salir a la red queda apuntado (y no sale).
class _SinRed extends HttpOverrides {
  int clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    throw StateError('red en una prueba sin red');
  }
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
    settings.debugForgetStart();
    _Servicio.calls = 0;
  }

  setUp(off);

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

    test('interruptor encendido y sin clave (de una versión anterior): está '
        'apagado, y el interruptor guardado no se toca', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore({});
      await settings.start();
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      expect(await assistantOn.read(), isTrue);
    });

    test('quien ya tenía clave y lo dejó apagado en una versión anterior '
        'sigue apagado al actualizar: se respeta su elección', () async {
      await setUpHarness(prefs: {assistantOn.name: false});
      final calls = _watchSecureStore(_guardada);
      await settings.start();
      expect(settings.on.value, isFalse);
      expect(await assistantOn.read(), isFalse);
      expect(calls, isEmpty);
      // Ni al pintarse la tarjeta de Ajustes (que sí lee si hay clave).
      expect((await settings.load()).hasKey, isTrue);
      expect(settings.on.value, isFalse);
      // Lo enciende él, con el interruptor: la clave ya está.
      expect(await settings.setOn(true), isTrue);
      expect(settings.on.value, isTrue);
    });

    test('apagarlo lo guarda y lo quita aunque haya clave; encenderlo lo '
        'devuelve', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore(_guardada);
      await settings.start();
      expect(await settings.setOn(false), isTrue);
      expect(await assistantOn.read(), isFalse);
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      // Una clave guardada no lo vuelve a «activar» por detrás.
      await settings.load();
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);

      expect(await settings.setOn(true), isTrue);
      expect(await assistantOn.read(), isTrue);
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isTrue);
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

  group('la clave lo enciende', () {
    test('sin clave no se enciende ni con el interruptor: lo dice y no guarda '
        'nada', () async {
      await setUpHarness();
      _watchSecureStore({});
      await settings.start();
      expect(await settings.setOn(true), isFalse);
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      expect(await assistantOn.read(), isFalse);
    });

    test('guardar una clave que el servicio acepta lo deja encendido, sin más '
        'pasos', () async {
      await setUpHarness();
      final calls = _watchSecureStore({});
      await settings.start();
      var changed = 0;
      void count() => changed++;
      settings.on.addListener(count);
      addTearDown(() => settings.on.removeListener(count));

      expect(await _guardar(_clave), KeyCheck.saved);
      expect(_Servicio.calls, 1, reason: 'una comprobación, contra el doble');
      expect(calls, contains('write'));
      expect(settings.on.value, isTrue);
      expect(settings.enabled.value, isTrue);
      expect(await assistantOn.read(), isTrue);
      expect(changed, 1);

      // Y sigue encendido al volver a arrancar.
      off();
      await settings.start();
      expect(settings.on.value, isTrue);
    });

    for (final (kind, check) in [
      (AssistantErrorKind.unauthorized, KeyCheck.invalid),
      (AssistantErrorKind.forbidden, KeyCheck.invalid),
      (AssistantErrorKind.network, KeyCheck.unreachable),
    ]) {
      test('clave que no se pudo dar por buena (${kind.name}): ni se guarda '
          'ni se enciende, y se dice por qué', () async {
        await setUpHarness();
        final calls = _watchSecureStore({});
        await settings.start();
        expect(await _guardar('sk-rechazada-000000', fails: kind), check);
        expect(settings.on.value, isFalse);
        expect(settings.enabled.value, isFalse);
        expect(await assistantOn.read(), isFalse);
        expect(calls, isNot(contains('write')));
      });
    }

    test('con formato imposible (vacía) ni se pregunta al servicio', () async {
      await setUpHarness();
      _watchSecureStore({});
      await settings.start();
      expect(await _guardar('   '), KeyCheck.failed);
      expect(_Servicio.calls, 0);
      expect(settings.on.value, isFalse);
    });

    test('una clave rechazada no apaga ni cambia la que ya funcionaba',
        () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore(_guardada);
      await settings.start();
      expect(
          await _guardar('sk-otra-mala-000000',
              fails: AssistantErrorKind.unauthorized),
          KeyCheck.invalid);
      expect(settings.on.value, isTrue);
      expect(await settings.keyOf('deepseek'), _clave);
    });

    test('apagado a mano con clave: sigue apagado hasta que él lo enciende o '
        'guarda una clave nueva, que lo enciende', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore(_guardada);
      await settings.start();
      await settings.setOn(false);
      // Cambiar de modelo o de tope no lo enciende por detrás.
      await settings.setModel('deepseek', 'deepseek-v4-pro');
      expect(settings.on.value, isFalse);

      expect(await _guardar('sk-nueva-9876543210'), KeyCheck.saved);
      expect(settings.on.value, isTrue);
      expect(await assistantOn.read(), isTrue);
      expect(await settings.keyOf('deepseek'), 'sk-nueva-9876543210');
    });

    test('quitar la clave lo apaga y deja el interruptor apagado: al arrancar '
        'ya no se mira el almacén', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      final calls = _watchSecureStore(_guardada);
      await settings.start();
      expect(settings.on.value, isTrue);

      await settings.setKey('deepseek', '');
      expect(settings.on.value, isFalse);
      expect(settings.enabled.value, isFalse);
      expect(await assistantOn.read(), isFalse);
      expect(await settings.keyOf('deepseek'), isNull);

      off();
      calls.clear();
      await settings.start();
      expect(settings.on.value, isFalse);
      expect(calls, isEmpty);
    });

    test('elegir un servicio sin clave lo apaga; volver al que la tiene lo '
        'deja como estaba', () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore(_guardada);
      await settings.start();
      await settings.setProvider('openai');
      expect(settings.on.value, isFalse);
      await settings.setProvider('deepseek');
      expect(settings.on.value, isTrue);
    });
  });

  group('en la TV', () {
    testWidgets('sin clave no hay entrada en el menú, tampoco dándole al '
        'interruptor; al guardar la clave aparece, al apagar se va y al '
        'quitar la clave también', (tester) async {
      await setUpHarness();
      _watchSecureStore({});
      await pumpAt(tester, _shell(), tv960);
      expect(find.byKey(const ValueKey('f:rail:home')), findsOneWidget);
      expect(_railEntry, findsNothing);

      await tester.runAsync(() => settings.setOn(true));
      await tester.pump();
      expect(_railEntry, findsNothing);

      await tester.runAsync(() => _guardar(_clave));
      await tester.pump();
      expect(_railEntry, findsOneWidget);

      await tester.runAsync(() => settings.setOn(false));
      await tester.pump();
      expect(_railEntry, findsNothing);

      await tester.runAsync(() => settings.setOn(true));
      await tester.pump();
      expect(_railEntry, findsOneWidget);

      await tester.runAsync(() => settings.setKey('deepseek', ''));
      await tester.pump();
      expect(_railEntry, findsNothing);
    });
  });

  group('en el teléfono', () {
    testWidgets('sin clave no hay botón en la barra; al guardarla aparece',
        (tester) async {
      await setUpHarness(tv: false);
      _watchSecureStore({});
      await pumpAt(tester, _shell(), phone390);
      expect(find.byType(PhoneTopBar), findsOneWidget);
      expect(_phoneButton, findsNothing);

      await tester.runAsync(() => settings.setOn(true));
      await tester.pump();
      expect(_phoneButton, findsNothing);

      await tester.runAsync(() => _guardar(_clave));
      await tester.pump();
      expect(_phoneButton, findsOneWidget);
    });
  });

  group('Ajustes', () {
    test('el interruptor y la tarjeta de la clave están siempre a la vista: '
        'la clave se pone ahí, y el interruptor dice cómo está de verdad',
        () async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore({});
      await settings.start();
      final store = SettingsStore();
      addTearDown(store.dispose);
      await store.load();
      SettingsEntry entry(String id) =>
          SettingsRegistry.entries.singleWhere((e) => e.id == id);
      final toggle = entry(assistantOn.name) as ToggleEntry;
      expect(toggle.isVisible(store, tv: true), isTrue);
      expect(entry('assistant').isVisible(store, tv: true), isTrue);
      // Guardado «encendido», pero sin clave: la fila dice apagado.
      expect(toggle.value(store), isFalse);
      await settings.setKey('deepseek', _clave);
      expect(toggle.value(store), isTrue);
      expect(toggle.isVisible(store, tv: true), isTrue);
      expect(entry('assistant').isVisible(store, tv: true), isTrue);
    });

    testWidgets('la fila, sin clave: no enciende y dice que primero va la '
        'clave; con clave apaga y enciende', (tester) async {
      await setUpHarness();
      _watchSecureStore({});
      final store = SettingsStore();
      addTearDown(store.dispose);
      var repaints = 0;
      store.addListener(() => repaints++);
      final toggle = SettingsRegistry.entries
          .singleWhere((e) => e.id == assistantOn.name) as ToggleEntry;
      late BuildContext ctx;
      await pumpAt(
          tester,
          Builder(builder: (c) {
            ctx = c;
            return const SizedBox();
          }),
          tv960);
      const aviso = 'Pon primero la clave, aquí debajo: al guardarla, el '
          'asistente se enciende solo';

      await tester.runAsync(() => toggle.onChanged(ctx, store, true));
      await tester.pump();
      expect(settings.on.value, isFalse);
      expect(toggle.value(store), isFalse);
      expect(find.text(aviso), findsOneWidget);
      expect(repaints, greaterThan(0));
      await tester.pump(const Duration(seconds: 6));

      await tester.runAsync(() => settings.setKey('deepseek', _clave));
      expect(toggle.value(store), isTrue);
      await tester.runAsync(() => toggle.onChanged(ctx, store, false));
      await tester.pump();
      expect(toggle.value(store), isFalse);
      expect(await tester.runAsync(assistantOn.read), isFalse);
      await tester.runAsync(() => toggle.onChanged(ctx, store, true));
      await tester.pump();
      expect(toggle.value(store), isTrue);
      await tester.pump(const Duration(seconds: 6));
    });

    test('los avisos están en los 10 idiomas', () {
      for (final code in ['es', 'en', 'ar', 'de', 'fr', 'hi', 'pt', 'ru', 'tr', 'zh']) {
        final arb = File('lib/l10n/src/asistente/$code.arb').readAsStringSync();
        for (final key in ['asi_switch_needs_key', 'asi_switch_help', 'asi_key_saved', 'asi_key_removed']) {
          expect(arb, contains('"$key": "'), reason: '$code: $key');
        }
      }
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
    testWidgets('sin clave, aunque el interruptor guardado diga encendido: '
        'ninguna abre el asistente, no hay órdenes y no sale nada a la red',
        (tester) async {
      await setUpHarness(prefs: {assistantOn.name: true});
      _watchSecureStore({});
      final before = HttpOverrides.current;
      final red = _SinRed();
      HttpOverrides.global = red;
      addTearDown(() => HttpOverrides.global = before);
      await tester.runAsync(settings.start);
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        navigatorKey: appNavigatorKey,
        home: Builder(builder: (c) {
          ctx = c;
          return const Text('inicio');
        }),
      ));
      openAssistantFromAnywhere();
      await openAssistant(ctx, request: 'pon algo');
      await openAssistantPanel(ctx);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AssistantScreen), findsNothing);
      expect(find.text('inicio'), findsOneWidget);
      expect(AppCommands.instance.namesFor(CommandRole.assistant), isEmpty);
      expect(assistantUnavailableActions(), contains(RensiAction.goAssistant));
      expect(red.clients, 0, reason: 'sin clave no hay ni una llamada');
      expect(_Servicio.calls, 0);
      await tester.pumpWidget(const SizedBox());
    });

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
