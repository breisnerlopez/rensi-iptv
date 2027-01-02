// Lo que el asistente hace en la app de verdad y no se ve desde las órdenes:
// el relevo del reproductor (una sola conexión), la página de la clave que
// sobrevive a la pantalla, el tope del día y el bloqueo de la app.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/user_info.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/screens/assistant/assistant_key_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_runtime.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';
import '../../integration/harness.dart';

const _key = 'sk-prueba-0123456789';

/// Un reproductor que tarda [closing] en soltar su conexión tras cerrarse.
class _Player extends StatefulWidget {
  const _Player(this.wire, this.closing);
  final _Wire wire;
  final Duration closing;
  @override
  State<_Player> createState() => _PlayerState();
}

/// Las conexiones abiertas con el proveedor, y el máximo que hubo a la vez.
class _Wire {
  int open = 0, most = 0, opened = 0;
  void connect() {
    open++;
    opened++;
    if (open > most) most = open;
  }
}

class _PlayerState extends State<_Player> {
  @override
  void initState() {
    super.initState();
    PlayerState.isPlayerActive = true;
    widget.wire.connect();
  }

  @override
  void dispose() {
    PlayerState.isPlayerActive = false;
    final wire = widget.wire;
    PlayerState.released =
        Future<void>.delayed(widget.closing, () => wire.open--);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  setUpAll(loadFonts);
  setUp(setUpHarness);
  tearDown(() async {
    PlayerState.isPlayerActive = false;
    PlayerState.released = Future.value();
    AppLock.set(false);
    await AssistantKeyPage.closeAll();
    await tearDownHarness();
  });

  group('una sola conexión', () {
    Future<(AssistantAppHost, GlobalKey<NavigatorState>)> mount(
        WidgetTester tester) async {
      final key = GlobalKey<NavigatorState>();
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        navigatorKey: key,
        home: Builder(builder: (c) {
          ctx = c;
          return const Text('inicio');
        }),
      ));
      return (AssistantAppHost(() => ctx), key);
    }

    testWidgets('reproducir con algo sonando: no abre la segunda hasta que la '
        'primera ha soltado la suya (cuenta de 1)', (tester) async {
      final (host, key) = await mount(tester);
      final wire = _Wire();
      void play() => key.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => _Player(wire, const Duration(seconds: 3))));
      play();
      await tester.pumpAndSettle();
      expect(wire.open, 1);

      bool? opened;
      unawaited(host.afterRelease((_) async => play(),
          navigator: key.currentState,
          isPlayer: (w) => w is _Player).then((v) => opened = v));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(PlayerState.isPlayerActive, isFalse, reason: 'ya se cerró');
      expect(wire.opened, 1, reason: 'su conexión sigue abierta: aún no');
      expect(PlayerState.replacing, isTrue);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      expect(wire.opened, 2);
      expect(wire.most, 1, reason: 'nunca dos conexiones a la vez');
      expect(PlayerState.replacing, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('si lo que suena no llega a cerrarse, no abre nada',
        (tester) async {
      final (host, key) = await mount(tester);
      final wire = _Wire();
      // Un reproductor que no es una ruta que se pueda cerrar.
      PlayerState.isPlayerActive = true;
      wire.connect();
      bool? opened;
      unawaited(host.afterRelease((_) async => wire.connect(),
          navigator: key.currentState,
          isPlayer: (w) => w is _Player).then((v) => opened = v));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(opened, isFalse);
      expect(wire.most, 1);
      expect(PlayerState.replacing, isFalse);
    });

    testWidgets('con un relevo ya en marcha, un segundo «reproducir» no abre',
        (tester) async {
      final (host, _) = await mount(tester);
      PlayerState.replacing = true;
      addTearDown(() => PlayerState.replacing = false);
      var opened = 0;
      expect(await host.afterRelease((_) async => opened++), isFalse);
      expect(opened, 0);
    });

    testWidgets('sin nada sonando abre al momento', (tester) async {
      final (host, _) = await mount(tester);
      var opened = 0;
      expect(await host.afterRelease((_) async => opened++), isTrue);
      expect(opened, 1);
    });
  });

  group('conexiones ocupadas, con la cuenta y las descargas de verdad', () {
    final list = Playlist(
      id: 'pc',
      name: 'Prueba',
      type: PlaylistType.xtream,
      url: 'http://servidor.example',
      username: 'u',
      password: 'c',
      createdAt: DateTime(2026),
    );
    Future<void> account(String max) =>
        harnessDb.insertOrUpdateUserInfo(UserInfo(
            playlistId: 'pc',
            username: 'u',
            password: 'p',
            message: '',
            auth: 1,
            status: 'Active',
            expDate: '',
            isTrial: '0',
            activeCons: '0',
            createdAt: '',
            maxConnections: max,
            allowedOutputFormats: const []));
    Future<void> download(String status) =>
        harnessDb.into(harnessDb.downloads).insert(DownloadsCompanion.insert(
            contentId: status,
            contentType: 'vod',
            title: 't',
            addedAt: 1,
            playlistId: 'pc',
            status: Value(status)));

    test('cuenta de 1: una descarga en cola la llena; lo que suena no cuenta '
        '(se cierra antes); terminada o en pausa tampoco', () async {
      await harnessDb.insertPlaylist(list);
      AppState.currentPlaylist = list;
      addTearDown(() => AppState.currentPlaylist = null);
      final host = AssistantAppHost(() => throw StateError('sin pantalla'));
      await account('1');
      expect(await host.connectionsFull(), isFalse);
      await download('complete');
      await download('paused');
      expect(await host.connectionsFull(), isFalse);
      PlayerState.isPlayerActive = true;
      expect(await host.connectionsFull(), isFalse,
          reason: 'lo que suena se releva: su conexión se suelta antes');
      await download('queued');
      expect(await host.connectionsFull(), isTrue);
      PlayerState.isPlayerActive = false;
      expect(await host.connectionsFull(), isTrue);
    });

    test('cuenta de 3 con 3 descargas: llena; con 2, no; sin dato del '
        'proveedor, no se corta', () async {
      await harnessDb.insertPlaylist(list);
      AppState.currentPlaylist = list;
      addTearDown(() => AppState.currentPlaylist = null);
      final host = AssistantAppHost(() => throw StateError('sin pantalla'));
      await account('3');
      await download('downloading');
      await download('queued');
      expect(await host.connectionsFull(), isFalse);
      await download('downloading');
      expect(await host.connectionsFull(), isTrue);
      await account('');
      expect(await host.connectionsFull(), isFalse);
    });
  });

  testWidgets('con la app cerrada por PIN, el botón del mando no abre el '
      'asistente', (tester) async {
    await tester.pumpWidget(MaterialApp(
        navigatorKey: appNavigatorKey, home: const Text('bloqueo')));
    // Encendido en Ajustes: lo que lo frena aquí es el bloqueo.
    AssistantSettings.instance.on.value = true;
    addTearDown(() => AssistantSettings.instance.on.value = false);
    AppLock.set(true);
    openAssistantFromAnywhere();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AssistantScreen), findsNothing);
    expect(find.text('bloqueo'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('la página de la clave', () {
    testWidgets('se cierra al salir de la pantalla; al volver hay código '
        'nuevo, y una clave que ya se comprobaba se guarda igual',
        (tester) async {
      AssistantSettings.instance.on.value = true;
      addTearDown(() => AssistantSettings.instance.on.value = false);
      var started = 0;
      final checked = <String>[];
      final relays = <AssistantKeyRelay>[];
      Future<KeyCheck> Function(String key)? deliver;
      final gate = Completer<void>();
      // La página de verdad, en el propio aparato.
      final loc = await AppLocalizations.delegate.load(const Locale('es'));
      Widget screen() => AssistantKeyScreen(
            key: UniqueKey(),
            preset: AssistantPreset.deepseek,
            tv: true,
            startRelay: ({required texts, required onKey}) async {
              started++;
              deliver = onKey;
              final relay = (await AssistantKeyRelay.start(
                  texts: keyRelayTexts(
                      loc, AssistantPreset.deepseek, const Locale('es')),
                  onKey: onKey,
                  address: InternetAddress.loopbackIPv4))!;
              relays.add(relay);
              return relay;
            },
            check: (id, key) async {
              await gate.future;
              checked.add('$id:$key');
              return KeyCheck.saved;
            },
          );
      Future<bool> answers(AssistantKeyRelay relay) async =>
          (await tester.runAsync(() async {
            try {
              final s = await Socket.connect(InternetAddress.loopbackIPv4,
                  Uri.parse(relay.url).port,
                  timeout: const Duration(seconds: 2));
              s.destroy();
              return true;
            } catch (_) {
              return false;
            }
          }))!;
      Future<void> show(Widget w) async {
        await pumpScreen(tester, w);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await settle(tester);
      }

      await show(screen());
      expect(started, 1);
      expect(await answers(relays[0]), isTrue);

      // La TV cambia de pantalla: el puerto se cierra.
      await show(const Scaffold(body: Text('otra')));
      expect(await answers(relays[0]), isFalse,
          reason: 'cerrada al salir de la pantalla');
      expect(AssistantKeyPage.of('deepseek'), isNull);

      // Al volver se abre otra, con otro código.
      await show(screen());
      expect(started, 2);
      expect(relays[1].url, isNot(relays[0].url));
      expect(await answers(relays[1]), isTrue);

      // Una clave que se está comprobando cuando se sale: se guarda igual.
      final pending = deliver!(_key);
      await show(const Scaffold(body: Text('otra')));
      gate.complete();
      expect(await pending, KeyCheck.saved);
      expect(checked, ['deepseek:$_key']);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      expect(await answers(relays[1]), isFalse, reason: 'cerrada del todo');
      await tester.runAsync(AssistantKeyPage.closeAll);
      await tester.pump(const Duration(minutes: 2));
    });

    testWidgets('con el asistente apagado (sin clave todavía), salir de la '
        'pantalla de la clave cierra el puerto: no queda abierto sin pantalla',
        (tester) async {
      final settings = AssistantSettings.instance;
      settings.on.value = false;
      settings.enabled.value = false;
      final relays = <AssistantKeyRelay>[];
      final loc = await AppLocalizations.delegate.load(const Locale('es'));
      Future<bool> answers(AssistantKeyRelay relay) async =>
          (await tester.runAsync(() async {
            try {
              final s = await Socket.connect(InternetAddress.loopbackIPv4,
                  Uri.parse(relay.url).port,
                  timeout: const Duration(seconds: 2));
              s.destroy();
              return true;
            } catch (_) {
              return false;
            }
          }))!;
      Future<void> show(Widget w) async {
        await pumpScreen(tester, w);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await settle(tester);
      }

      await show(AssistantKeyScreen(
        preset: AssistantPreset.deepseek,
        tv: true,
        startRelay: ({required texts, required onKey}) async {
          final relay = (await AssistantKeyRelay.start(
              texts: keyRelayTexts(
                  loc, AssistantPreset.deepseek, const Locale('es')),
              onKey: onKey,
              address: InternetAddress.loopbackIPv4))!;
          relays.add(relay);
          return relay;
        },
        check: (id, key) async => KeyCheck.invalid,
      ));
      expect(relays, hasLength(1));
      expect(settings.on.value, isFalse);
      expect(await answers(relays[0]), isTrue,
          reason: 'apagado se puede poner la clave desde el teléfono');

      await show(const Scaffold(body: Text('otra')));
      expect(await answers(relays[0]), isFalse,
          reason: 'cerrada al salir de la pantalla');
      expect(AssistantKeyPage.of('deepseek'), isNull);
      expect(settings.on.value, isFalse);
      await tester.runAsync(AssistantKeyPage.closeAll);
      await tester.pump(const Duration(minutes: 2));
    });

    test('el puerto lo abre la pantalla de la clave también con el asistente '
        'apagado (así se enciende), y apagarlo o quitar la clave lo cierra',
        () async {
      final settings = AssistantSettings.instance;
      final texts = keyRelayTexts(
          await AppLocalizations.delegate.load(const Locale('es')),
          AssistantPreset.deepseek,
          const Locale('es'));
      Future<AssistantKeyRelay?> start() => AssistantKeyRelay.start(
          texts: texts,
          onKey: (_) async => KeyCheck.saved,
          address: InternetAddress.loopbackIPv4);
      Future<bool> answers(AssistantKeyRelay relay) async {
        try {
          final s = await Socket.connect(
              InternetAddress.loopbackIPv4, Uri.parse(relay.url).port,
              timeout: const Duration(seconds: 2));
          s.destroy();
          return true;
        } catch (_) {
          return false;
        }
      }

      addTearDown(() async {
        await AssistantKeyRelay.stopAll();
        settings.on.value = false;
        settings.enabled.value = false;
        settings.debugForgetStart();
      });
      settings.on.value = false;
      final first = (await start())!;
      expect(Uri.parse(first.url).host, '127.0.0.1',
          reason: 'atado a una dirección concreta, no a todas');
      expect(await answers(first), isTrue);
      await first.stop();
      expect(await answers(first), isFalse);

      // Encendido (con clave): apagarlo a mano cierra el que hubiera.
      await settings.setKey('deepseek', 'sk-prueba-0123456789');
      expect(settings.on.value, isTrue);
      final relay = (await start())!;
      expect(await answers(relay), isTrue);
      expect(await settings.setOn(false), isTrue);
      expect(await answers(relay), isFalse, reason: 'apagar lo cierra');

      // Y quitar la clave, también.
      expect(await settings.setOn(true), isTrue);
      final other = (await start())!;
      expect(await answers(other), isTrue);
      await settings.setKey('deepseek', '');
      expect(settings.on.value, isFalse);
      expect(await answers(other), isFalse, reason: 'sin clave se cierra');
    });
  });

  group('tope del día', () {
    test('cuenta LLAMADAS al servicio, no peticiones: una petición con dos '
        'vueltas de órdenes son tres', () async {
      // El asistente de verdad de la app, contra el servicio simulado local.
      // El arnés de widgets corta la red: aquí se habla con el simulado, en
      // este mismo aparato.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      final fake = await FakeAssistant.start(dialect: FakeDialect.deepseek);
      addTearDown(fake.stop);
      final runtime = AssistantRuntime.instance..debugForgetDay();
      final settings = AssistantSettings.instance;
      AssistantSettings.debugQa = true;
      addTearDown(() {
        AssistantSettings.debugQa = null;
        runtime.debugForgetDay();
      });
      await assistantQaBase.write(fake.baseUrl);
      await settings.setKey('deepseek', fake.apiKey);
      await assistantDailyCap.write(25);

      var step = 0;
      fake.responder = (_) => switch (++step) {
            1 || 2 => const FakeReply.tools(
                [FakeToolCall('search_catalog', {'query': 'nada'})]),
            _ => const FakeReply.text('No hay nada así.'),
          };
      expect(runtime.askedToday, 0);
      await runtime.session.ask('pon algo');
      expect(runtime.session.turns.last.text, 'No hay nada así.');
      expect(step, 3, reason: 'el servicio recibió tres llamadas');
      expect(runtime.askedToday, 3,
          reason: 'una sola petición, pero tres llamadas cobradas');
      // Y queda guardado así.
      await Future<void>.delayed(Duration.zero);
      expect(await assistantDay.read(), endsWith(' 3'));

      // Otra petición de una sola llamada: cuatro.
      await runtime.session.ask('gracias');
      expect((step, runtime.askedToday), (4, 4));
      runtime.session.clear();
    });

    test('cuenta, se guarda entre arranques y empieza de cero al día siguiente',
        () async {
      final runtime = AssistantRuntime.instance..debugForgetDay();
      var today = DateTime(2027, 1, 31, 23, 50);
      runtime.now = () => today;
      addTearDown(() {
        runtime
          ..now = DateTime.now
          ..debugForgetDay();
      });
      await assistantDailyCap.write(25);
      expect(await runtime.limitReached(), isNull);
      for (var i = 0; i < 25; i++) {
        await runtime.countCall();
      }
      expect(runtime.askedToday, 25);
      expect(await runtime.limitReached(), 25);

      // Cerrar y abrir la app no lo pone a cero.
      runtime.debugForgetDay();
      expect(await runtime.limitReached(), 25);
      expect(runtime.askedToday, 25);

      // Sin tope, no corta.
      await assistantDailyCap.write(0);
      expect(await runtime.limitReached(), isNull);
      await assistantDailyCap.write(25);

      // Mañana vuelve a contar.
      today = DateTime(2027, 2, 1, 0, 5);
      expect(runtime.askedToday, 0);
      expect(await runtime.limitReached(), isNull);
      await runtime.countCall();
      expect(runtime.askedToday, 1);
    });

    test('un tope que no es de los ofrecidos no se guarda', () async {
      await expectLater(assistantDailyCap.write(7), throwsArgumentError);
      expect(await assistantDailyCap.read(), 300);
      // De fábrica, unas cien peticiones corrientes (tres llamadas cada una)
      // y sitio de sobra para una en su peor caso.
      expect(assistantDailyCap.defaultValue, 300);
      expect(assistantDailyCaps, contains(300));
      expect(assistantDailyCap.defaultValue,
          greaterThan(10 * AssistantSession.worstCaseCalls));
    });
  });
}
