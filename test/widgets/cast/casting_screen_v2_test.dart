// El mando del móvil a los tamaños reales, con una TV v2: transporte, cola,
// error, conexión perdida y minicontrol. Sin desbordes en ninguno.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/phone_sender_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';
import 'package:rensi_iptv/widgets/cast/cast_flow.dart';
import 'package:rensi_iptv/widgets/cast/cast_mini_controller.dart';
import 'package:rensi_iptv/widgets/cast/cast_queue_sheet.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_screen.dart';
import 'package:rensi_iptv/widgets/cast/casting_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeV2 extends PhoneSenderService {
  _FakeV2(this.devices);
  final List<CastDevice> devices;
  final commands = <(String, Map<String, dynamic>)>[];
  final keys = <String>[];
  final state = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  @override
  Stream<Map<String, dynamic>> get onState => state.stream;
  final refusals =
      StreamController<({String code, int ttl})>.broadcast(sync: true);
  @override
  Stream<({String code, int ttl})> get onLoadRefusal => refusals.stream;
  @override
  CastHello? get peerHello => const CastHello(
          name: 'Sala',
          deviceId: 'tv',
          caps: {
            CastCap.queue,
            CastCap.queueEdit,
            CastCap.tracks,
            CastCap.rate,
            CastCap.subExt,
            CastCap.subDelay,
            CastCap.audioDelay,
            CastCap.remote,
            CastCap.config,
          });
  @override
  bool get isV2 => true;
  @override
  Future<List<CastDevice>> discover(
          {Duration timeout = const Duration(seconds: 4)}) async =>
      devices;
  @override
  Future<void> connect(String host, int port, {bool secure = false}) async {}
  @override
  Future<bool> pair(String pin) async => pin == '123456';
  @override
  Future<void> sendQueueLoad(CastLoadSpec s) async {}
  @override
  void sendCommand(String cmd, [Map<String, dynamic> extra = const {}]) =>
      commands.add((cmd, extra));
  @override
  void sendRemoteKey(String key, {String? text}) =>
      keys.add(text == null ? key : '$key:$text');
  @override
  Future<void> close() async {}
}

class _WithVersion extends CastSenderController {
  _WithVersion(PhoneSenderService Function() f) : super(senderFactory: f);
  bool tried = false;
  @override
  CastMedia? get otherVersion => tvError == null ? null : _ep(9);
  @override
  Future<void> tryOtherVersion() async => tried = true;
}

const _long = 'Un episodio con un título verdaderamente largo para el mando';

CastMedia _ep(int i) => CastMedia(
    channelId: 'e$i',
    contentType: 'series',
    title: '$_long $i',
    seriesTitle: 'Una serie de nombre largo también',
    playlistId: 'p',
    season: 1,
    episode: i,
    durationMs: 2700000);

void main() {
  late _FakeV2 fake;
  late CastSenderController c;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ConnectivityHelper.debugIsCellularOnly = () async => false;
    AppState.currentPlaylist = Playlist(
        id: 'p',
        name: 'P',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p');
    fake = _FakeV2(
        [CastDevice(name: 'Televisor de la sala grande', host: '10.0.0.5', port: 1)]);
    c = CastSenderController(senderFactory: () => fake);
  });
  tearDown(() {
    ConnectivityHelper.debugIsCellularOnly = null;
    AppState.currentPlaylist = null;
  });

  void emit(int i, {int pos = 600000, String? error, bool playing = true}) =>
      fake.state.add(CastReceiverState(
        itemId: 'e$i',
        index: i - 1,
        count: 3,
        posMs: pos,
        durMs: 2700000,
        playing: playing,
        volume: 40,
        errorCode: error,
      ).toJson());

  Future<void> cast(WidgetTester t) async {
    await t.runAsync(() async {
      await c.beginCast(_ep(1), queue: [_ep(1), _ep(2), _ep(3)]);
      await c.submitPin('123456');
    });
    expect(c.isCasting, isTrue);
    emit(1);
  }

  Widget app(Widget home, {Locale locale = const Locale('es'), Widget? over}) =>
      ChangeNotifierProvider<CastSenderController>.value(
        value: c,
        child: MaterialApp(
          locale: locale,
          theme: AppThemes.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) =>
              Stack(children: [child!, if (over != null) over]),
          home: Scaffold(body: home),
        ),
      );

  void size(WidgetTester t, Size s, {double text = 1}) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  for (final (s, text) in [
    (const Size(390, 844), 1.0),
    (const Size(390, 844), 1.6),
    (const Size(320, 568), 1.0),
    (const Size(844, 390), 1.0),
    (const Size(1024, 768), 1.0),
  ]) {
    for (final lang in ['es', 'ar', 'de']) {
      testWidgets('mando y minicontrol sin desbordes $s ×$text $lang',
          (t) async {
        size(t, s, text: text);
        await cast(t);
        await t.pumpWidget(app(const CastingScreen(), locale: Locale(lang)));
        await t.pump();
        expect(t.takeException(), isNull);
        emit(1, error: CastErrorCode.forbidden);
        await t.pump();
        expect(t.takeException(), isNull);
        emit(1);
        await t.pumpWidget(app(const SizedBox(),
            locale: Locale(lang), over: const CastMiniController()));
        await t.pump();
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('transporte: ±10 s, pausa, siguiente; anterior también', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    await t.pumpWidget(app(const CastingScreen()));
    fake.commands.clear();
    await t.tap(find.byIcon(RensiIcons.forward10));
    expect(fake.commands.last.$1, CmdType.seek);
    expect(fake.commands.last.$2['ms'], 610000);
    await t.pump();
    await t.tap(find.byIcon(RensiIcons.back10));
    expect(fake.commands.last.$2['ms'], 600000);
    await t.tap(find.byIcon(RensiIcons.pause));
    expect(fake.commands.last.$1, CmdType.pause);
    await t.pump();
    await t.tap(find.byIcon(RensiIcons.play));
    expect(fake.commands.last.$1, CmdType.play);
    await t.tap(find.byIcon(RensiIcons.next));
    expect(fake.commands.last.$1, CmdType.jump);
    expect(fake.commands.last.$2['id'], 'e2');
    await t.tap(find.byIcon(RensiIcons.previous));
    expect(fake.commands.last.$1, CmdType.prev);
    expect(find.text('40%'), findsOneWidget);
    // Una orden de volumen o posición pendiente no debe sobrevivir al test.
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('cola: ver, saltar y quitar', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    await t.pumpWidget(app(const CastingScreen()));
    await t.tap(find.text('1 de 3'));
    await t.pumpAndSettle();
    expect(find.byType(CastQueueSheet), findsOneWidget);
    fake.commands.clear();
    await t.tap(find.byIcon(RensiIcons.close).last);
    await t.pump();
    expect(fake.commands.last.$1, CmdType.queueRemove);
    expect(fake.commands.last.$2['id'], 'e3');
    expect(c.queue, hasLength(2));
    await t.tap(find.text('$_long 2'));
    await t.pumpAndSettle();
    expect(fake.commands.last.$1, CmdType.jump);
    expect(fake.commands.last.$2['id'], 'e2');
    expect(find.byType(CastQueueSheet), findsNothing);
  });

  testWidgets('cerca del final anuncia el siguiente', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    await t.pumpWidget(app(const CastingScreen()));
    expect(find.text('A continuación'), findsNothing);
    emit(1, pos: 2670000);
    await t.pump();
    expect(find.text('A continuación'), findsOneWidget);
  });

  testWidgets('error de la TV: explica y ofrece reintentar', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    await t.pumpWidget(app(const CastingScreen()));
    emit(1, error: CastErrorCode.notFound, playing: false);
    await t.pump();
    expect(find.textContaining('ya no tiene este vídeo'), findsOneWidget);
    await t.ensureVisible(find.text('Reintentar'));
    await t.tap(find.text('Reintentar'));
    expect(fake.commands.last.$1, CmdType.play);
  });

  testWidgets('la TV pide su PIN para lo enviado: se dice dónde escribirlo y '
      'cuánto queda; si no se da, se avisa y deja de esperar', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    final said = <CastMessageKind>[];
    // En la zona real: el controlador nació fuera del reloj de la prueba.
    await t.runAsync(
        () async => c.messages.listen((m) => said.add(m.kind)));
    await t.pumpWidget(app(const CastingScreen()));
    fake.refusals.add((code: CastErrorCode.parental, ttl: 75));
    await t.pump();
    expect(find.textContaining('Escribe el PIN en '), findsOneWidget);
    expect(find.textContaining('Quedan 7'), findsOneWidget);
    await t.pump(const Duration(seconds: 2)); // repinta cada segundo
    expect(said, isEmpty);

    fake.refusals.add((code: CastErrorCode.parental, ttl: 0));
    await t.pump();
    expect(find.textContaining('Escribe el PIN en '), findsNothing);
    fake.refusals.add((code: CastErrorCode.locked, ttl: 0));
    fake.refusals.add((code: CastErrorCode.busy, ttl: 0));
    fake.refusals.add((code: CastErrorCode.rejected, ttl: 0));
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)));
    expect(said, [
      CastMessageKind.refusedParental,
      CastMessageKind.refusedLocked,
      CastMessageKind.refusedBusy,
      CastMessageKind.notSent,
    ]);
  });

  testWidgets('la TV pide su PIN y se da: al sonar, el aviso se va solo',
      (t) async {
    size(t, const Size(390, 844));
    await t.runAsync(() async {
      await c.beginCast(_ep(1), queue: [_ep(1), _ep(2), _ep(3)]);
      await c.submitPin('123456');
    });
    await t.pumpWidget(app(const CastingScreen()));
    fake.refusals.add((code: CastErrorCode.parental, ttl: 75));
    await t.pump();
    expect(find.textContaining('Escribe el PIN en '), findsOneWidget);
    emit(1);
    await t.pump();
    expect(find.textContaining('Escribe el PIN en '), findsNothing);
  });

  testWidgets('«¿Sigues ahí?» y «Otra versión» en el tamaño más estrecho',
      (t) async {
    size(t, const Size(320, 568), text: 1.3);
    c = _WithVersion(() => fake);
    await cast(t);
    await t.pumpWidget(app(const CastingScreen()));
    fake.state.add(const CastReceiverState(
            itemId: 'e1', count: 3, posMs: 1000, durMs: 2700000, asking: true)
        .toJson());
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('¿Sigues ahí?'), findsOneWidget);
    await t.ensureVisible(find.text('Seguir viendo'));
    await t.tap(find.text('Seguir viendo'));
    await t.pump();
    expect(fake.commands.last.$1, CmdType.stillThere);
    expect(fake.commands.last.$2, {'on': true});
    expect(find.text('¿Sigues ahí?'), findsNothing);
    emit(1, error: CastErrorCode.unsupported);
    await t.pump();
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('Otra versión'));
    await t.tap(find.text('Otra versión'));
    expect((c as _WithVersion).tried, isTrue);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('selector: varias TV, ayuda y dirección no válida', (t) async {
    size(t, const Size(390, 844));
    fake.devices.add(CastDevice(name: 'Dormitorio', host: '10.0.0.6', port: 1));
    await t.runAsync(() => c.beginCast(_ep(1)));
    expect(c.phase, CastPhase.devicesFound);
    await t.pumpWidget(app(const CastDeviceSheet()));
    expect(find.text('Dormitorio'), findsOneWidget);
    expect(find.text('Pedirá un código'), findsNWidgets(2));
    await t.tap(find.text('No veo mi TV'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'mi tele/x');
    await t.ensureVisible(find.text('Conectar'));
    await t.tap(find.text('Conectar'));
    await t.pump();
    expect(find.text('Esa dirección no es válida'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('código: al escribir la sexta cifra se envía solo', (t) async {
    size(t, const Size(390, 844));
    await t.runAsync(() => c.beginCast(_ep(1)));
    expect(c.phase, CastPhase.pairing);
    await t.pumpWidget(app(const CastDeviceSheet()));
    await t.enterText(find.byType(TextField), '999999');
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('Código incorrecto. Inténtalo de nuevo.'), findsOneWidget);
    expect(c.isCasting, isFalse);
    await t.enterText(find.byType(TextField), '123456');
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    expect(c.isCasting, isTrue);
  });

  testWidgets('modo Mando: teclas y texto', (t) async {
    size(t, const Size(390, 844));
    await cast(t);
    await t.pumpWidget(app(CastRemoteScreen(controller: c)));
    await t.tap(find.byIcon(RensiIcons.chevronUp));
    await t.tap(find.text('OK'));
    await t.tap(find.byIcon(RensiIcons.back));
    await t.enterText(find.byType(TextField), 'hola');
    await t.tap(find.byIcon(RensiIcons.check));
    expect(fake.keys, ['up', 'ok', 'back', 'text:hola', 'enter']);
    expect(t.takeException(), isNull);
  });
}
