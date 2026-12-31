// El receptor en la TV (960×540 @2x), con un emisor REAL por 127.0.0.1 y el
// reproductor sustituido por una pantalla que habla por el mismo EventBus.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/cast/player_widget_cast_port.dart';
import 'package:rensi_iptv/widgets/cast/tv_receiver_host.dart';

import '../../integration/harness.dart';

/// Hace de PlayerWidget: anuncia su elemento y obedece los saltos.
class _Player extends StatefulWidget {
  const _Player(this.request);
  final CastPlayerRequest request;
  static final opened = <CastPlayerRequest>[];
  static String? playlistId;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  @override
  void initState() {
    super.initState();
    _Player.opened.add(widget.request);
    _Player.playlistId = AppState.currentPlaylist?.id;
    final bus = EventBus();
    bus.emit('player_content_item_index', widget.request.index);
    bus.emit('cast_player_playing', true);
  }

  @override
  Widget build(BuildContext context) =>
      const Focus(autofocus: true, child: Text('VIDEO'));
}

void main() {
  late CastReceiverRuntime tv;
  late GlobalKey<NavigatorState> nav;

  setUp(() async {
    await setUpHarness();
    HttpOverrides.global = null;
    _Player.opened.clear();
    nav = GlobalKey();
    tv = CastReceiverRuntime(
      navigator: () => nav.currentState,
      playerBuilder: (_, r) => _Player(r),
      advertise: false,
      useTls: false,
      preferredPort: 0,
    );
  });
  tearDown(tearDownHarness);

  /// Deja correr sockets reales y pinta.
  Future<void> live(WidgetTester t, bool Function() ok, String why) async {
    for (var i = 0; i < 150 && !ok(); i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue, reason: why);
  }

  Future<void> boot(WidgetTester t, {Widget? home}) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    // En la zona real: sus sockets no deben depender del reloj falso.
    await t.runAsync(tv.start);
    expect(tv.port, greaterThan(0));
    await pumpScreen(
        t,
        Navigator(
          key: nav,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => TvReceiverHost(
                  runtime: tv,
                  child: Scaffold(
                      body: home ??
                          Center(
                            child: FilledButton(
                                autofocus: true,
                                onPressed: () {},
                                child: const Text('INICIO')),
                          )))),
        ),
        size: null);
  }

  Future<CastSenderChannel> phone(WidgetTester t, {bool pair = true}) async {
    // Nace en la zona real: sus futuros no deben esperar al reloj falso.
    final ch = (await t.runAsync(() async {
      final ch = CastSenderChannel()
        ..localHello = CastHello(
            name: 'Pixel',
            deviceId: 'movil',
            source: castSourceKey(url: 'http://h:80', username: 'u'));
      await ch.connect('127.0.0.1', tv.port);
      if (pair) expect(await ch.pair(tv.pin), isTrue);
      return ch;
    }))!;
    return ch;
  }

  CastLoadSpec spec() => CastLoadSpec(
        contentType: 'series',
        url: 'http://h:80',
        username: 'u',
        password: 'p',
        deviceId: 'movil',
        seriesId: 'S',
        index: 0,
        source: castSourceKey(url: 'http://h:80', username: 'u'),
        queue: const [
          CastQueueItem(id: 'e1', title: 'Uno', ext: 'mkv'),
          CastQueueItem(id: 'e2', title: 'Dos', ext: 'mkv'),
        ],
      );

  Future<void> shutdown(WidgetTester t, [CastSenderChannel? ch]) async {
    await t.runAsync(() async {
      await ch?.close();
      await tv.stop();
    });
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('código: aparece si el móvil no está emparejado, retiene el foco '
      'y ATRÁS lo quita sin salir', (t) async {
    await boot(t);
    final ch = await phone(t, pair: false);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text(tv.pin), findsNothing, reason: 'sin parpadeo');
    await live(t, () => find.text(tv.pin).evaluate().isNotEmpty, 'código');
    expect(tv.status, ReceiverStatus.pairing);
    expect(t.takeException(), isNull);
    await down(t);
    await up(t);
    expect(find.text(tv.pin), findsOneWidget);
    await ok(t);
    expect(find.text(tv.pin), findsNothing);
    expect(find.text('INICIO'), findsOneWidget);
    await shutdown(t, ch);
  });

  testWidgets('envío con cola: abre en la lista real de la TV, avisa y al '
      'cerrar todo vuelve a su sitio', (t) async {
    final own = Playlist(
        id: 'lista-tv',
        name: 'Mía',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p');
    await PlaylistService.savePlaylist(own);
    await boot(t);
    final before = Playlist(
        id: 'otra', name: 'Otra', type: PlaylistType.m3u,
        createdAt: DateTime(2026));
    AppState.currentPlaylist = before;
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
    expect(_Player.playlistId, 'lista-tv');
    final r = _Player.opened.single;
    expect(r.queue.map((q) => q.url),
        ['http://h:80/series/u/p/e1.mkv', 'http://h:80/series/u/p/e2.mkv']);
    await live(t, () => find.text('Enviado desde Pixel').evaluate().isNotEmpty,
        'aviso');
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 4));
    expect(find.text('Enviado desde Pixel'), findsNothing);

    // El reproductor encadena solo: la sesión lo sigue sin reabrir.
    EventBus().emit('player_content_item_index', 1);
    await live(t, () => tv.session?.current?.id == 'e2', 'segundo');
    expect(_Player.opened, hasLength(1));

    ch.sendCommand(CmdType.stop);
    await live(t, () => find.text('VIDEO').evaluate().isEmpty, 'cierra');
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(AppState.currentPlaylist, same(before));
    expect(find.text('INICIO'), findsOneWidget);
    await shutdown(t, ch);
  });

  testWidgets('un segundo envío no apila reproductores', (t) async {
    await boot(t);
    final ch = await phone(t);
    for (var i = 0; i < 3; i++) {
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => _Player.opened.length == i + 1, 'envío $i');
    }
    ch.sendCommand(CmdType.stop);
    await live(t, () => find.text('VIDEO').evaluate().isEmpty, 'cierra');
    expect(find.text('INICIO'), findsOneWidget);
    await shutdown(t, ch);
  });

  testWidgets('cambiar de lista (se reemplaza la raíz) no apaga el receptor',
      (t) async {
    await boot(t);
    final port = tv.port;
    nav.currentState!.pushAndRemoveUntil(
        MaterialPageRoute<void>(
            builder: (_) => TvReceiverHost(
                runtime: tv, child: const Scaffold(body: Text('NUEVA')))),
        (_) => false);
    await settle(t);
    expect(tv.port, port);
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
    await shutdown(t, ch);
  });

  testWidgets('configuración: pregunta en la TV y ATRÁS la rechaza', (t) async {
    await boot(t);
    final ch = await phone(t);
    bool? answer;
    ch.onConfigResult.listen((m) => answer = m['ok'] as bool);
    await t.runAsync(() => ch.sendConfig([1, 2, 3]));
    await live(
        t,
        () => find.text('¿Recibir la configuración?').evaluate().isNotEmpty,
        'pregunta');
    expect(find.textContaining('Pixel'), findsOneWidget);
    expect(t.takeException(), isNull);
    await left(t);
    await ok(t);
    await live(t, () => answer != null, 'respuesta');
    expect(answer, isFalse);
    await shutdown(t, ch);
  });

  testWidgets('modo Mando: la cruceta y OK del móvil mueven el foco de la TV',
      (t) async {
    var pressed = '';
    await boot(t,
        home: Column(children: [
          for (final k in ['A', 'B'])
            FilledButton(
                autofocus: k == 'A',
                onPressed: () => pressed += k,
                child: Text(k)),
          const TextField(),
        ]));
    final ch = await phone(t);
    ch.sendRemoteKey('down');
    ch.sendRemoteKey('ok');
    await live(t, () => pressed.isNotEmpty, 'pulsa');
    expect(pressed, 'B');
    expect(CastRemoteInput.handle('inexistente'), isFalse);
    await t.tap(find.byType(TextField));
    await t.pump();
    ch.sendRemoteKey('text', text: 'hola');
    await live(t, () => find.text('hola').evaluate().isNotEmpty, 'escribe');
    await shutdown(t, ch);
  });

  testWidgets('avisos y Ajustes caben en 960×540 en alemán y árabe', (t) async {
    for (final lang in ['de', 'ar']) {
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      late BuildContext context;
      await pumpScreen(
          t,
          Scaffold(
              body: SingleChildScrollView(
                  child: Builder(builder: (c) {
            context = c;
            return CastSettingsSection(runtime: tv);
          }))),
          size: null,
          locale: Locale(lang));
      expect(t.takeException(), isNull);
      final toast = CastToastPresenter();
      toast.show(Overlay.of(context),
          const CastNotice(CastNoticeKind.next, detail: 'Un título larguísimo que no cabe ni de lejos en media pantalla de televisor'));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump();
      expect(t.takeException(), isNull);
      await down(t, times: 2);
      toast.dispose();
      await t.pump();
    }
  });
}
