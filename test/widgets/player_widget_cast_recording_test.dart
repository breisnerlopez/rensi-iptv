import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/phone_sender_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../integration/harness.dart';
import '../integration/player_e2e_support.dart' show installPlayerPluginFakes;

class _FakeSender extends PhoneSenderService {
  _FakeSender({this.devices = const []});
  final List<CastDevice> devices;
  final String correctPin = '123456';
  final List<String> commands = [];
  @override
  Future<List<CastDevice>> discover({Duration timeout = const Duration(seconds: 4)}) async =>
      devices;
  @override
  Future<void> connect(String host, int port, {bool secure = false}) async {}
  @override
  Future<bool> pair(String pin) async => pin == correctPin;
  @override
  Future<void> sendLoad({
    required String channelId,
    String contentType = 'live',
    required String url,
    required String username,
    required String password,
    String title = '',
    String ext = '',
    CastMeta? meta,
    int startPositionMs = 0,
    bool standalone = false,
    String pid = '',
    String deviceId = '',
    String? seriesId,
  }) async {
    loads++;
  }

  int loads = 0;
  @override
  void sendCommand(String cmd, [Map<String, dynamic> extra = const {}]) =>
      commands.add(cmd);
  @override
  Future<void> close() async {}
}

// Enviar a la tele mientras se graba aquí: la tele abre SU conexión con la
// misma cuenta, aunque sea el mismo canal. Es la segunda: se pregunta antes.
// Y al cerrar el reproductor grabando, se dice que la grabación sigue.
void main() {
  final dvr = DvrService.instance;
  late Directory dir;
  late ContentItem item;
  late _FakeSender fake;
  late CastSenderController cast;
  final stopped = <String>[];
  final realMax = RecordingSwitchPlan.maxOf;

  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() async {
    await setUpHarness(tv: false);
    stopped.clear();
    dir = Directory.systemTemp.createTempSync('grabar_tele');
    dvr
      ..internalDirectory = (() async => dir)
      ..relayStop = ((u) async {
        stopped.add(u);
        return 18800;
      })
      ..relayBusy = (_) => false;
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
        id: 'm', name: 'M', type: PlaylistType.m3u, createdAt: DateTime(2026));
    const url = 'http://127.0.0.1:1/dead.ts';
    item = ContentItem(url, 'Canal de Prueba', '', ContentType.liveStream,
        liveStream: LiveStream(
            streamId: url,
            name: 'Canal de Prueba',
            streamIcon: '',
            categoryId: 'c',
            epgChannelId: 'e',
            playlistId: 'm'));
    fake = _FakeSender(
        devices: [CastDevice(name: 'Sala', host: '10.0.0.5', port: 5000)]);
    cast = CastSenderController(senderFactory: () => fake);
  });
  tearDown(() async {
    RecordingSwitchPlan.maxOf = realMax;
    if (dvr.isRecording) await dvr.stop(null);
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    await tearDownHarness();
  });

  /// Grabando ESTE canal (por el relevo), como lo deja el servicio.
  void recording() {
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(18800, 0x47));
    dvr.debugRecording(path,
        channel: 'Canal de Prueba', key: PlayerLinks.recallKey(item));
  }

  Future<void> open(WidgetTester t) async {
    installPlayerPluginFakes(t);
    addTearDown(() async {
      if (cast.isCasting) await cast.stopCasting();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pumpWidget(ChangeNotifierProvider<CastSenderController>.value(
      value: cast,
      child: MaterialApp(
        navigatorKey: appNavigatorKey,
        locale: const Locale('es'),
        theme: AppThemes.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Center(child: Text('home'))),
      ),
    ));
    await t.pump();
    t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
        builder: (_) =>
            Scaffold(body: PlayerWidget(contentItem: item, queue: [item]))));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> steps(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  /// Desmonta todo dentro de la prueba y deja vencer lo que quede armado
  /// (avisos, la cuenta atrás de «enviar a la tele», el cierre del envío).
  Future<void> close(WidgetTester t) async {
    if (cast.isCasting) await t.runAsync(cast.stopCasting);
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 6; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(seconds: 6));
    }
  }

  Future<void> toGate(WidgetTester t) async {
    await open(t);
    for (var i = 0; i < 10; i++) {
      // El reproductor espera a que el motor (de verdad) quede libre antes de
      // abrir: necesita tiempo real, no solo el del reloj de la prueba.
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 150));
      if (t.any(find.text('¿Enviar esto a tu TV?'))) break;
    }
    expect(find.text('¿Enviar esto a tu TV?'), findsOneWidget);
  }

  final question = find.text('Estás grabando Canal de Prueba.');

  testWidgets('«Enviar a la TV» grabando: pregunta; «Quedarme aquí» ni envía '
      'ni para la grabación', (t) async {
    recording();
    await toGate(t);
    expect(question, findsNothing,
        reason: 'abrir aquí el canal que se graba no es otra conexión');
    await t.tap(find.text('Enviar a la TV'));
    await steps(t);
    expect(question, findsOneWidget);
    // Lista sin dato de conexiones: no se ofrece seguir.
    expect(find.textContaining('Seguir grabando'), findsNothing);
    await t.tap(find.text('Quedarme aquí'));
    await steps(t);
    expect(find.byType(TextField), findsNothing, reason: 'no empieza el envío');
    expect(cast.isCasting, isFalse);
    expect(fake.loads, 0);
    expect(dvr.isRecording, isTrue);
    expect(stopped, isEmpty);
    expect(find.text('¿Enviar esto a tu TV?'), findsOneWidget,
        reason: 'la elección sigue ahí');
    await close(t);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('«Enviar a la TV» grabando, «Parar y cambiar»: cierra la '
      'grabación y sigue con el envío', (t) async {
    recording();
    await toGate(t);
    await t.tap(find.text('Enviar a la TV'));
    await steps(t);
    await t.tap(find.text('Parar y cambiar'));
    await steps(t, 12);
    expect(stopped, hasLength(1));
    expect(dvr.isRecording, isFalse);
    expect(find.byType(TextField), findsOneWidget,
        reason: 'el envío sigue: pide el PIN de la tele');
    await close(t);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('«Enviar a la TV» grabando, con sitio en la cuenta: «Seguir '
      'grabando» envía sin parar la grabación', (t) async {
    RecordingSwitchPlan.maxOf = (_) async => 3;
    recording();
    await toGate(t);
    await t.tap(find.text('Enviar a la TV'));
    await steps(t);
    await t.tap(find.text('Seguir grabando (usa 2 de tus 3 conexiones)'));
    await steps(t, 12);
    expect(dvr.isRecording, isTrue);
    expect(stopped, isEmpty);
    expect(find.byType(TextField), findsOneWidget);
    await close(t);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('ya enviando a la tele, abrir otro título grabando: pregunta '
      'antes de reenviar; «Quedarme aquí» no manda nada', (t) async {
    // Primero se empareja (sin grabar), como en el camino normal.
    await toGate(t);
    await t.tap(find.text('Enviar a la TV'));
    await steps(t);
    await t.enterText(find.byType(TextField), '123456');
    await t.tap(find.text('Emparejar'));
    await steps(t, 14);
    expect(cast.isCasting, isTrue);
    final sent = fake.loads;
    final nav = appNavigatorKey.currentState!;
    nav.popUntil((r) => r.isFirst);
    await steps(t);

    // Ahora se graba aquí ese canal, y se vuelve a abrir: iría a la tele.
    recording();
    nav.push(MaterialPageRoute<void>(
        builder: (_) =>
            Scaffold(body: PlayerWidget(contentItem: item, queue: [item]))));
    await steps(t, 14);
    expect(question, findsOneWidget);
    expect(fake.loads, sent, reason: 'preguntando no se ha enviado nada');
    await t.tap(find.text('Quedarme aquí'));
    await steps(t, 10);
    expect(fake.loads, sent);
    expect(find.byType(PlayerWidget), findsNothing,
        reason: 'se vuelve a donde se estaba');
    expect(dvr.isRecording, isTrue);
    expect(stopped, isEmpty);
    await close(t);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('cerrar el reproductor del canal que se graba: la grabación '
      'sigue, y se dice', (t) async {
    recording();
    await open(t);
    expect(dvr.presenter.value, isNotNull, reason: 'la enseña este reproductor');
    appNavigatorKey.currentState!.pop();
    await steps(t, 10);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(dvr.isRecording, isTrue);
    expect(dvr.presenter.value, isNull);
    expect(stopped, isEmpty);
    expect(
        find.text('Sigue grabando Canal de Prueba. Para pararla, entra en '
            '«Grabaciones».'),
        findsOneWidget);
    await close(t);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
