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
    testWidgets('sigue viva al salir de la pantalla, vuelve con el mismo '
        'código y guarda la clave aunque no haya pantalla', (tester) async {
      var started = 0;
      final checked = <String>[];
      AssistantKeyRelay? relay;
      Future<KeyCheck> Function(String key)? deliver;
      // La página de verdad, en el propio aparato.
      final loc = await AppLocalizations.delegate.load(const Locale('es'));
      relay = await tester.runAsync<AssistantKeyRelay?>(() =>
          AssistantKeyRelay.start(
              texts: keyRelayTexts(
                  loc, AssistantPreset.deepseek, const Locale('es')),
              onKey: (key) => deliver!(key),
              address: InternetAddress.loopbackIPv4));
      Widget screen() => AssistantKeyScreen(
            preset: AssistantPreset.deepseek,
            tv: true,
            startRelay: ({required texts, required onKey}) async {
              started++;
              deliver = onKey;
              return relay;
            },
            check: (id, key) async {
              checked.add('$id:$key');
              return KeyCheck.saved;
            },
          );
      Future<bool> answers() async => (await tester.runAsync(() async {
            try {
              final s = await Socket.connect(InternetAddress.loopbackIPv4,
                  Uri.parse(relay!.url).port,
                  timeout: const Duration(seconds: 2));
              s.destroy();
              return true;
            } catch (_) {
              return false;
            }
          }))!;

      await pumpScreen(tester, screen());
      await settle(tester);
      expect(started, 1);
      expect(relay, isNotNull);
      final url = relay!.url;
      expect(await answers(), isTrue);

      // La TV cambia de pantalla: la página sigue.
      await pumpScreen(tester, const Scaffold(body: Text('otra')));
      await settle(tester);
      expect(await answers(), isTrue, reason: 'viva aunque se salga');

      // Al volver, el mismo código: no se abre otra.
      await pumpScreen(tester, screen());
      await settle(tester);
      expect(started, 1);
      expect(AssistantKeyPage.of('deepseek')!.relay!.url, url);

      // Y la clave que llega sin pantalla delante se comprueba igual.
      await pumpScreen(tester, const Scaffold(body: Text('otra')));
      await settle(tester);
      expect(await deliver!(_key), KeyCheck.saved);
      expect(checked, ['deepseek:$_key']);

      await tester.runAsync(AssistantKeyPage.closeAll);
      expect(await answers(), isFalse, reason: 'cerrada del todo');
      await tester.pump(const Duration(minutes: 2));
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
      expect(await assistantDailyCap.read(), 100);
    });
  });
}
