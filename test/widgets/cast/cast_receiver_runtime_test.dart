// El receptor en la TV (960×540 @2x), con un emisor REAL por 127.0.0.1 y el
// reproductor sustituido por una pantalla que habla por el mismo EventBus.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart'
    show RensiButtonStyle, RensiDialogAction, RensiListRow, showRensiDialog;
import 'package:rensi_iptv/l10n/app_localizations_es.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/widgets/tv_only_checks.dart';
import 'package:rensi_iptv/widgets/tv_only_guard.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_load_gate.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_background.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_pages.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/cast/handoff_host.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/cast/player_widget_cast_port.dart';
import 'package:rensi_iptv/widgets/cast/tv_receiver_host.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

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

/// El reproductor propio de la TV: al destruirse guarda en la lista activa.
class _Local extends PlayerWidget {
  _Local() : super(contentItem: _item);
  static final _item = ContentItem('l1', 'Local', '', ContentType.vod);
  static String? savedIn;
  @override
  State<PlayerWidget> createState() => _LocalState();
}

class _LocalState extends State<PlayerWidget> {
  @override
  void dispose() {
    _Local.savedIn = AppState.currentPlaylist?.id;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const Focus(autofocus: true, child: Text('LOCAL'));
}

/// Rensi detrás de otra app.
class _Hidden extends CastReceiverBackground {
  bool front = false, allowed = false;
  int opens = 0;

  /// El servicio en primer plano está puesto.
  bool service = false;
  @override
  Future<bool> keepAlive(
          {required String title,
          required String text,
          required String channel,
          required String channelDescription}) async =>
      service = true;
  @override
  Future<void> release() async => service = false;
  @override
  bool get inFront => front;
  @override
  Future<bool> bringToFront() async {
    opens++;
    return front = front || allowed;
  }
}

final _es = AppLocalizationsEs();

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

  testWidgets('configuración: el foco nace en «Rechazar» y el Modo Mando no contesta', (t) async {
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
    // El propio móvil que la envía no puede aceptarla.
    for (final k in ['right', 'ok', 'back', 'left', 'ok']) {
      ch.sendRemoteKey(k);
    }
    await live(t, () => true, 'llegan');
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(answer, isNull);
    expect(find.text('¿Recibir la configuración?'), findsOneWidget);
    await ok(t);
    await live(t, () => answer != null, 'respuesta');
    expect(answer, isFalse);
    await shutdown(t, ch);
  });

  testWidgets('la TV reproducía lo suyo: se cierra antes de abrir el envío, '
      'guarda en su lista y al acabar se vuelve a donde estaba', (t) async {
    await PlaylistService.savePlaylist(Playlist(
        id: 'lista-tv',
        name: 'Mía',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p'));
    await boot(t);
    AppState.currentPlaylist = Playlist(
        id: 'otra', name: 'Otra', type: PlaylistType.m3u,
        createdAt: DateTime(2026));
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('FICHA'))));
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: _Local())));
    await settle(t);
    nav.currentState!.push(RawDialogRoute<void>(
        pageBuilder: (_, __, ___) => const Text('PANEL')));
    await settle(t);
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => _Player.opened.isNotEmpty, 'abre');
    expect(find.byType(_Local, skipOffstage: false), findsNothing);
    expect(_Local.savedIn, 'otra', reason: 'guardó antes de cambiar de lista');
    expect(_Player.playlistId, 'lista-tv');
    ch.sendCommand(CmdType.stop);
    await live(t, () => find.text('VIDEO').evaluate().isEmpty, 'cierra');
    await settle(t);
    expect(find.text('FICHA'), findsOneWidget);
    expect(find.text('PANEL'), findsNothing);
    await shutdown(t, ch);
  });

  testWidgets('enviar y detener enseguida: no queda nada reproduciendo',
      (t) async {
    await boot(t);
    final ch = await phone(t);
    await t.runAsync(() async {
      await ch.sendQueueLoad(spec());
      ch.sendCommand(CmdType.stop);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('VIDEO'), findsNothing);
    expect(tv.session!.isActive, isFalse);
    expect(find.text('INICIO'), findsOneWidget);
    await shutdown(t, ch);
  });

  testWidgets('con un vídeo propio en marcha el código es una tarjeta',
      (t) async {
    PlayerState.isPlayerActive = true;
    addTearDown(() => PlayerState.isPlayerActive = false);
    await boot(t);
    final ch = await phone(t, pair: false);
    await live(t, () => find.text(tv.pin).evaluate().isNotEmpty, 'código');
    expect(find.text('INICIO'), findsOneWidget, reason: 'no tapa');
    expect(find.text('Cerrar'), findsNothing);
    await shutdown(t, ch);
  });

  testWidgets('teléfonos emparejados: se llega con el mando desde el código, y '
      'olvidar los desconecta y cambia el código', (t) async {
    await boot(t);
    final a = await phone(t);
    var gone = false;
    a.onDisconnected = () => gone = true;
    await live(t, () => tv.trustedPhones.any((p) => p.name == 'Pixel'), 'A');
    final b = await phone(t, pair: false);
    final code = tv.pin;
    await live(t, () => find.text(code).evaluate().isNotEmpty, 'código');
    await down(t);
    await ok(t);
    await settle(t);
    expect(find.text('Pixel'), findsOneWidget);
    expect(t.takeException(), isNull);
    // Nombre · estado · abrirse sola · primer teléfono.
    for (var i = 0; i < 4 && tv.trustedPhones.isNotEmpty; i++) {
      await down(t);
      final focused = FocusManager.instance.primaryFocus!.context!;
      final tile = focused.findAncestorWidgetOfExactType<RensiListRow>();
      if (tile?.title == 'Pixel') {
        await ok(t);
      }
    }
    expect(tv.trustedPhones, isEmpty);
    await live(t, () => gone, 'se desconecta');
    expect(tv.pin, isNot(code));
    await t.runAsync(b.close);
    await shutdown(t, a);
  });

  testWidgets('olvidar con el código a la vista enseña el nuevo', (t) async {
    await boot(t);
    final a = await phone(t);
    await live(t, () => tv.trustedPhones.any((p) => p.name == 'Pixel'), 'A');
    final b = await phone(t, pair: false);
    final code = tv.pin;
    await live(t, () => find.text(code).evaluate().isNotEmpty, 'código');
    await t.runAsync(tv.forgetAll);
    await t.pump();
    expect(tv.pin, isNot(code));
    expect(find.text(code), findsNothing);
    expect(find.text(tv.pin), findsOneWidget);
    expect(await t.runAsync(() => b.pair(tv.pin)), isTrue);
    await t.runAsync(a.close);
    await shutdown(t, b);
  });

  testWidgets('escucha solo en la red local y la sigue si cambia, sin cortar lo '
      'que se ve', (t) async {
    InternetAddress? lan = InternetAddress('127.0.0.2');
    final changes = StreamController<Object?>.broadcast();
    tv = CastReceiverRuntime(
      navigator: () => nav.currentState,
      playerBuilder: (_, r) => _Player(r),
      advertise: false,
      useTls: false,
      preferredPort: 0,
      lanAddresses: () async => [if (lan != null) lan!],
      networkChanges: changes.stream,
    );
    await boot(t);
    Future<bool?> reach(String host, int port) => t.runAsync(() async {
          try {
            (await Socket.connect(host, port)).destroy();
            return true;
          } on SocketException {
            return false;
          }
        });
    expect(await reach('127.0.0.2', tv.port), isTrue);
    expect(await reach('127.0.0.1', tv.port), isFalse, reason: 'ni otra');
    final ch = (await t.runAsync(() async {
      final ch = CastSenderChannel()
        ..localHello = const CastHello(name: 'Pixel', deviceId: 'movil');
      await ch.connect('127.0.0.2', tv.port);
      expect(await ch.pair(tv.pin), isTrue);
      await ch.sendQueueLoad(spec());
      return ch;
    }))!;
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');

    lan = null; // se va la wifi
    await t.runAsync(tv.checkNetwork);
    expect(tv.address, isEmpty);
    expect(tv.port, 0);
    lan = InternetAddress('127.0.0.3'); // vuelve con otra dirección
    changes.add(null);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await live(t, () => tv.address.startsWith('127.0.0.3'), 'reenlaza');
    expect(find.text('VIDEO'), findsOneWidget);
    expect(_Player.opened, hasLength(1));
    final again = await t.runAsync(() async {
      final back = CastSenderChannel()
        ..localHello = const CastHello(name: 'Pixel', deviceId: 'movil');
      await back.connect('127.0.0.3', tv.port);
      final ok = await back.resume(ch.issuedToken!);
      await back.close();
      return ok;
    });
    expect(again, isTrue);
    unawaited(changes.close());
    await shutdown(t, ch);
  });

  testWidgets('sin red al arrancar, empieza en cuanto la hay', (t) async {
    InternetAddress? lan;
    final changes = StreamController<Object?>.broadcast();
    tv = CastReceiverRuntime(
      navigator: () => nav.currentState,
      advertise: false,
      useTls: false,
      preferredPort: 0,
      lanAddresses: () async => [if (lan != null) lan!],
      networkChanges: changes.stream,
    );
    await t.runAsync(tv.start);
    expect(tv.port, 0);
    lan = InternetAddress.loopbackIPv4;
    await t.runAsync(tv.checkNetwork);
    expect(tv.port, greaterThan(0));
    unawaited(changes.close());
    await shutdown(t);
  });

  // Antes, volver a emparejarse retiraba el pase anterior del mismo id. El
  // id lo declara quien llega: cualquiera recién emparejado podía echar así a
  // otro aparato. Ahora el pase viejo se queda hasta «Olvidar».
  testWidgets('volver a emparejarse no anula el pase de nadie', (t) async {
    await boot(t);
    final first = await phone(t);
    await live(t, () => tv.trustedPhones.any((p) => p.name == 'Pixel'), '1');
    final second = await phone(t);
    await live(
        t,
        () => tv.trustedPhones
            .any((p) => p.token == second.issuedToken && p.name == 'Pixel'),
        '2');
    expect(tv.trustedPhones, hasLength(2));
    final accepted = await t.runAsync(() async {
      final ch = CastSenderChannel();
      await ch.connect('127.0.0.1', tv.port);
      final ok = await ch.resume(first.issuedToken!);
      await ch.close();
      return ok;
    });
    expect(accepted, isTrue);
    await t.runAsync(first.close);
    await shutdown(t, second);
  });

  testWidgets('volver a emparejarse DEMOSTRANDO el pase viejo lo retira: queda '
      'una entrada, y el viejo ya no entra; el de otro aparato sigue',
      (t) async {
    await boot(t);
    final first = await phone(t);
    final old = first.issuedToken!;
    final other = await phone(t);
    await t.runAsync(first.close);
    final again = await phone(t);
    await live(t, () => tv.trustedPhones.length == 3, 'tres pases');
    // Con la prueba de OTRO pase viejo que no tiene, no retira nada.
    await t.runAsync(() => again.call(kPassRetireOrder,
        {'p': passRetireProof('inventado', again.issuedToken!)}));
    expect(tv.trustedPhones, hasLength(3));
    await t.runAsync(() => again.retireOldPass(old));
    await live(t, () => tv.trustedPhones.length == 2, 'retirado');
    expect([for (final p in tv.trustedPhones) p.token],
        unorderedEquals([other.issuedToken, again.issuedToken]));
    final accepted = await t.runAsync(() async {
      final ch = CastSenderChannel();
      await ch.connect('127.0.0.1', tv.port);
      final ok = await ch.resume(old);
      await ch.close();
      return ok;
    });
    expect(accepted, isFalse, reason: 'el pase viejo ya no vale');
    await t.runAsync(other.close);
    await shutdown(t, again);
  });

  testWidgets('al actualizar no reviven los emparejamientos ya caducados',
      (t) async {
    int ago(int days) => DateTime.now()
        .subtract(Duration(days: days))
        .millisecondsSinceEpoch;
    FlutterSecureStorage.setMockInitialValues({
      'cast.tv.tokens':
          '[{"t":"viejo","iat":${ago(20)}},{"t":"vale","iat":${ago(2)}}]'
    });
    await t.runAsync(tv.start);
    expect(tv.trustedPhones.map((p) => p.token), ['vale']);
    // Ya migrado: la antigüedad deja de importar.
    await t.runAsync(() => const FlutterSecureStorage().write(
        key: 'cast.tv.tokens', value: '[{"t":"vale","iat":${ago(300)}}]'));
    await t.runAsync(tv.start);
    expect(tv.trustedPhones.map((p) => p.token), ['vale']);
    await shutdown(t);
  });

  testWidgets('«¿Sigues ahí?»: tras tres episodios sin tocar nada pregunta en la '
      'TV; contesta el mando o el móvil', (t) async {
    await boot(t);
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(CastLoadSpec(
          contentType: 'series',
          url: 'http://h:80',
          username: 'u',
          password: 'p',
          deviceId: 'movil',
          queue: [
            for (var i = 0; i < 9; i++) CastQueueItem(id: 'e$i', title: 'E$i')
          ],
        )));
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
    var paused = 0;
    final sub = EventBus().on<bool>('cast_play_pause').listen((_) => paused++);
    var at = 0;
    Future<void> watchThree() async {
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1100)));
        EventBus().emit('cast_player_position', {'pos': 60000, 'dur': 60000});
        await live(t, () => tv.session!.state.posMs == 60000, 'final');
        EventBus().emit('player_content_item_index', ++at);
        await live(t, () => tv.session!.index == at, 'avanza');
      }
    }

    await watchThree();
    await live(t, () => find.text('¿Sigues ahí?').evaluate().isNotEmpty, '1');
    expect(t.takeException(), isNull);
    // Al encadenar el motor no repite «reproduciendo»: solo hay posición.
    EventBus().emit('cast_player_position', {'pos': 300, 'dur': 60000});
    await live(t, () => paused == 1, 'pausa');
    EventBus().emit('cast_player_playing', false);
    await live(t, () => !tv.session!.state.playing, 'en pausa');
    await ok(t);
    await live(t, () => paused == 2, 'reanuda');
    EventBus().emit('cast_player_playing', true);
    await live(t, () => tv.session!.state.playing, 'suena');
    expect(find.text('¿Sigues ahí?'), findsNothing);

    await watchThree();
    await live(t, () => find.text('¿Sigues ahí?').evaluate().isNotEmpty, '2');
    ch.sendCommand(CmdType.stillThere, {'on': false});
    await live(t, () => find.text('VIDEO').evaluate().isEmpty, 'cierra');
    await settle(t);
    expect(find.text('¿Sigues ahí?'), findsNothing);
    expect(find.text('INICIO'), findsOneWidget);
    unawaited(sub.cancel());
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

  testWidgets('modo Mando con una pregunta solo-TV en pantalla: la tecla del '
      'móvil no se aplica y el móvil recibe el aviso; después vuelve a mandar',
      (t) async {
    var pressed = '';
    TvOnlyPrompts.reset();
    CastRemoteInput.debugForgetNotice();
    addTearDown(TvOnlyPrompts.reset);
    await boot(t,
        home: FilledButton(
            autofocus: true,
            onPressed: () => pressed += 'A',
            child: const Text('A')));
    final ch = await phone(t);
    var notices = 0;
    final sub = ch.onRemoteBusy.listen((_) => notices++);
    final prompt = TvOnlyPrompts.enter('pregunta del asistente');
    ch.sendRemoteKey('ok');
    ch.sendRemoteKey('ok');
    await live(t, () => notices > 0, 'aviso al móvil');
    expect(pressed, isEmpty, reason: 'la tecla no se aplicó');
    expect(notices, 1, reason: 'un aviso, no uno por tecla');
    TvOnlyPrompts.leave(prompt);
    ch.sendRemoteKey('ok');
    await live(t, () => pressed.isNotEmpty, 'vuelve a mandar');
    expect((pressed, notices), ('A', 1));
    unawaited(sub.cancel());
    await shutdown(t, ch);
  });

  // ── Ataque: un aparato emparejado usa el Modo Mando para saltarse lo que
  // solo decide quien está delante de la TV (emisor real por 127.0.0.1). ──

  group('el mando del móvil no se salta las protecciones:', () {
    late String pressed;
    late int notices;
    late CastSenderChannel ch;
    StreamSubscription<void>? sub;

    Future<void> arrange(WidgetTester t) async {
      pressed = '';
      notices = 0;
      TvOnlyPrompts.reset();
      installTvOnlyChecks(); // lo que hace main.dart
      CastRemoteInput.debugForgetNotice();
      addTearDown(() {
        TvOnlyPrompts.reset();
        AppLock.set(false);
      });
      await boot(t,
          home: FilledButton(
              autofocus: true,
              onPressed: () => pressed += 'A',
              child: const Text('A')));
      ch = await phone(t);
      sub = ch.onRemoteBusy.listen((_) => notices++);
      // Testigo: emparejado y sin nada delante, el móvil SÍ maneja la TV.
      ch.sendRemoteKey('ok');
      await live(t, () => pressed == 'A', 'el Modo Mando publicado sigue vivo');
    }

    /// Manda [keys] y espera al aviso «Contesta en la TV»: la prueba de que
    /// la TV las recibió y las negó.
    Future<void> refused(WidgetTester t, List<String> keys, String why) async {
      CastRemoteInput.debugForgetNotice();
      final before = notices;
      for (final k in keys) {
        ch.sendRemoteKey(k, text: k == 'text' ? '1234' : null);
      }
      await live(t, () => notices > before, 'aviso al móvil: $why');
      // Margen para las que vinieran detrás en la misma ráfaga.
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 50));
      expect(pressed, 'A', reason: why);
    }

    Future<void> finish(WidgetTester t) async {
      unawaited(sub?.cancel());
      await shutdown(t, ch);
    }

    testWidgets('app cerrada con PIN → ninguna tecla', (t) async {
      await arrange(t);
      AppLock.set(true);
      await refused(t, ['ok', 'down', 'ok', 'enter', 'back', 'text'],
          'la app está cerrada');
      expect(find.text(_es.seg_confirm_with_tv_remote), findsNothing,
          reason: 'sobre la pantalla de bloqueo no se pinta nada');
      AppLock.set(false);
      ch.sendRemoteKey('ok');
      await live(t, () => pressed == 'AA', 'abierta, vuelve a mandar');
      pressed = 'A';
      await finish(t);
    });

    testWidgets('pase sin permiso de manejar, o mando apagado por el dueño → '
        'ninguna tecla', (t) async {
      await arrange(t);
      final pass = tv.sessions.all.single;
      expect(tv.sessions.setAllowed(pass.id, {}), isTrue);
      await refused(t, ['ok', 'ok'], 'su pase no puede manejar');
      expect(tv.sessions.setAllowed(pass.id, {HubPermission.control}), isTrue);
      ch.sendRemoteKey('ok');
      await live(t, () => pressed == 'AA', 'con permiso, manda');
      pressed = 'A';
      final prefs = await t.runAsync(SharedPreferences.getInstance);
      await t.runAsync(() => prefs!.setBool('companion_control', false));
      expect(tv.remoteKeysOn, isFalse);
      await refused(t, ['ok', 'ok'], '«Conectar el móvil» apagado a propósito');
      await t.runAsync(() => prefs!.remove('companion_control'));
      await finish(t);
    });

    testWidgets('confirmación destructiva abierta con el foco en «Borrar» → el '
        'OK del móvil no borra; la TV lo dice y el mando de la TV sí',
        (t) async {
      await arrange(t);
      bool? erased;
      unawaited(showRensiDialog<bool>(nav.currentContext!,
          title: '¿Borrar todos los datos?',
          actions: const [
            RensiDialogAction(label: 'Cancelar', value: false),
            RensiDialogAction(
                label: 'Borrar',
                value: true,
                autofocus: true,
                style: RensiButtonStyle.destructive),
          ]).then((v) => erased = v));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Borrar'), findsOneWidget);
      await refused(t, ['ok', 'enter', 'back'], 'es una confirmación destructiva');
      expect(erased, isNull, reason: 'ni aceptada ni cerrada desde el móvil');
      expect(find.text(_es.seg_confirm_with_tv_remote), findsOneWidget,
          reason: 'aviso breve en la TV');
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 400));
      expect(erased, isTrue, reason: 'el mando de la TV sí');
      await t.pump(const Duration(seconds: 6)); // se va el aviso
      await finish(t);
    });

    testWidgets('una ráfaga «bajar, OK» hacia una fila delicada: el OK se juzga '
        'con el foco ya en la fila y no la pulsa', (t) async {
      pressed = '';
      notices = 0;
      TvOnlyPrompts.reset();
      installTvOnlyChecks();
      CastRemoteInput.debugForgetNotice();
      addTearDown(TvOnlyPrompts.reset);
      await boot(t,
          home: Column(children: [
            FilledButton(
                autofocus: true,
                onPressed: () => pressed += 'A',
                child: const Text('A')),
            TvOnlyGuard.whenFocused(
              reason: 'quitar el PIN',
              child: FilledButton(
                  onPressed: () => pressed += 'PIN',
                  child: const Text('Quitar el PIN')),
            ),
          ]));
      ch = await phone(t);
      sub = ch.onRemoteBusy.listen((_) => notices++);
      for (var i = 0; i < 5; i++) {
        ch.sendRemoteKey('down');
        ch.sendRemoteKey('ok');
        ch.sendRemoteKey('up');
      }
      await live(t, () => notices > 0, 'la TV negó el OK');
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump(const Duration(milliseconds: 50));
      expect(pressed, isNot(contains('PIN')));
      await finish(t);
    });
  });

  testWidgets('los pases de la versión publicada conservan el Modo Mando; los '
      'que el dueño ya recortó, no lo recuperan', (t) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    FlutterSecureStorage.setMockInitialValues({
      'cast.tv.tokens.version': '2',
      'cast.tv.tokens': '[{"t":"publicado","iat":$now},'
          '{"t":"recortado","iat":$now,"can":["send"]}]'
    });
    await t.runAsync(tv.start);
    Set<String>? can(String token) => tv.sessions.find(token)?.allowed;
    expect(can('publicado'), HubPermission.all);
    expect(can('recortado'), {HubPermission.send});
    // Queda guardado con su lista: la próxima vez ya manda lo que haya.
    await live(t, () => true, '');
    final raw = await t.runAsync<String?>(
        () => const FlutterSecureStorage().read(key: 'cast.tv.tokens'));
    final saved = jsonDecode(raw!) as List;
    expect(saved.every((e) => (e as Map)['can'] is List), isTrue);
    await shutdown(t);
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

  testWidgets('con otra app delante: sin permiso lo dice y no suena nada; con '
      'permiso se abre', (t) async {
    final hidden = _Hidden();
    tv = CastReceiverRuntime(
      navigator: () => nav.currentState,
      playerBuilder: (_, r) => _Player(r),
      advertise: false,
      useTls: false,
      preferredPort: 0,
      background: hidden,
    );
    await boot(t);
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => tv.session!.state.errorCode != null, 'avisa');
    expect(tv.session!.state.errorCode, CastErrorCode.tvClosed);
    expect(_Player.opened, isEmpty);

    hidden.allowed = true;
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
    expect(hidden.front, isTrue);

    // En pausa detrás de otra app: reanudar la trae delante antes de sonar.
    var toggles = 0;
    final sub = EventBus().on<Object?>('cast_play_pause').listen((_) {
      toggles++;
    });
    EventBus().emit('cast_player_playing', false);
    hidden
      ..front = false
      ..allowed = false;
    await t.pump();
    ch.sendCommand(CmdType.play);
    await live(t, () => hidden.opens >= 3, 'lo intenta');
    expect(toggles, 0);
    hidden.allowed = true;
    ch.sendCommand(CmdType.play);
    await live(t, () => toggles == 1, 'reanuda');
    unawaited(sub.cancel());
    await shutdown(t, ch);
  });

  testWidgets('una lista añadida con el receptor ya en marcha es la que cuenta',
      (t) async {
    await boot(t);
    await t.runAsync(() => PlaylistService.savePlaylist(Playlist(
        id: 'nueva',
        name: 'Nueva',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p')));
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    final ch = await phone(t);
    await t.runAsync(() => ch.sendQueueLoad(spec()));
    await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
    expect(_Player.playlistId, 'nueva');
    await shutdown(t, ch);
  });

  testWidgets('el servicio vive solo con teléfonos emparejados y la recepción '
      'encendida', (t) async {
    final hidden = _Hidden()..front = true;
    tv = CastReceiverRuntime(
      navigator: () => nav.currentState,
      playerBuilder: (_, r) => _Player(r),
      advertise: false,
      useTls: false,
      preferredPort: 0,
      background: hidden,
    );
    await boot(t);
    expect(hidden.service, isFalse, reason: 'nadie emparejado');
    final ch = await phone(t);
    expect(hidden.service, isTrue);

    await t.runAsync(() => tv.setEnabled(false));
    expect(hidden.service, isFalse);
    expect(tv.port, 0, reason: 'nada a la escucha');
    await t.runAsync(() => tv.ensureStarted());
    await t.runAsync(() => tv.start());
    expect(tv.port, 0, reason: 'apagado se queda apagado');

    final reopened = CastReceiverRuntime(
      navigator: () => nav.currentState,
      advertise: false,
      useTls: false,
      preferredPort: 0,
      background: _Hidden(),
    );
    await t.runAsync(reopened.ensureStarted);
    expect(reopened.port, 0);
    expect(reopened.trustedPhones, hasLength(1),
        reason: 'los emparejados se siguen viendo con todo apagado');
    reopened.dispose();

    await t.runAsync(() => tv.setEnabled(true));
    expect(tv.port, greaterThan(0));
    expect(hidden.service, isTrue);
    await t.runAsync(tv.forgetAll);
    expect(hidden.service, isFalse);
    await shutdown(t, ch);
  });

  testWidgets('otro teléfono emparejado no puede preguntar por lo que suena si '
      'es de una categoría bloqueada', (t) async {
    await PlaylistService.savePlaylist(Playlist(
        id: 'tv',
        name: 'TV',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
        url: 'http://h:80',
        username: 'u',
        password: 'p'));
    for (final (cat, visible) in [('candado', false), ('normal', true)]) {
      await harnessDb.customStatement('DELETE FROM series_streams');
      await harnessDb.customStatement(
          'INSERT INTO series_streams (series_id, name, category_id, '
          "playlist_id) VALUES ('S', 'Serie', '$cat', 'tv')");
      await UserPreferences.setLockedCategories(['candado']);
      await boot(t);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');

      final asked = <String>[], ownAsked = <String>[];
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro');
        c.onQueue.listen((q) => asked.add('$q'));
        owner.onQueue.listen((q) => ownAsked.add('$q'));
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        return c;
      }))!;
      ownAsked.clear();
      other.sendCommand(CmdType.getQueue);
      owner.sendCommand(CmdType.getQueue);
      await live(t, () => ownAsked.isNotEmpty, 'el dueño sí');
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)));
      expect(asked.join(), visible ? contains('Uno') : isEmpty);
      await t.runAsync(other.close);
      await shutdown(t, owner);
    }
  });

  testWidgets('avisos de pases: «escribiendo el código» al llegar alguien sin '
      'emparejar, y «conectado» con su nombre al emparejarse', (t) async {
    // El desconocido se va antes de que salga la tarjeta del código: aquí
    // solo importan los avisos.
    final got = <String>[];
    var name = '';
    // Se escucha en la zona real, como los sockets que los provocan.
    await t.runAsync(() async {
      tv.sessions.notices.listen((n) {
        got.add(n.kind);
        if (n.kind == HubNotice.connected) name = n.name;
      });
    });
    await boot(t);
    final stranger = await phone(t, pair: false);
    await live(t, () => got.contains(HubNotice.typing), 'escribiendo');
    expect(got, isNot(contains(HubNotice.connected)));
    await t.runAsync(stranger.close);
    final ch = await phone(t);
    await live(t, () => got.contains(HubNotice.connected), 'conectado');
    expect(name, 'Pixel');
    expect(got.where((k) => k == HubNotice.typing).length, 2,
        reason: 'una vez por aparato que llega');
    await shutdown(t, ch);
  });

  testWidgets('el QR de la página, de extremo a extremo: lo que codifica abre '
      'la página, empareja UNA vez, da su pase al navegador y por él se piden '
      'órdenes; «Olvidar» lo corta', (t) async {
    CastReceiverRuntime.hubAddressesForTests = [InternetAddress.loopbackIPv4];
    addTearDown(() => CastReceiverRuntime.hubAddressesForTests = null);
    await t.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('companion_web', true);
      await prefs.setBool('cast_handoff', true);
    });
    await boot(t);
    tv.hub.gate.pages = HubPages({
      '/index.html':
          HubPage('text/html; charset=utf-8', utf8.encode('<h1>Rensi</h1>')),
    }).call;

    await t.runAsync(() async {
      final invite = (await tv.hub.invite())!;
      final qr = invite.uri;
      expect(qr.host, '127.0.0.1');
      expect(qr.fragment, startsWith('s='), reason: 'el secreto, tras #');
      final secret = qr.fragment.substring(2);
      final base = qr.replace(fragment: '');
      final origin = 'http://${qr.host}:${qr.port}';
      final http = HttpClient();

      // El navegador abre lo que dice el QR (sin el #, que no viaja).
      final page = await (await http.getUrl(base.replace(path: '/'))).close();
      expect(page.statusCode, 200);
      expect(await utf8.decodeStream(page), contains('Rensi'));

      Future<HttpClientResponse> pair() async {
        final req = await http.postUrl(base.replace(path: '/api/v1/pair'));
        req.headers
          ..set('origin', origin)
          ..set('content-type', 'application/json');
        req.add(utf8.encode(jsonEncode({'s': secret, 'name': 'Portátil'})));
        return req.close();
      }

      final paired = await pair();
      expect(paired.statusCode, 200);
      final cookie =
          paired.headers[HttpHeaders.setCookieHeader]!.first.split(';').first;
      await paired.drain<void>();
      expect(tv.sessions.all.where((s) => s.role == CommandRole.web),
          hasLength(1));

      // La misma invitación no vale dos veces.
      final again = await pair();
      expect(again.statusCode, isNot(200));
      await again.drain<void>();

      final me = await http.getUrl(base.replace(path: '/api/v1/me'));
      me.headers.set('cookie', cookie);
      final meRes = await me.close();
      expect(meRes.statusCode, 200);
      final who = jsonDecode(await utf8.decodeStream(meRes)) as Map;
      expect((who['r'] as Map)['role'], 'web');

      final ws = await WebSocket.connect(
          'ws://${qr.host}:${qr.port}/api/v1/ws',
          headers: {'cookie': cookie, 'origin': origin});
      final inbox = StreamIterator<dynamic>(ws);
      ws.add(jsonEncode({'i': 1, 'm': HandoffCommands.now}));
      expect(await inbox.moveNext(), isTrue);
      final reply = jsonDecode(inbox.current as String) as Map;
      expect(reply['i'], 1);
      expect(reply['e'], HandoffCode.nothing, reason: 'no suena nada');

      // «Olvidar» en la TV: el navegador se queda sin pase y sin socket.
      tv.sessions.revokeAll();
      expect(await inbox.moveNext().timeout(const Duration(seconds: 3)),
          isFalse);
      final after = await http.getUrl(base.replace(path: '/api/v1/me'));
      after.headers.set('cookie', cookie);
      final afterRes = await after.close();
      expect(afterRes.statusCode, 401);
      await afterRes.drain<void>();
      http.close(force: true);
      tv.hub.closeInvite();
    });
    await shutdown(t);
  });

  group('la puerta de los envíos del teléfono', () {
    final parental = ParentalService.instance;
    setUp(() => AppHandoffHost.box.life = const Duration(seconds: 75));
    tearDown(() {
      AppHandoffHost.box
        ..cancelAny()
        ..life = const Duration(seconds: 75);
    });

    Future<void> protect(WidgetTester t) async {
      await t.runAsync(() => parental.setPin('4321'));
      parental.relock();
    }

    /// Donde sale la pregunta: el navegador de arriba del todo.
    NavigatorState root() =>
        Navigator.of(nav.currentContext!, rootNavigator: true);

    Future<void> idle(WidgetTester t, [int rounds = 30]) async {
      for (var i = 0; i < rounds; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    testWidgets('TV con PIN parental y SIN esa lista: un envío con '
        'credenciales no suena; se pide el PIN en la TV y «parar» retira la '
        'pregunta', (t) async {
      await protect(t);
      await boot(t);
      final ch = await phone(t);
      final errors = <String>[];
      final refusals = <({String code, int ttl})>[];
      ch.onRawError.listen(errors.add);
      ch.onLoadRefusal.listen(refusals.add);
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      await idle(t);
      expect(refusals.single.ttl, 75, reason: 'cuánto va a esperar la TV');
      expect(AppHandoffHost.pending.value!.from, 'Pixel');
      expect(AppHandoffHost.pending.value!.title, 'Uno',
          reason: 'la TV no lo conoce: lo nombra como dice el teléfono');
      expect(root().canPop(), isTrue, reason: 'el PIN, en la TV');
      expect(AppHandoffHost.pending.value!.asksPin, isTrue);
      expect(find.text('VIDEO'), findsNothing);
      expect(tv.session!.isActive, isFalse);
      // Primero probó sin credenciales; la TV no tiene esa lista.
      expect(errors, [CastErrorCode.needCreds, CastErrorCode.parental]);

      ch.sendCommand(CmdType.stop);
      await live(t, () => AppHandoffHost.box.current == null, 'retirada');
      await idle(t);
      expect(root().canPop(), isFalse);
      expect(find.text('VIDEO'), findsNothing);
      expect(find.text('INICIO'), findsOneWidget);
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });

    testWidgets('la pregunta caduca sola: se quita de la pantalla, no suena '
        'nada y quien envió recibe el rechazo', (t) async {
      await protect(t);
      await boot(t);
      AppHandoffHost.box.life = const Duration(milliseconds: 600);
      final ch = await phone(t);
      final errors = <String>[];
      ch.onRawError.listen(errors.add);
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      await live(t, () => errors.length == 3, 'rechazo');
      await idle(t);
      expect(errors, [
        CastErrorCode.needCreds,
        CastErrorCode.parental, // «estoy preguntando»
        CastErrorCode.parental, // no se dio: rechazado
      ]);
      expect(AppHandoffHost.box.current, isNull);
      expect(root().canPop(), isFalse);
      expect(find.text('VIDEO'), findsNothing);
      expect(tv.session!.isActive, isFalse);
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });

    /// La lista de la TV: la serie S (en [category]) con e1..e3 y la serie X,
    /// con candado, con x1.
    Future<void> tvList({String category = 'normal'}) async {
      if ((await PlaylistService.getPlaylists()).any((p) => p.id == 'tv')) {
        await PlaylistService.deletePlaylist('tv');
      }
      await PlaylistService.savePlaylist(Playlist(
          id: 'tv',
          name: 'TV',
          type: PlaylistType.xtream,
          createdAt: DateTime(2026),
          url: 'http://h:80',
          username: 'u',
          password: 'p'));
      await UserPreferences.setLockedCategories(['candado']);
      await harnessDb.customStatement('DELETE FROM series_streams');
      await harnessDb.customStatement('DELETE FROM episodes');
      for (final (id, cat) in [('S', category), ('X', 'candado')]) {
        await harnessDb.customStatement(
            'INSERT INTO series_streams (series_id, name, category_id, '
            "playlist_id) VALUES ('$id', 'Serie $id', '$cat', 'tv')");
      }
      for (final (series, id, n) in [
        ('S', 'e1', 1),
        ('S', 'e2', 2),
        ('S', 'e3', 3),
        ('X', 'x1', 1),
      ]) {
        await harnessDb.customStatement(
            'INSERT INTO episodes (series_id, episode_id, episode_num, title, '
            "season, playlist_id) VALUES ('$series', '$id', $n, 'Ep $id', 1, "
            "'tv')");
      }
    }

    testWidgets('la cola añadida DESPUÉS del envío pasa por la misma puerta: '
        'lo protegido no entra ni se salta a ello; lo normal, sí', (t) async {
      await tvList();
      await protect(t);
      await boot(t);
      final ch = await phone(t);
      final errors = <String>[];
      ch.onRawError.listen(errors.add);
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      expect(AppHandoffHost.box.current, isNull, reason: 'todo es normal');
      List<String> ids() => [for (final q in tv.session!.queue) q.id];
      expect(ids(), ['e1', 'e2']);

      await t.runAsync(() => ch.sendQueueItems(CmdType.queueAppend,
          const [CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv')]));
      await live(t, () => errors.contains(CastErrorCode.parental), 'rechazo');
      expect(ids(), ['e1', 'e2']);
      expect(AppHandoffHost.box.current, isNull,
          reason: 'añadir no pone preguntas en la pantalla');
      // Ni insertándolo detrás de lo que suena, ni mezclado con algo normal.
      errors.clear();
      await t.runAsync(() => ch.sendQueueItems(
          CmdType.queueInsert,
          const [
            CastQueueItem(id: 'e3', title: 'Tres', ext: 'mkv'),
            CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv'),
          ],
          at: 1));
      await live(t, () => ids().length == 3, 'entra lo limpio de la tanda');
      await live(t, () => errors.contains(CastErrorCode.parental), 'aviso');
      expect(ids(), ['e1', 'e3', 'e2'], reason: 'uno con candado no descarta '
          'a los demás; lo protegido no entra');
      // Y saltar a lo que no está en la cola no abre nada.
      ch.sendCommand(CmdType.jump, {'id': 'x1'});
      await idle(t);
      expect(tv.session!.current!.id, 'e1');

      // Quien envía recibe la cola que de verdad quedó.
      final queues = <List<String>>[];
      ch.onQueue.listen((q) => queues.add([
            for (final i in (q['items'] as List)) '${(i as Map)['id']}'
          ]));
      await t.runAsync(() => ch.sendQueueItems(CmdType.queueAppend,
          const [CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv')]));
      await live(t, () => queues.isNotEmpty, 'cola de vuelta');
      expect(queues.last, ['e1', 'e3', 'e2']);
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });

    testWidgets('cada elemento se clasifica por su propio id: decir «es de la '
        'serie normal» con episodios de la protegida pide el PIN', (t) async {
      await tvList();
      await protect(t);
      await boot(t);
      final ch = await phone(t);
      await t.runAsync(() => ch.sendQueueLoad(CastLoadSpec(
              contentType: 'series',
              url: 'http://h:80',
              username: 'u',
              password: 'p',
              deviceId: 'movil',
              seriesId: 'S', // mentira
              source: castSourceKey(url: 'http://h:80', username: 'u'),
              queue: const [
                CastQueueItem(id: 'e1', title: 'Uno', ext: 'mkv'),
                CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv'),
              ])));
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      await idle(t);
      expect(find.text('VIDEO'), findsNothing);
      expect(AppHandoffHost.pending.value!.title, isEmpty,
          reason: 'lo protegido no se nombra en la pantalla');
      expect(AppHandoffHost.pending.value!.from, 'Pixel');
      ch.sendCommand(CmdType.stop);
      await live(t, () => AppHandoffHost.box.current == null, 'retirada');
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });

    testWidgets('una serie que la TV nunca abrió: pide sus episodios a SU '
        'proveedor y la clasifica por su serie de verdad; normal → suena sin '
        'PIN y su cola crece', (t) async {
      await tvList();
      await harnessDb.customStatement('DELETE FROM episodes');
      await protect(t);
      await boot(t);
      var asked = 0;
      tv.fetchEpisodes = (source, seriesId) async {
        asked++;
        for (final (id, n) in [('e1', 1), ('e2', 2), ('e3', 3)]) {
          await harnessDb.customStatement(
              'INSERT INTO episodes (series_id, episode_id, episode_num, '
              "title, season, playlist_id) VALUES ('$seriesId', '$id', $n, "
              "'Ep $id', 1, '${source.id}')");
        }
        return true;
      };
      final ch = await phone(t);
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      expect(AppHandoffHost.box.current, isNull, reason: 'sin PIN');
      expect(asked, 1, reason: 'una consulta por serie');
      await t.runAsync(() => ch.sendQueueItems(CmdType.queueAppend,
          const [CastQueueItem(id: 'e3', title: 'Tres', ext: 'mkv')]));
      await live(t, () => tv.session!.queue.length == 3, 'la cola crece');
      expect(asked, 1);
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });

    testWidgets('teléfono 1 sonando; al teléfono 2 se le rechaza (PIN, '
        'conexiones, app cerrada) y contesta «parar», como la 2.24.1: lo del '
        'teléfono 1 SIGUE sonando y él sigue al mando', (t) async {
      await tvList();
      await boot(t);
      var verdict = const LoadFacts(pinSet: true);
      tv.loadGate = CastLoadGate(
          facts: (load, _) async =>
              load.deviceId == 'otro' ? verdict : const LoadFacts(),
          askPin: (_, __) async => false);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      final states = <Map<String, dynamic>>[];
      owner.onState.listen(states.add);

      for (final (facts, code, id) in [
        (const LoadFacts(pinSet: true), CastErrorCode.parental, 'a'),
        (
          const LoadFacts(maxConnections: 1, connectionsInUse: 1),
          CastErrorCode.busy,
          'b'
        ),
        (const LoadFacts(appLocked: true), CastErrorCode.locked, 'c'),
      ]) {
        verdict = facts;
        final got = <String>[];
        final other = (await t.runAsync(() async {
          final c = CastSenderChannel()
            ..localHello = const CastHello(name: 'Otro', deviceId: 'otro');
          c.onLoadRefusal.listen((r) => got.add(r.code));
          // Como la 2.24.1: al «se acabó» contesta con «parar».
          c.onEnded = () => c.sendCommand(CmdType.stop);
          await c.connect('127.0.0.1', tv.port);
          expect(await c.pair(tv.pin), isTrue);
          await c.sendQueueLoad(CastLoadSpec(
              contentType: 'vod',
              url: 'http://h:80',
              username: 'u',
              password: 'p',
              deviceId: 'otro',
              source: castSourceKey(url: 'http://h:80', username: 'u'),
              queue: [CastQueueItem(id: id, title: 'Otra', ext: 'mkv')]));
          return c;
        }))!;
        await live(t, () => got.contains(code), 'rechazo $code');
        await idle(t);
        expect(tv.session!.isActive, isTrue, reason: '$code: sigue sonando');
        expect(tv.session!.current!.id, 'e1', reason: code);
        expect(find.text('VIDEO'), findsOneWidget, reason: code);
        states.clear();
        owner.sendCommand(CmdType.getState);
        await live(t, () => states.isNotEmpty, 'el dueño sigue al mando');
        await t.runAsync(other.close);
      }
      await shutdown(t, owner);
    });

    testWidgets('el teléfono 2 cancela mientras la TV le pregunta el PIN: se '
        'retira SU pregunta y lo del teléfono 1 sigue sonando', (t) async {
      await tvList();
      await protect(t);
      await boot(t);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro');
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        await c.sendQueueLoad(CastLoadSpec(
            contentType: 'series',
            url: 'http://h:80',
            username: 'u',
            password: 'p',
            deviceId: 'otro',
            seriesId: 'X',
            source: castSourceKey(url: 'http://h:80', username: 'u'),
            queue: const [
              CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv')
            ]));
        return c;
      }))!;
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      other.sendCommand(CmdType.stop);
      await live(t, () => AppHandoffHost.box.current == null, 'retirada');
      await idle(t);
      expect(tv.session!.isActive, isTrue, reason: 'lo del 1 sigue');
      expect(tv.session!.current!.id, 'e1');
      expect(find.text('VIDEO'), findsOneWidget);
      // Y ya sin nada pendiente, su «parar» vale como el de cualquiera.
      other.sendCommand(CmdType.stop);
      await live(t, () => !tv.session!.isActive, 'ahora sí para');
      await t.runAsync(other.close);
      await t.runAsync(parental.clearPin);
      await shutdown(t, owner);
    });

    testWidgets('un envío que espera el PIN y lo sustituye el de otro aparato '
        'no se queda esperando: recibe el rechazo y «se acabó»', (t) async {
      await protect(t);
      await boot(t);
      final first = await phone(t);
      final refusals = <String>[];
      var ended = 0;
      first.onLoadRefusal.listen((r) {
        if (r.ttl == 0) refusals.add(r.code);
      });
      first.onEnded = () => ended++;
      await t.runAsync(() => first.sendQueueLoad(spec()));
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      final waiting = AppHandoffHost.box.current!.id;
      final second = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro');
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        await c.sendQueueLoad(spec());
        return c;
      }))!;
      await live(t, () => ended > 0, 'el primero deja de esperar');
      expect(refusals, [CastErrorCode.rejected]);
      await live(
          t,
          () =>
              AppHandoffHost.box.current != null &&
              AppHandoffHost.box.current!.id != waiting,
          'ahora pregunta por el del segundo');
      second.sendCommand(CmdType.stop);
      await live(t, () => AppHandoffHost.box.current == null, 'retirada');
      await t.runAsync(second.close);
      await t.runAsync(parental.clearPin);
      await shutdown(t, first);
    });

    testWidgets('el MISMO teléfono envía A, la TV pregunta el PIN, y sin '
        'esperar envía B: a A no se le dice nada (contestaría «parar» y se '
        'llevaría B); al dar el PIN suena B', (t) async {
      await tvList();
      await boot(t);
      var n = 0;
      final holdB = Completer<void>();
      final pins = <Completer<bool>>[];
      tv.loadGate = CastLoadGate(
          facts: (_, __) async {
            if (++n == 2) await holdB.future; // B sigue clasificándose
            return const LoadFacts(pinSet: true, classified: true, protected: true);
          },
          askPin: (_, __) {
            pins.add(Completer<bool>());
            return pins.last.future;
          });
      final ch = await phone(t);
      var ended = 0;
      final errors = <String>[];
      ch.onRawError.listen(errors.add);
      // Como la 2.24.1: al «se acabó» contesta con «parar».
      ch.onEnded = () {
        ended++;
        ch.sendCommand(CmdType.stop);
      };
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => pins.length == 1, 'pregunta por A');
      final b = spec();
      await t.runAsync(() => ch.sendQueueLoad(CastLoadSpec(
          contentType: b.contentType,
          url: b.url,
          username: b.username,
          password: b.password,
          deviceId: b.deviceId,
          seriesId: b.seriesId,
          index: 1,
          source: b.source,
          queue: b.queue)));
      await live(t, () => n == 2, 'B llegó y se está clasificando');
      pins[0].complete(false); // la pregunta de A se retira
      await idle(t);
      expect(ended, 0, reason: 'a A no se le manda «se acabó»');
      expect(errors, isEmpty);
      holdB.complete();
      await live(t, () => pins.length == 2, 'pregunta por B');
      pins[1].complete(true);
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'suena');
      expect(tv.session!.current!.id, 'e2', reason: 'suena B');
      expect(ended, 0);
      await shutdown(t, ch);
    });

    testWidgets('el teléfono 1 para lo suyo mientras el 2 espera el PIN: lo '
        'del 1 para, y la pregunta del 2 sigue en pantalla', (t) async {
      await tvList();
      await protect(t);
      await boot(t);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      var ended = 0;
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro')
          ..onEnded = (() => ended++);
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        await c.sendQueueLoad(CastLoadSpec(
            contentType: 'series',
            url: 'http://h:80',
            username: 'u',
            password: 'p',
            deviceId: 'otro',
            seriesId: 'X',
            source: castSourceKey(url: 'http://h:80', username: 'u'),
            queue: const [
              CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv')
            ]));
        return c;
      }))!;
      await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
      final asked = AppHandoffHost.box.current!.id;
      owner.sendCommand(CmdType.stop);
      await live(t, () => !tv.session!.isActive, 'lo del 1 para');
      await idle(t);
      expect(AppHandoffHost.box.current?.id, asked,
          reason: 'la pregunta del 2 sigue');
      expect(ended, 0);
      // Y el 2 sí retira la suya.
      other.sendCommand(CmdType.stop);
      await live(t, () => AppHandoffHost.box.current == null, 'retirada');
      await t.runAsync(other.close);
      await t.runAsync(parental.clearPin);
      await shutdown(t, owner);
    });

    testWidgets('otro teléfono emparejado, sin envío rechazado, maneja lo que '
        'suena como un mando más: su «parar» SÍ se atiende', (t) async {
      await tvList();
      await boot(t);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro');
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        return c;
      }))!;
      other.sendCommand(CmdType.next);
      await live(t, () => tv.session!.current?.id == 'e2', 'salta');
      other.sendCommand(CmdType.stop);
      await live(t, () => !tv.session!.isActive, 'para');
      await t.runAsync(other.close);
      await shutdown(t, owner);
    });

    testWidgets('el rechazado, pasado el momento de su respuesta, manda '
        '«parar» a propósito: se atiende', (t) async {
      await tvList();
      await boot(t);
      tv.loadGate = CastLoadGate(
          facts: (load, _) async => load.deviceId == 'otro'
              ? const LoadFacts(appLocked: true)
              : const LoadFacts(),
          askPin: (_, __) async => false);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      tv.session!.refusedStopWindow = const Duration(milliseconds: 400);
      var ended = 0;
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro')
          ..onEnded = (() => ended++);
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        await c.sendQueueLoad(CastLoadSpec(
            contentType: 'vod',
            url: 'http://h:80',
            username: 'u',
            password: 'p',
            deviceId: 'otro',
            source: castSourceKey(url: 'http://h:80', username: 'u'),
            queue: const [CastQueueItem(id: 'z', title: 'Otra', ext: 'mkv')]));
        return c;
      }))!;
      await live(t, () => ended > 0, 'rechazado');
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 600)));
      expect(tv.session!.isActive, isTrue);
      other.sendCommand(CmdType.stop);
      await live(t, () => !tv.session!.isActive, 'ahora sí para');
      await t.runAsync(other.close);
      await shutdown(t, owner);
    });

    testWidgets('un envío que no se admite no quita el control a quien lo '
        'tiene, y quien lo envió recibe el rechazo y «se acabó»', (t) async {
      await tvList();
      await protect(t);
      await boot(t);
      final owner = await phone(t);
      await t.runAsync(() => owner.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');

      AppHandoffHost.box.life = const Duration(milliseconds: 600);
      final refusals = <({String code, int ttl})>[];
      var ended = 0, kicked = 0;
      final states = <Map<String, dynamic>>[];
      final other = (await t.runAsync(() async {
        final c = CastSenderChannel()
          ..localHello = const CastHello(name: 'Otro', deviceId: 'otro')
          ..onEnded = (() => ended++);
        c.onLoadRefusal.listen(refusals.add);
        owner
          ..onSuperseded = (() => kicked++)
          ..onState.listen(states.add);
        await c.connect('127.0.0.1', tv.port);
        expect(await c.pair(tv.pin), isTrue);
        await c.sendQueueLoad(CastLoadSpec(
            contentType: 'series',
            url: 'http://h:80',
            username: 'u',
            password: 'p',
            deviceId: 'otro',
            seriesId: 'X',
            source: castSourceKey(url: 'http://h:80', username: 'u'),
            queue: const [
              CastQueueItem(id: 'x1', title: 'Protegido', ext: 'mkv')
            ]));
        return c;
      }))!;
      await live(t, () => ended > 0, 'rechazo completo');
      await idle(t);
      expect([for (final r in refusals) r.code],
          [CastErrorCode.parental, CastErrorCode.parental]);
      expect(ended, 1, reason: 'lo entiende también un teléfono anterior');
      // Quien controlaba sigue controlando lo suyo.
      expect(kicked, 0);
      expect(tv.session!.current!.id, 'e1');
      expect(find.text('VIDEO'), findsOneWidget);
      states.clear();
      owner.sendCommand(CmdType.getState);
      await live(t, () => states.isNotEmpty, 'el dueño sigue al mando');
      await t.runAsync(other.close);
      await t.runAsync(parental.clearPin);
      await shutdown(t, owner);
    });

    testWidgets('la TV tiene la lista: lo de una categoría con candado pide el '
        'PIN; lo de una normal suena sin preguntar', (t) async {
      for (final (cat, asks) in [('candado', true), ('normal', false)]) {
        await tvList(category: cat);
        await protect(t);
        await boot(t);
        final ch = await phone(t);
        await t.runAsync(() => ch.sendQueueLoad(spec()));
        if (asks) {
          await live(t, () => AppHandoffHost.box.current != null, 'pregunta');
          await idle(t);
          expect(find.text('VIDEO'), findsNothing);
          ch.sendCommand(CmdType.stop);
          await live(t, () => AppHandoffHost.box.current == null, 'retirada');
        } else {
          await live(
              t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
          expect(AppHandoffHost.box.current, isNull);
        }
        await t.runAsync(parental.clearPin);
        await shutdown(t, ch);
      }
    });

    testWidgets('con el PIN recién dado en la TV, o sin PIN: suena como '
        'siempre', (t) async {
      await t.runAsync(() => parental.setPin('4321')); // deja desbloqueado
      await boot(t);
      final ch = await phone(t);
      await t.runAsync(() => ch.sendQueueLoad(spec()));
      await live(t, () => find.text('VIDEO').evaluate().isNotEmpty, 'abre');
      expect(AppHandoffHost.box.current, isNull);
      await t.runAsync(parental.clearPin);
      await shutdown(t, ch);
    });
  });
}
